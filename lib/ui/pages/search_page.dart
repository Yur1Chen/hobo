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
import '../widgets/remote_image.dart';
import '../widgets/user_list.dart';

enum _SearchMode { feed, users, topics }

/// 发现页：搜索、热搜榜、搜索历史。
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.initialQuery = '', this.showBack = true});

  final String initialQuery;
  final bool showBack;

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
  bool _updatingInput = false;
  int _suggestSeq = 0;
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
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _input.dispose();
    _focus.dispose();
    _pager.dispose();
    _feed?.dispose();
    _users?.dispose();
    super.dispose();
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
      // 从发现页热搜/历史点进来的搜索结果页是压在发现页上的一层：
      // 清空输入直接退回下面那张发现页，别在原地再叠一张一模一样的发现页。
      if (widget.showBack && widget.initialQuery.isNotEmpty) {
        final navigator = Navigator.maybeOf(context);
        if (navigator != null && navigator.canPop()) {
          navigator.pop();
          return;
        }
      }
      setState(() {
        _draft = '';
        _query = '';
        _suggestions = const [];
        _followedCandidates = const [];
      });
      if (_hot.isEmpty && !_loadingHot) _loadHot();
      return;
    }
    final repo = context.read<Repo>();
    final localFollowed = repo.matchFollowedUsersLocally(text);
    setState(() {
      _draft = text;
      // 编辑关键词时回到候选项视图，随时能看到已关注博主推荐与关键词联想。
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

  Future<void> _loadHot() async {
    setState(() {
      _loadingHot = true;
      _hotError = null;
    });
    try {
      final repo = context.read<Repo>();
      final items = await repo.hot(board: _hotBoard);
      if (!mounted) return;
      setState(() {
        _hot = items;
        _loadingHot = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _hotError = e.toString();
        _loadingHot = false;
      });
    }
  }

  /// 点「热搜榜」胶囊：开完整榜单，回来时若选了某一条就直接搜它。
  Future<void> _openHotBoard() async {
    final picked = await openHotBoard(context, board: _hotBoard);
    if (!mounted || picked == null || picked.isEmpty) return;
    _submit(picked);
  }

  void _submit(String text) {
    final query = text.trim();
    if (query.isEmpty) return;
    // 发现页是底栏的一级页面，自己没有路由可退：点热搜就另起一页搜索，
    // 返回时才回得到发现页，而不是把整个 App 退掉。
    if (!widget.showBack) {
      _focus.unfocus();
      context.read<Settings>().pushSearchHistory(query);
      openSearch(context, query: query);
      return;
    }
    _debounce?.cancel();
    _suggestSeq++;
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
      _query = query;
      _draft = query;
      _suggestions = const [];
      _followedCandidates = const [];
      _mode = _SearchMode.feed;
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
    setState(() => _loadingTopics = true);
    try {
      final topics = await context.read<Repo>().searchTopics(query);
      if (mounted) {
        setState(() {
          _topics = topics;
          _loadingTopics = false;
        });
      }
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _loadingTopics = false);
      showHoboToast(context, e.toString(), level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final searchFill = dark
        ? scheme.surfaceContainerHigh
        : const Color(0xFFFFFFFF);
    // 不要题头：搜索框直接占顶栏这一行，给足胶囊底色与细描边让可点区域一目了然。
    final searchCapsule = DecoratedBox(
      decoration: ShapeDecoration(
        color: searchFill,
        shape: AppShape.full.copyWith(
          side: BorderSide(
            color: scheme.outlineVariant.withValues(
              alpha: dark ? 0.36 : 0.65,
            ),
            width: 0.7,
          ),
        ),
        shadows: dark
            ? null
            : const [
                BoxShadow(
                  color: Color(0x0A000000),
                  blurRadius: 8,
                  offset: Offset(0, 1),
                ),
              ],
      ),
      child: SearchField(
        controller: _input,
        focusNode: _focus,
        height: 40,
        fill: searchFill,
        hintText: '搜索微博、用户、话题',
        // 带返回键的搜索页不再放右侧清除按钮，避免和回退箭头重复。
        showClear: !widget.showBack,
        onSubmitted: () => _submit(_input.text),
        onChanged: (_) {},
      ),
    );
    final leadingWidth = widget.showBack
        ? appBarLeadingWidth(isCompactBar(context, ViewScope.isMobileOf(context)))
        : 0.0;
    return PrismScaffold(
      bar: HoboAppBar(
        leading: widget.showBack ? const HoboBackButton() : null,
        // 返回键占掉左侧 leadingWidth，右侧同步留出等宽空白，让胶囊在整页中居中对称。
        title: widget.showBack
            ? Padding(
                padding: EdgeInsetsDirectional.only(end: leadingWidth),
                child: searchCapsule,
              )
            : searchCapsule,
        titleSpacing: widget.showBack ? 4 : 16,
        toolbarHeight: 56,
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_query.isEmpty) {
      return _draft.isNotEmpty ? _buildCandidates() : _buildDiscover();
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
          padding: EdgeInsets.fromLTRB(16, 0, 16, 24),
          dockInset: false,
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

  Widget _buildDiscover() {
    final settings = context.watch<Settings>();
    final history = settings.searchHistory;
    final children = <Widget>[];
    if (history.isNotEmpty) {
      children.add(
        Row(
          children: [
            Text(
              '搜索历史',
              style: AppTextStyle.headline.of(context).copyWith(
                fontSize: 15,
                color: context.colorScheme.onSurface,
              ),
            ),
            const Spacer(),
            HoboBarAction(
              label: '清空',
              onPressed: () => settings.clearSearchHistory(),
            ),
          ],
        ),
      );
      children.add(const SizedBox(height: 8));
      children.add(
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in history)
              HoboRemovableChip(
                label: item,
                onPressed: () => _submit(item),
                onDeleted: () => settings.removeSearchHistory(item),
              ),
          ],
        ),
      );
      children.add(const SizedBox(height: 20));
    }

    final boards = HotBoard.values
        .where((board) => settings.hotBoards.contains(board))
        .toList();
    if (boards.isNotEmpty) {
      children.add(
        Row(
          children: [
            // 标题换成胶囊：点它开完整热搜榜（发现页只铺前 30 条，榜单页给全量）。
            HoboCard(
              radius: 999,
              padding: const EdgeInsets.fromLTRB(14, 6, 9, 6),
              onPressed: () => unawaited(_openHotBoard()),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '热搜榜',
                    style: AppTextStyle.headline.of(context).copyWith(
                      fontSize: 15,
                      color: context.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(width: 1),
                  GlyphIcon(
                    Glyphs.chevronForward,
                    size: 16,
                    color: context.colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
            const Spacer(),
            IconButton(
              onPressed: _loadHot,
              tooltip: '刷新热搜',
              icon: const GlyphIcon(HoboGlyphs.refresh, size: 18),
            ),
          ],
        ),
      );
      children.add(const SizedBox(height: 8));
      children.add(
        SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: boards.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final board = boards[index];
              return Chip(
                label: board.label,
                selected: board == _hotBoard,
                onPressed: () {
                  setState(() => _hotBoard = board);
                  _loadHot();
                },
              );
            },
          ),
        ),
      );
      children.add(const SizedBox(height: 10));
      if (_loadingHot) {
        children.add(
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: ActivityIndicator(size: 22)),
          ),
        );
      } else if (_hotError != null) {
        children.add(
          HoboEmpty(
            title: '热搜加载失败',
            message: _hotError,
            action: TextButton(onPressed: _loadHot, child: const Text('重试')),
          ),
        );
      } else {
        children.add(
          HoboCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final item in _hot.take(30))
                  HoboRow(
                    title: '${item.rank}. ${item.title}',
                    subtitle: item.label.isEmpty ? null : item.label,
                    onPressed: () => _submit(item.title),
                  ),
              ],
            ),
          ),
        );
      }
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
                    if (user.verified) ...[
                      const SizedBox(width: 4),
                      const VerifiedBadge(size: 13),
                    ],
                    if (user.membership != Membership.none) ...[
                      const SizedBox(width: 4),
                      MemberBadge(svip: user.membership == Membership.svip),
                    ],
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
