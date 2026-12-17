import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../../data/store.dart';
import '../chrome.dart';
import '../routes.dart';
import '../widgets/chrome_reveal.dart';
import '../widgets/common.dart';
import '../widgets/feed_header.dart';
import '../widgets/feed_list.dart';
import '../widgets/pager.dart';
import '../widgets/scroll_anchor.dart';

/// 首页：一条按栏目切换的微博流。顶栏当前栏目下拉与信息流共用一条弹簧，左右滑也能翻。
class FeedPage extends StatefulWidget {
  const FeedPage({super.key});

  @override
  State<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends State<FeedPage>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  final Map<String, FeedController> _controllers = {};
  final Map<String, ScrollController> _scrolls = {};
  final Set<String> _restoredKeys = {};

  /// 从磁盘快照恢复时记下的锚点（停在哪条微博、项内偏移多少）。
  final Map<String, ({String id, int offset})> _snapshotAnchors = {};

  /// 每个栏目当前要显示的「上次刷到这里」分隔条（贴在锚点微博上方）；
  /// 下拉刷新到最新后清掉。
  final Map<String, String> _lastReadMarkers = {};

  /// 上次写进磁盘的列表签名：滚动停手只更新位置，列表没变就不重复编码整批微博。
  final Map<String, String> _snapshotSignatures = {};

  /// 已经挂载过的栏目：没点过的栏目等滑到跟前再挂，别一进 App 就拉全部。
  final Set<String> _mounted = {};
  List<FollowGroup> _groups = const [];
  bool _groupsLoaded = false;
  ChromeController? _chrome;
  Settings? _settings;
  Repo? _repo;
  Store? _store;
  Timer? _saveTimer;
  int _seenHomeRequests = 0;
  bool _restoring = false;
  String _displayedTabKey = '';
  String? _guestLoginPromptKey;

  /// 这个页面创建时所属账号：切号 / 登出后旧页面 dispose 保存不能写进新账号。
  String _ownerId = '';
  bool _ownerCaptured = false;

  /// 最近一次滚动停下时算出的锚点：dispose 时子 Scrollable 已经 detach，
  /// 拿不到 ScrollController.position，只能用这份缓存补存最后位置。
  final Map<String, ({int index, double offset})> _lastAnchors = {};

  /// 顶栏栏目下拉与信息流共用的一条弹簧。
  late final HoboPagerController _pager = HoboPagerController(vsync: this);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadGroups());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _settings = context.read<Settings>();
    _repo = context.read<Repo>();
    _store = context.read<Store>();
    if (!_ownerCaptured) {
      _ownerId = _repo?.session?.uid ?? '';
      _ownerCaptured = true;
    }
    final chrome = context.read<ChromeController>();
    if (!identical(chrome, _chrome)) {
      _chrome?.removeListener(_handleChromeCommand);
      _chrome = chrome..addListener(_handleChromeCommand);
      _seenHomeRequests = chrome.homeRequests;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _saveAnchor(urgent: true);
    _chrome?.removeListener(_handleChromeCommand);
    _pager.dispose();
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    for (final scroll in _scrolls.values) {
      scroll.dispose();
    }
    super.dispose();
  }

  /// 退到后台就记一次位置：进程被系统杀掉时 dispose 不一定会跑。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _saveTimer?.cancel();
      _saveAnchor(urgent: true);
    }
  }

  /// 双击底栏「微博」：刷新并回到最新。
  void _handleChromeCommand() {
    final chrome = _chrome;
    if (chrome == null) return;
    if (chrome.homeRequests != _seenHomeRequests) {
      _seenHomeRequests = chrome.homeRequests;
      chrome.showChrome();
      unawaited(_refreshToLatest());
    }
  }

  Future<void> _scrollToTop() async {
    final scroll = _scrolls[_activeTabKey];
    if (scroll == null || !scroll.hasClients) return;
    await scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  /// 当前真正显示的栏目：设置里的栏目被隐藏时会落到可见的第一个。
  String get _activeTabKey => _displayedTabKey.isNotEmpty
      ? _displayedTabKey
      : (_settings?.feedTabKey ?? '');

  /// 双击底栏「微博」：刷新当前栏目，再回到最新一条。
  Future<void> _refreshToLatest() async {
    final key = _activeTabKey;
    final controller = _controllers[key];
    if (controller == null) return;
    await controller.refresh();
    if (!mounted) return;
    if (controller.error != null) return;
    _clearLastReadMarker(key);
    await _scrollToTop();
    if (mounted) {
      _snapshotSignatures.remove(key);
      _saveTab(key);
    }
  }

  /// 顶栏发布：发完刷新当前栏目并回到最新一条。
  Future<void> _compose() async {
    final published = await openCompose(context);
    if (published != true || !mounted) return;
    context.read<ChromeController>().showChrome();
    await _refreshToLatest();
  }

  /// 横滑经过哪一栏就先把它挂上，松手落格时内容已经在了。
  void _mount(int index) {
    final tabs = _tabsFor();
    if (index < 0 || index >= tabs.length) return;
    final key = tabs[index].key;
    if (_mounted.contains(key)) return;
    setState(() => _mounted.add(key));
  }

  /// 下滑渐进收起顶栏与底栏，上滑或到顶重新露出。
  /// 手指拖动阶段 1:1 跟手，松手按方向与手速吸附（见 [_handleScrollRelease]），
  /// 惯性滚动阶段也能响应快速上滑回看或下滑浏览。
  void _handleScroll(String tabKey, double delta, bool atTop, bool dragging) {
    final chrome = _chrome;
    // 冷启动恢复位置也是一次 jumpTo，别把它当成用户下滑，否则顶栏和底栏
    // 一进 App 就藏起来；非当前栏目 / 非当前 Tab 的残留惯性也不要驱动外壳显隐。
    if (chrome == null ||
        _restoring ||
        tabKey != _activeTabKey ||
        !TickerMode.valuesOf(context).enabled) {
      return;
    }
    if (atTop) {
      chrome.showChrome();
      return;
    }
    if (delta == 0) return;
    if (dragging) {
      chrome.dragReveal(delta);
    } else {
      chrome.flingReveal(delta);
    }
  }

  void _handleScrollRelease(String tabKey) {
    final chrome = _chrome;
    if (chrome == null ||
        _restoring ||
        tabKey != _activeTabKey ||
        !TickerMode.valuesOf(context).enabled) {
      return;
    }
    chrome.releaseReveal();
  }

  /// 只在滚动真正停下后调度锚点保存，避免滚动期间每帧（120Hz）重建 Timer。
  void _handleScrollEnd(String tabKey) {
    if (_restoring ||
        tabKey != _activeTabKey ||
        !TickerMode.valuesOf(context).enabled) {
      return;
    }
    final scroll = _scrolls[tabKey];
    if (scroll != null && scroll.hasClients) {
      final anchor = firstVisibleAnchor(scroll);
      if (anchor != null) _lastAnchors[tabKey] = anchor;
    }
    _scheduleSave();
  }

  Future<void> _openSidebar() async {
    final action = await showFeedSidebar(context);
    if (!mounted || action == null) return;
    if (action == FeedSidebarAction.superTopic) {
      openSuperTopicHub(context);
    } else if (action == FeedSidebarAction.history) {
      openHistory(context);
    } else if (action == FeedSidebarAction.favorites) {
      openFavorites(context);
    } else if (action == FeedSidebarAction.drafts) {
      openDrafts(context);
    } else if (action == FeedSidebarAction.settings) {
      openSettings(context);
    }
  }

  Future<void> _loadGroups() async {
    if (_groupsLoaded || !mounted) return;
    _groupsLoaded = true;
    final repo = context.read<Repo>();
    if (!repo.hasSession()) return;
    try {
      final groups = await repo.followGroups();
      if (mounted && groups.isNotEmpty) setState(() => _groups = groups);
    } on Object {
      // 分组拉不到不影响内置栏目。
    }
  }

  List<FeedTabSelection> _tabsFor() {
    final repo = context.read<Repo>();
    final guest = !repo.hasSession();
    final tabs = <FeedTabSelection>[
      const FeedTabSelection(FeedTabItem.follow),
      const FeedTabSelection(FeedTabItem.recommend),
      if (!guest) const FeedTabSelection(FeedTabItem.circle),
      if (!guest) const FeedTabSelection(FeedTabItem.special),
      if (!guest) const FeedTabSelection(FeedTabItem.secret),
      if (!guest) const FeedTabSelection(FeedTabItem.local),
      const FeedTabSelection(FeedTabItem.favorites),
      const FeedTabSelection(FeedTabItem.nearby),
      for (final group in _groups) FeedTabSelection(FeedTabItem.group, group),
    ];
    final visible = _settings?.visibleFeedTabs;
    if (visible != null) {
      tabs.removeWhere((tab) => !visible.contains(tab.key));
      if (tabs.isEmpty) {
        tabs.add(
          FeedTabSelection(
            guest ? FeedTabItem.recommend : FeedTabItem.follow,
          ),
        );
      }
    }
    return tabs;
  }

  bool _requiresLogin(FeedTabItem item) => switch (item) {
    FeedTabItem.follow ||
    FeedTabItem.circle ||
    FeedTabItem.special ||
    FeedTabItem.secret ||
    FeedTabItem.local ||
    FeedTabItem.group => true,
    _ => false,
  };

  FeedController _controllerFor(FeedTabSelection selection) {
    final key = selection.key;
    return _controllers.putIfAbsent(key, () {
      final controller = _createController(selection);
      // 上次落盘的列表先原样铺回来（不联网），所以停在哪条、那条前面的内容都还在。
      final snapshot = _store?.feedSnapshot(_owner(), key);
      if (snapshot != null) {
        controller.restore(
          snapshot.items,
          cursor: snapshot.cursor,
          page: snapshot.page,
          atEnd: snapshot.atEnd,
        );
        _snapshotAnchors[key] = (id: snapshot.anchorId, offset: snapshot.offset);
      }
      return controller;
    });
  }

  FeedController _createController(FeedTabSelection selection) {
    final repo = context.read<Repo>();
    switch (selection.item) {
        case FeedTabItem.follow:
          return FeedController(
            (cursor, {required force}) =>
                repo.friends(maxId: cursor, force: force),
          );
        case FeedTabItem.circle:
          return FeedController(
            (cursor, {required force}) =>
                repo.circle(maxId: cursor, force: force),
          );
        case FeedTabItem.recommend:
          return FeedController(
            (cursor, {required force}) =>
                repo.recommendFeed(cursor: cursor, force: force),
          );
        case FeedTabItem.special:
          return FeedController(
            (cursor, {required force}) =>
                repo.special(maxId: cursor, force: force),
          );
        case FeedTabItem.secret:
          return FeedController(
            (cursor, {required force}) =>
                repo.secret(maxId: cursor, force: force),
          );
        case FeedTabItem.local:
          return FeedController(
            (cursor, {required force}) =>
                repo.localFollows(maxId: cursor, force: force),
          );
        case FeedTabItem.favorites:
          return FeedController(
            (cursor, {required force}) =>
                repo.favoriteFeed(cursor: cursor, force: force),
          );
        case FeedTabItem.nearby:
          return FeedController(
            (cursor, {required force}) => repo.nearby(
              context.read<Settings>().nearbyCustom
                  ? '${context.read<Settings>().nearbyPlaceLat}'
                  : '31.23',
              context.read<Settings>().nearbyCustom
                  ? '${context.read<Settings>().nearbyPlaceLon}'
                  : '121.47',
              maxId: cursor,
              force: force,
            ),
          );
        case FeedTabItem.group:
          final gid = selection.group?.gid ?? '';
          return FeedController(
            (cursor, {required force}) => repo.groupFeed(gid, maxId: cursor),
          );
        case FeedTabItem.original:
        case FeedTabItem.none:
          return FeedController(
            (cursor, {required force}) =>
                repo.recommendFeed(cursor: cursor, force: force),
          );
    }
  }

  ScrollController _scrollFor(String key) =>
      _scrolls.putIfAbsent(key, ScrollController.new);

  void _ensureLoaded(FeedController controller, String key) {
    if (controller.started || controller.loading) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await controller.ensureLoaded();
      // 列表加载完才有下标可落位：FeedPage 不监听控制器，这里主动补一次。
      if (mounted) _maybeRestore(controller, key);
    });
  }

  /// 回到上次停下的那条微博。
  ///
  /// 位置以每次停滚都会更新的 [Settings.feedAnchor] 为准；它指向的那条不在
  /// 当前列表里时，才退回快照里自带的锚点，最后才是旧版的下标兜底。
  void _maybeRestore(FeedController controller, String key) {
    if (_restoredKeys.contains(key)) return;
    if (!controller.started || controller.items.isEmpty) return;
    _restoredKeys.add(key);

    final saved = _settings?.feedAnchor(_owner(), key);
    final snapshot = _snapshotAnchors[key];
    var index = -1;
    var offset = 0.0;
    String? markerId;

    if (saved != null) {
      index = controller.items.indexWhere((status) => status.id == saved.id);
      if (index >= 0) {
        markerId = saved.id;
        offset = saved.offset.toDouble();
      }
    }

    if (index < 0 && snapshot != null) {
      index = controller.items.indexWhere((status) => status.id == snapshot.id);
      if (index >= 0) {
        markerId = snapshot.id;
        offset = snapshot.offset.toDouble();
      }
    }

    if (index < 0 && saved != null) {
      index = saved.index.clamp(0, controller.items.length - 1);
      offset = saved.offset.toDouble();
    }
    if (index < 0) return;
    if (index == 0 && offset <= 0) return;
    // 分隔条要露在顶端，落点按这一项的开头算（而不是上次滚到一半的偏移）。
    if (markerId != null) offset = 0;

    if (markerId != null) {
      _lastReadMarkers[key] = markerId;
      // 从网络首屏加载完再回到这儿时（没有快照的旧安装），这次 build 已经过去，
      // 补一帧 setState 才能把分隔条画出来。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
    final scroll = _scrollFor(key);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      _restoring = true;
      try {
        await restoreScrollTo(scroll, index, offset);
      } finally {
        _restoring = false;
      }
    });
  }

  String _owner() => _ownerId;

  /// 切号时旧页面仍把最后进度写回旧 owner；登出（session 已清空）不回写，
  /// 否则会覆盖 logout 时 clearFeedSnapshots 的清空结果。
  bool get _canSaveOwner {
    if ((_repo?.session?.uid ?? '') == _ownerId) return true;
    return _repo?.session != null;
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 700), _saveAnchor);
  }

  static const _snapshotMaxItems = 60;
  static const _snapshotLeadItems = 15;

  void _saveAnchor({bool urgent = false}) =>
      _saveTab(_activeTabKey, urgent: urgent);

  /// 记下某个栏目此刻的锚点，并把当前列表 / 游标一起存成续看快照。
  void _saveTab(String key, {bool urgent = false}) {
    if (!_canSaveOwner) return;
    final settings = _settings;
    final store = _store;
    if (settings == null || store == null) return;
    final controller = _controllers[key];
    if (controller == null || controller.items.isEmpty) return;
    final scroll = _scrolls[key];
    ({int index, double offset})? anchor;
    if (scroll != null && scroll.hasClients) {
      anchor = firstVisibleAnchor(scroll);
      if (anchor != null) _lastAnchors[key] = anchor;
    }
    anchor ??= _lastAnchors[key] ?? (index: 0, offset: 0);
    final index = anchor.index;
    if (index < 0 || index >= controller.items.length) return;
    final items = controller.items;
    var from = 0;
    var to = items.length;
    if (to - from > _snapshotMaxItems) {
      final maxStart = items.length - _snapshotMaxItems;
      from = (index - _snapshotLeadItems).clamp(0, maxStart);
      to = from + _snapshotMaxItems;
    }
    final slice = items.sublist(from, to);
    final anchorIndex = (index - from).clamp(0, slice.length - 1);
    final anchorId = slice[anchorIndex].id.isNotEmpty
        ? slice[anchorIndex].id
        : items[index].id;
    final offset = anchor.offset.round();
    settings.applyFeedAnchor(_owner(), key, items[index].id, index, offset);
    final signature =
        '${_owner()}:$from:$to:${items.length}:${slice.first.id}:${slice.last.id}:'
        '${controller.cursor}:${controller.page}:${controller.atEnd}';
    if (!urgent && _snapshotSignatures[key] == signature) return;
    _snapshotSignatures[key] = signature;
    store.saveFeedSnapshot(
      _owner(),
      key,
      FeedSnapshot(
        items: slice,
        anchorId: anchorId,
        index: anchorIndex,
        offset: offset,
        cursor: controller.cursor,
        page: controller.page,
        atEnd: controller.atEnd,
      ),
      urgent: urgent,
    );
  }

  void _clearLastReadMarker(String key) {
    if (_lastReadMarkers.remove(key) == null) return;
    if (mounted) setState(() {});
  }

  void _select(FeedTabSelection selection) {
    if (selection.key == _displayedTabKey) return;
    _saveTimer?.cancel();
    _saveAnchor();
    final settings = context.read<Settings>();
    final guest = !context.read<Repo>().hasSession();
    settings.applyFeedTab(selection);
    settings.applyFeedTabKey(selection.key);
    context.read<ChromeController>().showChrome();
    setState(() {
      // 访客点「关注」等需登录栏目：切到登录提示空态作为反馈，而不是静默弹回推荐。
      _guestLoginPromptKey =
          guest && _requiresLogin(selection.item) ? selection.key : null;
      _mounted.add(selection.key);
    });
  }

  @override
  Widget build(BuildContext context) {
    // visibleFeedTabs 每次返回新的 Set.unmodifiable 视图，转成值相等的字符串签名，
    // 避免无关设置项通知时误判变化而重建整棵信息流。
    final (:feedTabKey, :visibleSignature) = context
        .select<Settings, ({String feedTabKey, String visibleSignature})>(
          (s) => (
            feedTabKey: s.feedTab.key,
            visibleSignature: s.visibleFeedTabs?.join('\x00') ?? '*',
          ),
        );
    final hasSession = context.select<Repo, bool>((r) => r.hasSession());
    final tabs = _tabsFor();
    var selected = tabs.firstWhere(
      (tab) => tab.key == feedTabKey,
      orElse: () => tabs.first,
    );
    if (!tabs.any((tab) => tab.key == selected.key)) {
      selected = tabs.first;
    }
    final guest = !hasSession;
    // 纯本地模式默认落推荐流；但用户主动点到需登录栏目时保留选中，
    // 由下方登录提示页给出明确反馈。
    if (guest &&
        _requiresLogin(selected.item) &&
        _guestLoginPromptKey != selected.key) {
      selected = tabs.firstWhere(
        (tab) => tab.item == FeedTabItem.recommend,
        orElse: () => tabs.first,
      );
    }
    assert(visibleSignature.isNotEmpty);
    _displayedTabKey = selected.key;
    _mounted.add(selected.key);
    _pager.setCount(tabs.length);
    final selectedIndex = tabs
        .indexWhere((tab) => tab.key == selected.key)
        .clamp(0, tabs.length - 1);

    // 只给已挂载的栏目建控制器 / 取数据，滑到跟前才挂；访客的登录占位页不拉数据。
    for (final tab in tabs) {
      if (!_mounted.contains(tab.key)) continue;
      if (guest && _requiresLogin(tab.item)) continue;
      final controller = _controllerFor(tab);
      _ensureLoaded(controller, tab.key);
      _maybeRestore(controller, tab.key);
    }

    final topPadding = MediaQuery.paddingOf(context).top;
    final headerHeight = topPadding + FeedHeader.height;
    final headerBar = FeedHeader(
      topPadding: topPadding,
      tabs: tabs,
      selected: selected,
      onSelectTab: _select,
      onCompose: _compose,
      onMenu: () => unawaited(_openSidebar()),
    );
    return Surface(
      color: SurfaceLevel.page.colorOf(context.colorScheme),
      child: Stack(
        children: [
          Positioned.fill(
            child: HoboPager(
              controller: _pager,
              index: selectedIndex,
              onIndexChanged: (index) {
                if (index >= 0 && index < tabs.length) _select(tabs[index]);
              },
              onNeedsPage: _mount,
              children: [
                for (final tab in tabs)
                  _mounted.contains(tab.key)
                      ? _tabPage(tab, headerHeight: headerHeight, guest: guest)
                      : const SizedBox.shrink(),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: HoboChromeReveal(
              chrome: context.read<ChromeController>(),
              hiddenOffset: const Offset(0, -1),
              child: headerBar,
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabPage(
    FeedTabSelection tab, {
    required double headerHeight,
    required bool guest,
  }) {
    final needsLogin = guest && _requiresLogin(tab.item);
    if (needsLogin) {
      return Padding(
        padding: EdgeInsets.only(top: headerHeight),
        child: HoboEmpty(
          title: '登录后可以看关注流',
          message: '纯本地模式只能浏览推荐与收藏',
          action: TextButton(
            onPressed: () => openLogin(context),
            child: const Text('去登录'),
          ),
        ),
      );
    }
    return StatusList(
      key: ValueKey('feed-${tab.key}'),
      controller: _controllerFor(tab),
      scrollController: _scrollFor(tab.key),
      onScroll: (delta, atTop, dragging) =>
          _handleScroll(tab.key, delta, atTop, dragging),
      onScrollRelease: () => _handleScrollRelease(tab.key),
      onScrollEnd: () => _handleScrollEnd(tab.key),
      dockInset: true,
      padding: EdgeInsets.fromLTRB(
        16,
        headerHeight + 8,
        16,
        pageBottomInset(context),
      ),
      emptyTitle: guest ? '这里还没有内容' : '还没有微博',
      emptyMessage: guest ? '登录后内容会更全' : '下拉刷新试试',
      onRefresh: () async {
        context.read<ChromeController>().showChrome();
        final controller = _controllerFor(tab);
        await controller.refresh();
        if (!mounted) return;
        if (controller.error != null) return;
        // 刷新到最新以后，旧的「上次刷到这里」就没有意义了。
        _clearLastReadMarker(tab.key);
        _snapshotSignatures.remove(tab.key);
        _saveTab(tab.key);
      },
      lastReadBeforeId: _lastReadMarkers[tab.key],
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
