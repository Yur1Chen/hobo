import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../routes.dart';
import 'common.dart';
import 'image_actions.dart';
import 'refresh.dart';
import 'status_card.dart';

/// 一条可以一直往下翻的微博流。分页游标就是接口回的那个 `since_id` / `max_id`；
/// 消息中心这类接口回的是页码，用 [FeedController.paged] 建。
class FeedController extends ChangeNotifier {
  FeedController(this._loader, {this.pageSize = 20}) : _paged = null;

  /// 页码翻页的源：没有游标，到底没有由 [FeedPage.hasMore] 说明。
  FeedController.paged(this._paged, {this.pageSize = 20}) : _loader = null;

  final Future<FeedPage> Function(String? cursor, {required bool force})?
  _loader;
  final Future<FeedPage> Function(int page, {required bool force})? _paged;
  final int pageSize;

  final List<Status> items = [];
  String? _cursor;
  int _page = 0;
  bool _started = false;
  bool _disposed = false;
  bool loading = false;
  bool loadingMore = false;
  bool refreshing = false;
  bool atEnd = false;
  String? error;

  bool get started => _started;
  bool get isEmpty => items.isEmpty;
  String? get cursor => _cursor;
  int get page => _page;

  /// 页面在请求还没回来时被关掉是很常见的事，别让回来的那一帧再撞上去。
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> ensureLoaded() async {
    if (_started) return;
    await refresh();
  }

  /// 用上次落盘的列表 / 游标恢复：不发起网络请求，用户下拉刷新才回源。
  ///
  /// 列表原样铺回来，所以上次刷到的那条、以及它前面的内容都还在；
  /// 续页接着上次的游标与页码走，不会从第一页重新拉一遍。
  void restore(
    List<Status> saved, {
    String? cursor,
    int page = 1,
    bool atEnd = false,
  }) {
    items.clear();
    final seen = <String>{};
    for (final status in saved) {
      final id = status.id;
      if (id.isNotEmpty && !seen.add(id)) continue;
      items.add(status);
    }
    _cursor = cursor;
    _page = page < 1 ? 1 : page;
    this.atEnd = atEnd;
    _started = true;
    error = null;
    _notify();
  }

  Future<void> refresh() async {
    if (loading || refreshing) return;
    _started = true;
    refreshing = loading = true;
    error = null;
    _notify();
    try {
      final paged = _paged;
      final page = paged != null
          ? await paged(1, force: true)
          : await _loader!(null, force: true);
      items
        ..clear()
        ..addAll(_dedupe(page.items));
      _page = 1;
      _cursor = page.sinceId;
      atEnd = paged != null
          ? page.hasMore == false || page.items.isEmpty
          : page.sinceId == null || page.items.isEmpty;
    } on Object catch (e) {
      error = e.toString();
    } finally {
      loading = false;
      refreshing = false;
      _notify();
    }
  }

  Future<void> loadMore() async {
    if (loading || loadingMore || atEnd) return;
    loadingMore = true;
    _notify();
    try {
      final paged = _paged;
      final page = paged != null
          ? await paged(_page + 1, force: false)
          : await _loader!(_cursor, force: false);
      final fresh = _dedupe(page.items);
      items.addAll(fresh);
      if (paged != null) {
        _page += 1;
        if (page.hasMore == false || page.items.isEmpty) atEnd = true;
      } else {
        final next = page.sinceId;
        if (next == null ||
            next.isEmpty ||
            page.items.isEmpty ||
            (next == _cursor && fresh.isEmpty)) {
          atEnd = true;
        }
        _cursor = next ?? _cursor;
      }
    } on Object catch (e) {
      error = e.toString();
    } finally {
      loadingMore = false;
      _notify();
    }
  }

  List<Status> _dedupe(List<Status> page) {
    final seen = items.map((s) => s.id).toSet();
    return [
      for (final status in page)
        if (!seen.contains(status.id)) status,
    ];
  }

  void replace(Status status) {
    final index = items.indexWhere((s) => s.id == status.id);
    if (index < 0) return;
    items[index] = status;
    _notify();
  }

  /// 按 id 局部更新当前最新条目的字段，避免异步回调拿旧快照覆盖期间的点赞/转发改动。
  void updateById(String id, Status Function(Status current) transform) {
    if (id.isEmpty) return;
    final index = items.indexWhere((s) => s.id == id);
    if (index < 0) return;
    final next = transform(items[index]);
    if (identical(next, items[index])) return;
    items[index] = next;
    _notify();
  }

  void remove(String id) {
    items.removeWhere((s) => s.id == id || s.mid == id);
    _notify();
  }
}

/// 点赞：先改本地卡片，失败再撤回。列表本身没有独立状态，乐观更新最顺手。
///
/// 个人主页的几个栏目各有自己的 [FeedController]，但行为要跟信息流一致，
/// 所以抽成顶层函数共用。
Future<void> toggleStatusLike(
  BuildContext context,
  FeedController controller,
  Status status,
) async {
  final repo = context.read<Repo>();
  final settings = context.read<Settings>();
  // 刚被微博限流过就别再「先点亮再回弹」了，直接说清楚。
  if (repo.likeBlocked) {
    showHoboToast(context, '点赞太频繁，稍后再试', level: BannerLevel.warning);
    return;
  }
  if (settings.confirmLike && !status.liked) {
    final ok = await showHoboConfirm(
      context,
      title: '给 @${status.user?.name ?? '这条'} 点个赞？',
      confirmText: '点赞',
    );
    if (ok != true || !context.mounted) return;
  }
  final next = !status.liked;
  controller.replace(
    status.copyWith(
      liked: next,
      attitudes: (status.attitudes + (next ? 1 : -1)).clamp(0, 1 << 30),
    ),
  );
  try {
    await repo.like(status.id, liked: status.liked);
  } on Object catch (e) {
    if (!context.mounted) return;
    controller.replace(status);
    showHoboToast(
      context,
      e.toString(),
      level: repo.likeBlocked ? BannerLevel.warning : BannerLevel.error,
    );
  }
}

/// 收藏：本机立刻生效，登录态且开启同步时顺带同步到微博收藏夹。
Future<void> toggleStatusFavorite(
  BuildContext context,
  FeedController controller,
  Status status,
) async {
  final repo = context.read<Repo>();
  final result = await repo.toggleFavorite(status);
  controller.updateById(
    status.id,
    (current) => current.copyWith(favorited: result.favorited),
  );
  if (!context.mounted) return;
  final label = result.favorited ? '已收藏' : '已取消收藏';
  final error = result.syncError;
  showHoboToast(
    context,
    error == null ? label : '$label，微博收藏失败：$error',
    level: error == null ? BannerLevel.info : BannerLevel.warning,
  );
}

/// 转发：弹输入框，成功后把卡片上的转发数 +1。
Future<void> repostStatus(
  BuildContext context,
  FeedController controller,
  Status status,
) async {
  final text = await showHoboInputDialog(
    context,
    title: '转发',
    hint: '说点什么（可留空）',
    multiline: true,
    confirmText: '转发',
  );
  if (text == null || !context.mounted) return;
  final repo = context.read<Repo>();
  await runGuarded(context, () async {
    await repo.repost(status.id, status.mid, text);
    if (!context.mounted) return;
    controller.replace(status.copyWith(reposts: status.reposts + 1));
    showHoboToast(context, '已转发');
  });
}

/// 微博列表：滚动到底自动翻页，空态与错误态统一。
class StatusList extends StatefulWidget {
  const StatusList({
    super.key,
    required this.controller,
    this.scrollController,
    this.onScroll,
    this.onScrollRelease,
    this.onScrollEnd,
    this.leading = const [],
    this.headerSliver,
    this.header,
    this.padding,
    this.onOpenStatus,
    this.onOpenUser,
    this.onOpenImage,
    this.onOpenVideo,
    this.onLongPressStatus,
    this.onMoreStatus,
    this.onEditHistory,
    this.onLink,
    this.emptyTitle = '这里还没有内容',
    this.emptyMessage,
    this.emptyAction,
    this.dockInset = true,
    this.onRefresh,
    this.refreshInset,
    this.lastReadBeforeId,
  });

  final FeedController controller;

  /// 外层注入的滚动控制器（保存 / 恢复位置、刷新后回顶）；不传则内部自建。
  final ScrollController? scrollController;

  /// 每次滚动回报 `(delta, atTop, dragging)`：delta > 0 是往下翻，
  /// dragging 表示这一下是不是手指直接拖动（惯性滚动为 false）。
  final void Function(double delta, bool atTop, bool dragging)? onScroll;

  /// 手指拖动结束（松手或开始惯性滚动）时回调，用于底栏吸附。
  final VoidCallback? onScrollRelease;

  /// 滚动完全停止（含惯性结束）时回调，用于节流保存续看锚点，避免滚动期间高频重建定时器。
  final VoidCallback? onScrollEnd;
  final List<Widget> leading;

  /// 钉在列表顶部的 sliver（个人页的折叠头）。给了它就用 CustomScrollView，
  /// 其余页面仍然是 ListView，行为不变。
  final Widget? headerSliver;
  final Widget? header;
  final EdgeInsets? padding;
  final ValueChanged<Status>? onOpenStatus;
  final ValueChanged<User>? onOpenUser;
  final void Function(List<Pic> pics, int index)? onOpenImage;
  /// 点视频封面：`(这条微博的全部视频, 当前第几个)`，多视频微博靠它从任意一段进播放页。
  final void Function(List<VideoInfo> videos, int index)? onOpenVideo;
  final ValueChanged<Status>? onLongPressStatus;
  final ValueChanged<Status>? onMoreStatus;
  final ValueChanged<Status>? onEditHistory;

  /// 正文里的链接（`@`、话题、网页、「查看图片」）。
  final ValueChanged<String>? onLink;
  final String emptyTitle;
  final String? emptyMessage;
  final Widget? emptyAction;
  final bool dockInset;

  /// 下拉刷新；不传就刷这个列表自己的控制器。
  final Future<void> Function()? onRefresh;

  /// 刷新指示器的落点；不传按内容留白算。折叠头这种「顶部被固定占住」的
  /// 页面要显式给，否则药丸会压在封面上。
  final double? refreshInset;

  /// 在指定微博前面插一行「上次刷到这里」。值为那条微博的 id；
  /// 刷新到最新后由列表页清空。
  final String? lastReadBeforeId;

  @override
  State<StatusList> createState() => _StatusListState();
}

class _StatusListState extends State<StatusList> {
  ScrollController? _ownedScroll;
  double _lastPixels = 0;
  bool _loadMoreQueued = false;
  bool _dragging = false;
  final Stopwatch _scrollClock = Stopwatch()..start();
  int? _lastNotificationUs;
  final Map<String, int> _voteEnrichAttempted = {};

  ScrollController get _scroll => widget.scrollController ?? (_ownedScroll ??= ScrollController());

  /// 点赞：先改本地卡片，失败再撤回。列表页没有独立状态，乐观更新最顺手。
  Future<void> _toggleLike(Status status) =>
      toggleStatusLike(context, widget.controller, status);

  /// 收藏：本机立刻生效，登录态顺带写微博收藏夹。
  Future<void> _toggleFavorite(Status status) =>
      toggleStatusFavorite(context, widget.controller, status);

  /// 转发：弹输入框，成功后把卡片上的转发数 +1。
  Future<void> _repost(Status status) =>
      repostStatus(context, widget.controller, status);

  void _openComments(Status status) => widget.onOpenStatus?.call(status);

  void _longPressImage(List<Pic> pics, int index) =>
      showImageActions(context, pics: pics, index: index);


  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant StatusList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onChanged);
      widget.controller.addListener(_onChanged);
      _voteEnrichAttempted.clear();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    _ownedScroll?.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    final nowUs = _scrollClock.elapsedMicroseconds;
    final previousUs = _lastNotificationUs;
    _lastNotificationUs = nowUs;
    // 隐藏 Tab / 退后台期间被静音的惯性滚动恢复后，第一帧会按隐藏时长跳到终点，
    // 这不是用户正在滑动，不能拿来驱动顶栏/底栏显隐。
    // 注意：滚动通知可能在帧外（鼠标/拖动/动画触发）派发，不能用 currentFrameTimeStamp。
    final resumed = notification is ScrollUpdateNotification &&
        notification.dragDetails == null &&
        previousUs != null &&
        nowUs - previousUs > 300000;
    // 内容不足一屏（可滚动余量过小）时不隐藏顶栏与底栏。
    final shortList = notification.metrics.maxScrollExtent <= 120;
    if (notification is ScrollStartNotification) {
      if (notification.dragDetails != null) _dragging = true;
    } else if (notification is ScrollUpdateNotification) {
      if (notification.dragDetails != null) {
        _dragging = true;
      } else if (_dragging) {
        _dragging = false;
        widget.onScrollRelease?.call();
      }
      final pixels = notification.metrics.pixels;
      final delta = pixels - _lastPixels;
      _lastPixels = pixels;
      final dragging = notification.dragDetails != null;
      if (resumed) {
        // 仍更新 _lastPixels，只是不对 chrome 回报这一跳变。
      } else if (shortList) {
        widget.onScroll?.call(0, true, false);
      } else if (dragging ? delta.abs() > 0.05 : delta.abs() > 0.5) {
        // 顶部 24dp 内视为仍在顶栏安全区，自动保持露出，兼顾防露空与起步跟手。
        // 120Hz 下慢速手指滑动单帧位移常低于 0.5dp，拖动期间放宽至 0.05dp 保证丝滑跟手。
        widget.onScroll?.call(delta, pixels <= 24, dragging);
      }
    } else if (notification is ScrollEndNotification) {
      if (_dragging) {
        _dragging = false;
        widget.onScrollRelease?.call();
      }
      widget.onScroll?.call(
        0,
        shortList || notification.metrics.pixels <= 24,
        false,
      );
      widget.onScrollEnd?.call();
    }
    final controller = widget.controller;
    if (notification.metrics.extentAfter < 600 &&
        !controller.loading &&
        !controller.loadingMore &&
        !controller.atEnd) {
      _scheduleLoadMore(controller);
    }
    return false;
  }

  /// 滚动通知有时是在布局里派发的（列表刚变长就起了一次轮），那期间
  /// 控制器一 notify 就是「帧内调度重建」，所以把续页推到帧末。
  void _scheduleLoadMore(FeedController controller) {
    if (_loadMoreQueued) return;
    _loadMoreQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadMoreQueued = false;
      if (mounted) controller.loadMore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    // 监听全站删除集合：从任意「更多」菜单删除自己的微博后，所有列表立刻同步移除。
    try {
      final deletedCount = context.select<Repo, int>(
        (r) => r.deletedStatusIds.length,
      );
      if (deletedCount > 0) {
        final repo = context.read<Repo>();
        controller.items.removeWhere((s) => repo.isDeleted(s.id));
      }
    } on ProviderNotFoundException {
      // 单测里未注入 Repo 时安全跳过。
    }
    final hasHeader = widget.headerSliver != null;
    if (controller.loading && controller.items.isEmpty && !hasHeader) {
      return const HoboLoading(label: '正在加载…');
    }
    // 平板双栏：右栏正在显示哪一条。手机上没有 [DetailPaneScope]，恒为 null。
    final selection = DetailPaneScope.maybeOf(context)?.selection;
    final rawPadding =
        widget.padding ??
        EdgeInsets.fromLTRB(
          12,
          pageTopInset(context),
          12,
          (widget.dockInset ? pageBottomInset(context) : 24),
        );
    // 圆角外卡 + 贴边灰带：统一收紧外层左右留白到 12px，避免卡片缩得太窄。
    final padding = rawPadding.copyWith(left: 12, right: 12);
    return HoboRefresh(
      onRefresh: widget.onRefresh ?? controller.refresh,
      // 指示器别落在浮动顶栏底下：列表自己的留白不够时按顶栏高度兜底。
      topInset:
          widget.refreshInset ??
          (padding.top < pageTopInset(context)
              ? pageTopInset(context)
              : padding.top),
      child: hasHeader
          ? _buildWithHeader(controller, padding, selection)
          : controller.items.isEmpty
          ? _EmptyScrollable(
              padding: padding,
              child: _empty(controller),
            )
          : _buildList(controller, padding, selection),
    );
  }

  Widget _empty(FeedController controller) {
    return HoboEmpty(
      title: controller.error ?? widget.emptyTitle,
      message: controller.error == null
          ? widget.emptyMessage
          : '下拉或点刷新再试一次',
      action: widget.emptyAction,
    );
  }

  /// 折叠头是 pinned sliver，头部之外的内容全走 sliver，空态也要能下拉。
  Widget _buildWithHeader(
    FeedController controller,
    EdgeInsets padding,
    Object? selection,
  ) {
    final header = widget.headerSliver!;
    final sliver = controller.loading && controller.items.isEmpty
        ? const SliverFillRemaining(
            hasScrollBody: false,
            child: HoboLoading(label: '正在加载…'),
          )
        : controller.items.isEmpty
        ? SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(padding: padding, child: _empty(controller)),
          )
        : SliverPadding(
            padding: padding,
            sliver: SliverList.builder(
              itemCount: widget.leading.length + controller.items.length + 1,
              itemBuilder: (context, index) =>
                  _itemAt(controller, index, selection),
            ),
          );
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: CustomScrollView(
        controller: _scroll,
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        slivers: [header, sliver],
      ),
    );
  }

  /// 下标 → 列表项：先是 [StatusList.leading]，再是微博，最后是底部状态。
  Widget _itemAt(FeedController controller, int index, Object? selection) {
    final leadingCount = widget.leading.length;
    if (index < leadingCount) return widget.leading[index];
    final itemIndex = index - leadingCount;
    if (itemIndex >= controller.items.length) {
      return HoboListFooter(
        loading: controller.loadingMore,
        atEnd: controller.atEnd,
      );
    }
    final status = controller.items[itemIndex];
    final showLastRead =
        widget.lastReadBeforeId != null &&
        widget.lastReadBeforeId == status.id;
    final isLast = itemIndex == controller.items.length - 1;
    final moreHandler = widget.onMoreStatus ?? widget.onLongPressStatus;
    void updateVote(Status Function(Status current) transform) {
      if (!mounted) return;
      controller.updateById(status.id, transform);
    }

    scheduleVoteEnrichment(
      context: context,
      status: status,
      attempted: _voteEnrichAttempted,
      onUpdated: updateVote,
    );
    return KeyedSubtree(
      // 按 id 复用 State：刷新后按位置复用会把按压态、图片、动画串到别的微博上。
      key: ValueKey(status.id.isEmpty ? 'i$itemIndex' : status.id),
      child: Padding(
        padding: EdgeInsets.only(bottom: isLast ? 0 : 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showLastRead) const LastReadDivider(),
            StatusCard(
              status: status,
              selected: selection != null && selection == status.id,
              onOpen: widget.onOpenStatus == null
                  ? null
                  : () => widget.onOpenStatus!(status),
              onOpenQuoted: widget.onOpenStatus,
              onOpenVote: () =>
                  openStatusVote(context, status, onUpdated: updateVote),
              onUser: widget.onOpenUser,
              onImage: widget.onOpenImage,
              onLongPressImage: _longPressImage,
              onVideo: widget.onOpenVideo,
              onLink: widget.onLink,
              onLike: () => _toggleLike(status),
              onRepost: () => _repost(status),
              onComment: () => _openComments(status),
              onFavorite: () => _toggleFavorite(status),
              onMore: moreHandler == null ? null : () => moreHandler(status),
              onEditHistory: widget.onEditHistory == null
                  ? null
                  : () => widget.onEditHistory!(status),
              onQuotedEditHistory: widget.onEditHistory,
              onLongPress: widget.onLongPressStatus == null
                  ? null
                  : () => widget.onLongPressStatus!(status),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(
    FeedController controller,
    EdgeInsets padding,
    Object? selection,
  ) {
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: ListView.builder(
        controller: _scroll,
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        padding: padding,
        // 内容不满一屏时也要能下拉，否则空列表刷不了。
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        itemCount: widget.leading.length + controller.items.length + 1,
        itemBuilder: (context, index) => _itemAt(controller, index, selection),
      ),
    );
  }
}

/// 「上次刷到这里」分隔条：贴在恢复位置那条微博的上面。
class LastReadDivider extends StatelessWidget {
  const LastReadDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final line = scheme.outlineVariant.withValues(alpha: 0.55);
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 10),
      child: Row(
        children: [
          Expanded(child: Container(height: 1, color: line)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              '上次刷到这里',
              style: AppTextStyle.caption1.of(context).copyWith(
                fontSize: 12,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: Container(height: 1, color: line)),
        ],
      ),
    );
  }
}

/// 空态 / 错误态也要能下拉：套一层撑满一屏的滚动容器。
class _EmptyScrollable extends StatelessWidget {
  const _EmptyScrollable({required this.padding, required this.child});

  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        padding: padding,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (constraints.maxHeight - padding.vertical).clamp(
              0.0,
              double.infinity,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}
