import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/follow_tags.dart';
import '../../data/followed_search.dart';
import '../../data/font_scale.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../font_tuning.dart';
import '../routes.dart';
import '../widgets/capsule.dart';
import '../widgets/common.dart';
import '../widgets/feed_list.dart';
import '../widgets/glyphs.dart';
import '../widgets/pager.dart';
import '../widgets/refresh.dart';
import '../widgets/remote_image.dart';
import '../widgets/user_list.dart';

enum _SearchMode { feed, users, topics }

/// 让外壳的系统返回键先询问发现页是否处于搜索态，是则退回搜索落地页。
class SearchPageController {
  bool Function()? onBack;

  bool handleBack() => onBack?.call() ?? false;
}

/// 发现页：搜索、热搜榜、搜索历史。
class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    this.initialQuery = '',
    this.showBack = true,
    this.controller,
  });

  final String initialQuery;
  final bool showBack;
  final SearchPageController? controller;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> with TickerProviderStateMixin {
  late final TextEditingController _input = TextEditingController(
    text: widget.initialQuery,
  );
  final FocusNode _focus = FocusNode();
  Timer? _debounce;

  /// 胶囊与三个结果页共用的一条弹簧。
  late final HoboPagerController _pager = HoboPagerController(
    vsync: this,
    count: _SearchMode.values.length,
  );

  /// 只挂载点过的分类：三个结果列表一起请求没必要。
  final Set<_SearchMode> _mounted = {_SearchMode.feed};

  String _query = '';
  String _draft = '';
  bool _searchActive = false;
  bool _historyView = false;
  bool _updatingInput = false;
  int _suggestSeq = 0;
  int _topicsSeq = 0;
  int _hotSeq = 0;
  _SearchMode _mode = _SearchMode.feed;
  List<String> _suggestions = const [];
  List<User> _followedCandidates = const [];
  List<HotItem> _hot = const [];
  HotBoard _hotBoard = HotBoard.realtime;
  bool _loadingHot = true;
  String? _hotError;

  FeedController? _feed;
  UserListController? _users;
  List<TopicItem> _topics = const [];
  bool _loadingTopics = false;

  @override
  void initState() {
    super.initState();
    widget.controller?.onBack = _handleSystemBack;
    _draft = widget.initialQuery.trim();
    _loadingHot = widget.initialQuery.isEmpty;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(context.read<Repo>().warmFollowedUsers());
      if (widget.initialQuery.isNotEmpty) {
        _submit(widget.initialQuery);
      } else {
        _loadHot();
      }
    });
    _input.addListener(_onInputChanged);
    _focus.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant SearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (oldWidget.controller?.onBack == _handleSystemBack) {
        oldWidget.controller!.onBack = null;
      }
      widget.controller?.onBack = _handleSystemBack;
    }
  }

  @override
  void dispose() {
    if (widget.controller?.onBack == _handleSystemBack) {
      widget.controller!.onBack = null;
    }
    _debounce?.cancel();
    _focus.removeListener(_onFocusChanged);
    _input.dispose();
    _focus.dispose();
    _pager.dispose();
    _feed?.dispose();
    _users?.dispose();
    super.dispose();
  }

  bool _handleSystemBack() {
    if (widget.showBack) return false;
    return _exitSearchFlow();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (_focus.hasFocus && !_searchActive && _draft.isEmpty && !_historyView) {
      final hasHistory = context.read<Settings>().searchHistory.isNotEmpty;
      if (hasHistory) {
        setState(() => _historyView = true);
      }
    }
  }

  /// 发现页的返回键：退出当前搜索态或搜索历史管理态回到落地页，不产生/退回额外路由层。
  bool _exitSearchFlow() {
    final active =
        _searchActive ||
        _historyView ||
        _draft.isNotEmpty ||
        _query.isNotEmpty ||
        _input.text.isNotEmpty;
    if (!active) return false;
    _debounce?.cancel();
    _suggestSeq++;
    _topicsSeq++;
    _updatingInput = true;
    _input.clear();
    _updatingInput = false;
    _focus.unfocus();
    setState(() {
      _searchActive = false;
      _historyView = false;
      _draft = '';
      _query = '';
      _topics = const [];
      _loadingTopics = false;
      _suggestions = const [];
      _followedCandidates = const [];
    });
    if (_hot.isEmpty &&
        !_loadingHot &&
        context.read<Settings>().hotBoards.isNotEmpty) {
      _loadHot();
    }
    return true;
  }

  /// 横滑经过哪一格就先挂上哪一格，松手落格时内容已经在了。
  void _mount(int index) {
    final mode = _SearchMode.values[index];
    if (_mounted.contains(mode)) return;
    setState(() => _mounted.add(mode));
  }

  void _onInputChanged() {
    if (_updatingInput) return;
    final text = _input.text.trim();
    if (text == _draft && _query.isEmpty) return;
    if (text == _query && _query.isNotEmpty) return;
    _debounce?.cancel();
    final seq = ++_suggestSeq;
    if (text.isEmpty) {
      setState(() {
        _draft = '';
        _suggestions = const [];
        _followedCandidates = const [];
        if (!_searchActive) _query = '';
      });
      // 叉号只负责清空文本：结果态仍留在结果页（标签与旧结果不动），保持聚焦
      // 可直接输入新词再搜索；退出搜索态由返回键负责。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
      if (!_searchActive &&
          _hot.isEmpty &&
          !_loadingHot &&
          context.read<Settings>().hotBoards.isNotEmpty) {
        _loadHot();
      }
      return;
    }
    final repo = context.read<Repo>();
    final localFollowed = repo.matchFollowedUsersLocally(text);
    setState(() {
      _draft = text;
      // 结果页改词 / 落地页输入都回到候选项视图，展示已关注博主与联想。
      _searchActive = false;
      _query = '';
      _suggestions = const [];
      _followedCandidates = localFollowed;
    });
    _debounce = Timer(const Duration(milliseconds: 280), () async {
      if (!mounted || seq != _suggestSeq) return;
      final results = await Future.wait<Object?>([
        repo.suggest(text).catchError((_) => const <String>[]),
        repo.matchFollowedUsers(text).catchError((_) => localFollowed),
      ]);
      if (!mounted || seq != _suggestSeq || _query.isNotEmpty) return;
      setState(() {
        _suggestions = (results[0] as List<String>?) ?? const [];
        _followedCandidates = (results[1] as List<User>?) ?? localFollowed;
      });
    });
  }

  Future<void> _loadHot({
    bool clearExisting = false,
    bool force = false,
  }) async {
    final enabledBoards = context.read<Settings>().hotBoards;
    if (enabledBoards.isEmpty) {
      if (mounted) {
        setState(() {
          _loadingHot = false;
          _hotError = null;
        });
      }
      return;
    }
    if (!enabledBoards.contains(_hotBoard)) {
      _hotBoard = HotBoard.values.firstWhere(enabledBoards.contains);
    }
    final seq = ++_hotSeq;
    setState(() {
      _loadingHot = true;
      _hotError = null;
      if (clearExisting) _hot = const [];
    });
    try {
      final repo = context.read<Repo>();
      final items = await repo.hot(board: _hotBoard, force: force);
      if (!mounted || seq != _hotSeq) return;
      setState(() {
        _hot = items;
        _loadingHot = false;
      });
    } on Object catch (e) {
      if (!mounted || seq != _hotSeq) return;
      final hadItems = _hot.isNotEmpty;
      setState(() {
        _hotError = e.toString();
        _loadingHot = false;
      });
      if (hadItems) {
        showHoboToast(context, '刷新热搜失败：$e', level: BannerLevel.error);
      }
    }
  }

  void _submit(String text) {
    final query = text.trim();
    if (query.isEmpty) return;
    // 搜索在当前页切到结果态：结果页不再是压在发现页上的第二层路由，
    // 清空输入/返回都只是同一页内的状态切换。
    _debounce?.cancel();
    _suggestSeq++;
    _topicsSeq++;
    _updatingInput = true;
    _input
      ..text = query
      ..selection = TextSelection.collapsed(offset: query.length);
    _updatingInput = false;
    _focus.unfocus();
    context.read<Settings>().pushSearchHistory(query);
    _feed?.dispose();
    _users?.dispose();
    setState(() {
      _searchActive = true;
      _historyView = false;
      _query = query;
      _draft = query;
      _suggestions = const [];
      _followedCandidates = const [];
      _mode = _SearchMode.feed;
      _topics = const [];
      _loadingTopics = false;
      _mounted
        ..clear()
        ..add(_SearchMode.feed);
      _feed = FeedController((cursor, {required force}) async {
        final page = int.tryParse(cursor ?? '1') ?? 1;
        final result = await context.read<Repo>().search(
          query,
          page: page,
          force: force,
        );
        return FeedPage(
          result.items,
          result.items.isEmpty ? null : '${page + 1}',
        );
      });
      _users = null;
      _topics = const [];
    });
    _pager.jumpToPage(0);
    _feed?.ensureLoaded();
  }

  void _switchMode(_SearchMode mode) {
    setState(() {
      _mode = mode;
      _mounted.add(mode);
      if (mode == _SearchMode.users && _users == null) {
        final query = _query;
        _users = UserListController(
          (page, {required force}) =>
              context.read<Repo>().searchUsers(query, page: page, force: force),
        );
        _users!.ensureLoaded();
      }
      if (mode == _SearchMode.topics &&
          _topics.isEmpty &&
          !_loadingTopics) {
        _loadTopics();
      }
    });
  }

  Future<void> _loadTopics() async {
    final query = _query;
    if (query.isEmpty) return;
    final seq = ++_topicsSeq;
    setState(() {
      _loadingTopics = true;
      _topics = const [];
    });
    try {
      final topics = await context.read<Repo>().searchTopics(query);
      if (!mounted || seq != _topicsSeq || query != _query) return;
      setState(() {
        _topics = topics;
        _loadingTopics = false;
      });
    } on Object catch (e) {
      if (!mounted || seq != _topicsSeq || query != _query) return;
      setState(() => _loadingTopics = false);
      showHoboToast(context, e.toString(), level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showBack = widget.showBack || _searchActive || _historyView;
    return PrismScaffold(
      bar: _SearchTopBar(
        controller: _input,
        focusNode: _focus,
        hintText: '搜索微博、用户、话题',
        showBack: showBack,
        onBack: widget.showBack ? null : () => _exitSearchFlow(),
        onSearch: () => _submit(_input.text),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (!_searchActive) {
      if (_draft.isNotEmpty) return _buildCandidates();
      if (_historyView) return _buildHistoryView();
      return _buildDiscover();
    }
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, pageTopInset(context), 16, 8),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 264),
              child: HoboCapsule<_SearchMode>(
                segments: const [
                  (_SearchMode.feed, '综合'),
                  (_SearchMode.users, '用户'),
                  (_SearchMode.topics, '话题'),
                ],
                value: _mode,
                onChanged: _switchMode,
                pageController: _pager,
              ),
            ),
          ),
        ),
        Expanded(
          child: HoboPager(
            controller: _pager,
            index: _mode.index,
            onIndexChanged: (index) => _switchMode(_SearchMode.values[index]),
            onNeedsPage: _mount,
            children: [
              for (final mode in _SearchMode.values)
                _mounted.contains(mode)
                    ? _resultsFor(mode)
                    : const SizedBox.shrink(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _resultsFor(_SearchMode mode) {
    switch (mode) {
      case _SearchMode.feed:
        final feed = _feed;
        if (feed == null) return const SizedBox.shrink();
        return StatusList(
          controller: feed,
          padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            widget.showBack ? 24 : pageBottomInset(context),
          ),
          dockInset: !widget.showBack,
          emptyTitle: '没有找到「$_query」',
          onOpenStatus: (status) => openStatus(context, status),
          onOpenUser: (user) => openUser(context, user),
          onOpenImage: (pics, index) =>
              openImages(context, pics: pics, index: index),
          onOpenVideo: (videos, index) => openVideos(context, videos, index: index),
          onLink: (url) => handleLink(context, url),
          onEditHistory: (status) => openStatusEditHistory(context, status),
          onLongPressStatus: (status) => showStatusActions(context, status),
        );
      case _SearchMode.users:
        final users = _users;
        if (users == null) return const SizedBox.shrink();
        return UserListView(
          controller: users,
          onOpen: (user) => openUser(context, user),
          emptyTitle: '没有找到相关用户',
        );
      case _SearchMode.topics:
        if (_loadingTopics) return const HoboLoading(label: '正在搜索话题…');
        if (_topics.isEmpty) {
          return HoboEmpty(
            title: '没有找到相关话题',
            message: '换个关键词试试',
            icon: HoboGlyphs.tag,
          );
        }
        return ListView.separated(
          padding: EdgeInsets.fromLTRB(
            16,
            4,
            16,
            pageBottomInset(context),
          ),
          itemCount: _topics.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final topic = _topics[index];
            return HoboCard(
              onPressed: () => openTopic(context, topic.title),
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '#${topic.title}#',
                    style: AppTextStyle.body.of(context).copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: context.colorScheme.onSurface,
                    ),
                  ),
                  if (topic.desc1.isNotEmpty || topic.desc2.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      [topic.desc1, topic.desc2]
                          .where((s) => s.isNotEmpty)
                          .join(' · '),
                      style: AppTextStyle.caption1.of(context).copyWith(
                        fontSize: 11,
                        color: context.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        );
    }
  }

  Widget _buildCandidates() {
    final tags = context.watch<FollowTags>();
    final draft = _draft;
    final followed = _followedCandidates;
    final suggestions = _suggestions.take(8).toList();
    final hasExactSuggestion = suggestions.any(
      (item) => item.trim().toLowerCase() == draft.toLowerCase(),
    );
    final children = <Widget>[];

    if (followed.isNotEmpty) {
      children.add(
        Text(
          '已关注博主',
          style: AppTextStyle.headline.of(context).copyWith(
            fontSize: 15,
            color: context.colorScheme.onSurface,
          ),
        ),
      );
      children.add(const SizedBox(height: 8));
      children.add(
        HoboCard(
          padding: EdgeInsets.zero,
          child: ClipRSuperellipse(
            borderRadius: BorderRadius.circular(hoboCardRadius),
            child: Column(
              children: [
                for (var i = 0; i < followed.length; i++) ...[
                  if (i > 0)
                    Container(
                      height: 0.5,
                      margin: const EdgeInsets.only(left: 64),
                      color: context.colorScheme.outlineVariant.withValues(
                        alpha: 0.4,
                      ),
                    ),
                  _FollowedCandidateRow(
                    user: followed[i],
                    query: draft,
                    tag: tags.tagOf(followed[i].id),
                    onPressed: () {
                      _focus.unfocus();
                      openUser(context, followed[i]);
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      );
      children.add(const SizedBox(height: 20));
    }

    if (suggestions.isNotEmpty) {
      children.add(
        Text(
          '联想',
          style: AppTextStyle.headline.of(context).copyWith(
            fontSize: 15,
            color: context.colorScheme.onSurface,
          ),
        ),
      );
      children.add(const SizedBox(height: 8));
      children.add(
        HoboCard(
          padding: EdgeInsets.zero,
          child: ClipRSuperellipse(
            borderRadius: BorderRadius.circular(hoboCardRadius),
            child: Column(
              children: [
                for (final suggestion in suggestions)
                  HoboRow(
                    title: suggestion,
                    leading: const GlyphIcon(Glyphs.search, size: 18),
                    onPressed: () => _submit(suggestion),
                  ),
              ],
            ),
          ),
        ),
      );
      children.add(const SizedBox(height: 12));
    }

    if (!hasExactSuggestion) {
      children.add(
        HoboCard(
          padding: EdgeInsets.zero,
          child: ClipRSuperellipse(
            borderRadius: BorderRadius.circular(hoboCardRadius),
            child: HoboRow(
              title: '搜索「$draft」',
              leading: const GlyphIcon(Glyphs.search, size: 18),
              onPressed: () => _submit(draft),
            ),
          ),
        ),
      );
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        pageTopInset(context),
        16,
        pageBottomInset(context),
      ),
      children: children,
    );
  }

  Widget _buildHistoryView() {
    final settings = context.watch<Settings>();
    final history = settings.searchHistory;
    final scheme = context.colorScheme;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        pageTopInset(context),
        16,
        pageBottomInset(context),
      ),
      children: [
        if (history.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 32),
            child: HoboEmpty(
              title: '暂无搜索历史',
              message: '输入关键词或返回浏览热搜榜',
              icon: HoboGlyphs.clock,
            ),
          )
        else ...[
          Row(
            children: [
              Text(
                '搜索历史',
                style: AppTextStyle.headline.of(context).copyWith(
                  fontSize: 15,
                  color: scheme.onSurface,
                ),
              ),
              const Spacer(),
              HoboBarAction(
                label: '清空全部',
                onPressed: () {
                  settings.clearSearchHistory();
                  _exitSearchFlow();
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in history)
                HoboRemovableChip(
                  label: item,
                  onPressed: () => _submit(item),
                  onDeleted: () {
                    settings.removeSearchHistory(item);
                    if (settings.searchHistory.isEmpty && mounted) {
                      _exitSearchFlow();
                    }
                  },
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildDiscover() {
    final settings = context.watch<Settings>();
    final scheme = context.colorScheme;
    final history = settings.searchHistory;
    final boards = HotBoard.values
        .where((board) => settings.hotBoards.contains(board))
        .toList();
    final activeBoard = boards.contains(_hotBoard)
        ? _hotBoard
        : (boards.isNotEmpty ? boards.first : _hotBoard);
    if (boards.isNotEmpty && activeBoard != _hotBoard) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _hotBoard == activeBoard) return;
        setState(() => _hotBoard = activeBoard);
        unawaited(_loadHot(clearExisting: true, force: true));
      });
    }
    final showingActiveBoard = activeBoard == _hotBoard;

    final children = <Widget>[];
    if (history.isNotEmpty) {
      children.add(
        _CompactHistoryStrip(
          history: history,
          onSelect: _submit,
          onManage: () => setState(() => _historyView = true),
        ),
      );
      children.add(const SizedBox(height: 12));
    }

    if (boards.isNotEmpty) {
      if (boards.length > 1) {
        children.add(
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 36,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: boards.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final board = boards[index];
                      return Chip(
                        label: board.label,
                        selected: board == activeBoard,
                        onPressed: () {
                          if (board == _hotBoard) return;
                          setState(() => _hotBoard = board);
                          unawaited(_loadHot(clearExisting: true, force: true));
                        },
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                onPressed: _loadingHot
                    ? null
                    : () => unawaited(_loadHot(force: true)),
                tooltip: '刷新热搜',
                icon: const GlyphIcon(HoboGlyphs.refresh, size: 18),
              ),
            ],
          ),
        );
      } else {
        children.add(
          Row(
            children: [
              Text(
                '热搜榜',
                style: AppTextStyle.headline.of(context).copyWith(
                  fontSize: 15.5,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '实时更新 · 下拉刷新',
                style: AppTextStyle.caption1.of(context).copyWith(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              IconButton(
                onPressed: _loadingHot
                    ? null
                    : () => unawaited(_loadHot(force: true)),
                tooltip: '刷新热搜',
                icon: const GlyphIcon(HoboGlyphs.refresh, size: 18),
              ),
            ],
          ),
        );
      }
      children.add(const SizedBox(height: 8));
      if (!showingActiveBoard || (_loadingHot && _hot.isEmpty)) {
        children.add(
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: ActivityIndicator(size: 22)),
          ),
        );
      } else if (_hotError != null && _hot.isEmpty) {
        children.add(
          HoboEmpty(
            title: '热搜加载失败',
            message: _hotError,
            icon: HoboGlyphs.trending,
            action: TextButton(
              onPressed: () => unawaited(_loadHot(force: true)),
              child: const Text('重试'),
            ),
          ),
        );
      } else if (_hot.isEmpty) {
        children.add(
          const HoboEmpty(
            title: '这一榜还没有内容',
            message: '过一会儿下拉刷新试试',
            icon: HoboGlyphs.trending,
          ),
        );
      } else {
        children.add(
          HoboCard(
            padding: EdgeInsets.zero,
            child: ClipRSuperellipse(
              borderRadius: BorderRadius.circular(hoboCardRadius),
              child: Column(
                children: [
                  for (var i = 0; i < _hot.length; i++)
                    _DiscoverHotRow(
                      item: _hot[i],
                      showDivider: i != _hot.length - 1,
                      onPressed: () => _submit(_hot[i].title),
                    ),
                ],
              ),
            ),
          ),
        );
        children.add(const SizedBox(height: 14));
        children.add(
          Center(
            child: Text(
              '共 ${_hot.length} 条 · ${activeBoard.label} · 下拉刷新',
              style: AppTextStyle.caption2.of(context).copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        );
      }
    }

    final topInset = pageTopInset(context);
    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: ClampingScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(
        16,
        topInset,
        16,
        pageBottomInset(context),
      ),
      children: children,
    );
    if (boards.isEmpty) return list;
    return HoboRefresh(
      onRefresh: () => _loadHot(force: true),
      topInset: topInset,
      child: list,
    );
  }
}

/// 发现页闲置态的单行横滑搜索历史轨：固定占 1 行高度，避免历史记录挤压热搜首屏。
class _CompactHistoryStrip extends StatelessWidget {
  const _CompactHistoryStrip({
    required this.history,
    required this.onSelect,
    required this.onManage,
  });

  final List<String> history;
  final ValueChanged<String> onSelect;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final pillFill = context.surfaceLevel.next.colorOf(scheme);
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          GlyphIcon(
            HoboGlyphs.clock,
            size: 15,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: history.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, index) {
                final item = history[index];
                return ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 144),
                  child: PressSurface(
                    fill: pillFill,
                    shape: AppShape.full,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    onPressed: () => onSelect(item),
                    child: Center(
                      child: Text(
                        item,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.footnote.of(context).copyWith(
                          fontSize: 12.5,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: 4),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onManage,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Text(
                '全部',
                style: AppTextStyle.caption1.of(context).copyWith(
                  fontSize: 12.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 发现页统一热搜榜条目：等宽序号（前三高亮）+ 标题 + 右侧紧凑「爆/沸/热/新」标签。
class _DiscoverHotRow extends StatelessWidget {
  const _DiscoverHotRow({
    required this.item,
    required this.showDivider,
    required this.onPressed,
  });

  final HotItem item;
  final bool showDivider;
  final VoidCallback onPressed;

  static Color _badgeColor(String label, ColorScheme scheme) {
    if (label.contains('新')) return scheme.primary;
    if (label.contains('爆') ||
        label.contains('沸') ||
        label.contains('热') ||
        label.contains('荐')) {
      return scheme.error;
    }
    return scheme.onSurfaceVariant;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final top = item.rank > 0 && item.rank <= 3;
    final badge = item.label.isEmpty ? null : _badgeColor(item.label, scheme);
    return Column(
      children: [
        PressSurface(
          fill: const Color(0x00000000),
          shape: AppShape.none,
          padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
          onPressed: onPressed,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 26,
                child: Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(
                    '${item.rank}',
                    textAlign: TextAlign.center,
                    style: AppTextStyle.body.of(context).copyWith(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: top
                          ? scheme.error
                          : scheme.onSurfaceVariant.withValues(alpha: 0.78),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.body.of(context).copyWith(
                    fontSize: 14.5,
                    height: 1.32,
                    fontWeight: top ? FontWeight.w600 : FontWeight.w400,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              if (badge != null) ...[
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: ShapeDecoration(
                      color: badge.withValues(alpha: 0.12),
                      shape: AppShape.full,
                    ),
                    child: Text(
                      item.label,
                      style: AppTextStyle.caption2.of(context).copyWith(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: badge,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (showDivider)
          Padding(
            padding: const EdgeInsets.only(left: 48, right: 12),
            child: SizedBox(
              height: 0.5,
              child: ColoredBox(
                color: scheme.outlineVariant.withValues(alpha: 0.45),
              ),
            ),
          ),
      ],
    );
  }
}

/// 统一搜索头部：发现页与结果页共用一条胶囊，结果页返回键占 48dp，
/// 右侧跟「搜索」操作；胶囊自适应占满剩余宽度，不再用对称留白硬凑居中。
class _SearchTopBar extends StatefulWidget implements PreferredSizeWidget {
  const _SearchTopBar({
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.showBack,
    required this.onSearch,
    this.onBack,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final bool showBack;
  final VoidCallback onSearch;
  final VoidCallback? onBack;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  State<_SearchTopBar> createState() => _SearchTopBarState();
}

class _SearchTopBarState extends State<_SearchTopBar> {
  late Listenable _fieldChanges = Listenable.merge([
    widget.controller,
    widget.focusNode,
  ]);

  @override
  void didUpdateWidget(covariant _SearchTopBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.focusNode != widget.focusNode) {
      _fieldChanges = Listenable.merge([widget.controller, widget.focusNode]);
    }
  }

  @override
  Widget build(BuildContext context) {
    return HoboAppBar(
      leading: widget.showBack
          ? HoboBackButton(onPressed: widget.onBack)
          : null,
      leadingWidth: widget.showBack ? 48 : null,
      titleSpacing: widget.showBack ? 4 : 16,
      toolbarHeight: 56,
      title: ListenableBuilder(
        listenable: _fieldChanges,
        builder: (context, _) => _buildTitleRow(context),
      ),
    );
  }

  Widget _buildTitleRow(BuildContext context) {
    final scheme = context.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final hasText = widget.controller.text.trim().isNotEmpty;
    final focused = widget.focusNode.hasFocus;
    final showAction = widget.showBack || hasText;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final fill = dark ? scheme.surfaceContainerHigh : const Color(0xFFFFFFFF);
    final borderColor = focused
        ? scheme.primary.withValues(alpha: 0.78)
        : scheme.outlineVariant.withValues(alpha: dark ? 0.36 : 0.65);
    final capsule = AnimatedContainer(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      height: 44,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(999),
        boxShadow: dark
            ? null
            : [
                BoxShadow(
                  color: focused
                      ? const Color(0x14000000)
                      : const Color(0x0A000000),
                  blurRadius: focused ? 10 : 8,
                  offset: const Offset(0, 1),
                ),
              ],
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderColor, width: focused ? 1.2 : 0.7),
      ),
      child: SearchField(
        controller: widget.controller,
        focusNode: widget.focusNode,
        height: 44,
        fill: fill,
        iconColor: focused ? scheme.primary : scheme.onSurfaceVariant,
        hintText: widget.hintText,
        showClear: true,
        onSubmitted: widget.onSearch,
        onChanged: (_) {},
      ),
    );
    return Padding(
      padding: EdgeInsets.only(right: widget.showBack ? 8 : 0),
      child: Row(
        children: [
          Expanded(child: capsule),
          AnimatedSize(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.centerRight,
            child: showAction
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(width: 4),
                      _SearchActionButton(
                        enabled: hasText,
                        onPressed: widget.onSearch,
                      ),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class _SearchActionButton extends StatelessWidget {
  const _SearchActionButton({
    required this.enabled,
    required this.onPressed,
  });

  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return TextButton(
      onPressed: enabled ? onPressed : null,
      style: const ButtonStyle(
        padding: EdgeInsets.symmetric(horizontal: 8),
        minimumSize: Size(44, 44),
      ),
      child: Text(
        '搜索',
        style: AppTextStyle.subheadline.of(context, emphasized: true).copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: enabled
              ? scheme.primary
              : scheme.onSurface.withValues(alpha: 0.38),
        ),
      ),
    );
  }
}

/// 搜索候选项中的已关注博主推荐行：展示头像、高亮昵称、关注身份标签与简介，点按直达主页。
class _FollowedCandidateRow extends StatelessWidget {
  const _FollowedCandidateRow({
    required this.user,
    required this.query,
    required this.tag,
    required this.onPressed,
  });

  final User user;
  final String query;
  final FollowTag? tag;
  final VoidCallback onPressed;

  String get _badgeLabel {
    if (tag != null) return tag!.menuLabel;
    if (user.specialFollow) return '特别关注';
    return '已关注';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final nameStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.author,
      emphasized: true,
      fontSize: 15,
      color: scheme.onSurface,
    );
    final subStyle = AppTextStyle.caption1.of(context).copyWith(
      fontSize: 12,
      color: scheme.onSurfaceVariant,
    );
    final subtitleText = user.remark.isNotEmpty
        ? '备注：${user.remark}'
        : user.verifiedReason.isNotEmpty
        ? user.verifiedReason
        : user.description;

    return PressSurface(
      fill: const Color(0x00000000),
      shape: AppShape.none,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      onPressed: onPressed,
      child: Row(
        children: [
          Avatar(url: user.avatar, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: _HighlightedText(
                        text: user.name,
                        query: query,
                        style: nameStyle,
                        highlightColor: scheme.primary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: ShapeDecoration(
                        color: scheme.primary.withValues(alpha: 0.12),
                        shape: AppShape.full,
                      ),
                      child: Text(
                        _badgeLabel,
                        style: AppTextStyle.caption2.of(context).copyWith(
                          fontSize: 10.5,
                          height: 1.15,
                          fontWeight: FontWeight.w600,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
                if (subtitleText.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  user.remark.isNotEmpty
                      ? _HighlightedText(
                          text: subtitleText,
                          query: query,
                          style: subStyle,
                          highlightColor: scheme.primary,
                        )
                      : Text(
                          subtitleText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: subStyle,
                        ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          GlyphIcon(
            Glyphs.chevronForward,
            size: 16,
            color: scheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class _HighlightedText extends StatelessWidget {
  const _HighlightedText({
    required this.text,
    required this.query,
    required this.style,
    required this.highlightColor,
  });

  final String text;
  final String query;
  final TextStyle style;
  final Color highlightColor;

  @override
  Widget build(BuildContext context) {
    final slices = highlightMatchSlices(text, query);
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          for (final slice in slices)
            TextSpan(
              text: slice.text,
              style: slice.hit ? TextStyle(color: highlightColor) : null,
            ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// 话题页：一个关键词的多种排序。
class TopicPage extends StatefulWidget {
  const TopicPage({super.key, required this.query});

  final String query;

  @override
  State<TopicPage> createState() => _TopicPageState();
}

class _TopicPageState extends State<TopicPage> with TickerProviderStateMixin {
  static const _channels = TopicChannel.values;

  TopicChannel _channel = TopicChannel.comprehensive;
  final Map<TopicChannel, FeedController> _feeds = {};
  final Set<TopicChannel> _mounted = {TopicChannel.comprehensive};

  /// 胶囊与六个频道页共用的一条弹簧。
  late final HoboPagerController _pager = HoboPagerController(
    vsync: this,
    count: _channels.length,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _feedFor(_channel));
  }

  @override
  void dispose() {
    _pager.dispose();
    for (final feed in _feeds.values) {
      feed.dispose();
    }
    super.dispose();
  }

  void _mount(int index) {
    final channel = _channels[index];
    if (_mounted.contains(channel)) return;
    setState(() => _mounted.add(channel));
  }

  /// 每个频道一条流：切回来时已加载的内容和滚动位置都还在。
  FeedController _feedFor(TopicChannel channel) {
    return _feeds.putIfAbsent(channel, () {
      final controller = FeedController(
        (cursor, {required force}) => context.read<Repo>().topicChannelFeed(
          widget.query,
          channel,
          cursor: cursor,
          force: force,
        ),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (mounted) await controller.ensureLoaded();
      });
      return controller;
    });
  }

  void _selectChannel(TopicChannel channel) {
    if (channel == _channel) return;
    setState(() {
      _channel = channel;
      _mounted.add(channel);
    });
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.query.startsWith('#')
        ? widget.query
        : '#${widget.query}#';
    return HoboPage(
      title: label,
      leading: const HoboBackButton(),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, pageTopInset(context), 16, 8),
            child: HoboCapsule<TopicChannel>(
              segments: [for (final channel in _channels) (channel, channel.label)],
              value: _channel,
              onChanged: _selectChannel,
              pageController: _pager,
            ),
          ),
          Expanded(
            child: HoboPager(
              controller: _pager,
              index: _channels.indexOf(_channel),
              onIndexChanged: (index) => _selectChannel(_channels[index]),
              onNeedsPage: _mount,
              children: [
                for (final channel in _channels)
                  _mounted.contains(channel)
                      ? _listFor(channel)
                      : const SizedBox.shrink(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _listFor(TopicChannel channel) {
    return StatusList(
      controller: _feedFor(channel),
      padding: EdgeInsets.fromLTRB(16, 0, 16, 24),
      dockInset: false,
      emptyTitle: '这个话题还没有内容',
      onOpenStatus: (status) => openStatus(context, status),
      onOpenUser: (user) => openUser(context, user),
      onOpenImage: (pics, index) =>
          openImages(context, pics: pics, index: index),
      onOpenVideo: (videos, index) => openVideos(context, videos, index: index),
      onLink: (url) => handleLink(context, url),
      onEditHistory: (status) => openStatusEditHistory(context, status),
      onLongPressStatus: (status) => showStatusActions(context, status),
    );
  }
}
