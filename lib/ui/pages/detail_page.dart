import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../../data/store.dart';
import '../routes.dart';
import '../widgets/comment_tile.dart';
import '../widgets/common.dart';
import '../widgets/copy_dialog.dart';
import '../widgets/glyphs.dart';
import '../widgets/image_actions.dart';
import '../widgets/refresh.dart';
import '../widgets/status_card.dart';

/// 微博详情：正文 + 通栏紧凑评论流（热门 / 按时间两套排序）。
class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.statusId,
    this.mid = '',
    this.status,
  });

  final String statusId;
  final String mid;

  /// 列表里已经有的那一条：先铺出来再回源，平板分栏点开右栏不会是白的。
  final Status? status;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  final List<Comment> _comments = [];
  Status? _status;
  bool _loading = true;
  bool _expandingFullText = false;
  bool _loadingComments = true;
  bool _loadingMore = false;
  bool _end = false;
  String? _error;
  String _maxId = '';
  int _maxIdType = 0;
  int _page = 1;

  /// 连续几页没有一条新评论。热门 / 按时间翻页时页与页会重叠，
  /// 一页全重复不代表真到底了，给两页机会再收尾。
  int _dryMore = 0;
  CommentSort _sort = CommentSort.hot;

  /// 评论区请求序号：切排序 / 下拉刷新会开新请求，旧请求晚回来时整包丢掉，
  /// 不能拿「按热度」的结果盖到「按时间」的列表上。
  int _commentsRequest = 0;

  bool _looksTruncated(Status? s) {
    if (s == null) return false;
    final html = s.textHtml;
    return html.contains('>全文</a>') || html.endsWith('全文');
  }

  @override
  void initState() {
    super.initState();
    final prefill = widget.status;
    if (prefill != null) {
      _status = prefill;
      _loading = false;
      _expandingFullText = _looksTruncated(prefill);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAll());
  }

  Future<void> _loadAll() async {
    await Future.wait([_loadStatus(), _loadComments()]);
  }

  Future<void> _loadStatus() async {
    final repo = context.read<Repo>();
    // 若缓存里已有这条微博的完整详情，先用缓存立刻铺出全文，减少首屏跳动。
    if (_expandingFullText) {
      try {
        final cached = await repo.detail(widget.statusId, force: false);
        if (mounted && cached != null && !_looksTruncated(cached)) {
          setState(() {
            _status = cached;
            _loading = false;
            _expandingFullText = false;
          });
        }
      } on Object catch (_) {
        // 缓存未命中时继续走远端回源。
      }
    }
    try {
      final status = await repo.detail(widget.statusId, force: true);
      if (!mounted) return;
      if (status != null) context.read<Store>().addStatusHistory(status);
      setState(() {
        _status = status;
        _loading = false;
        _expandingFullText = false;
      });
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
          _expandingFullText = false;
        });
      }
    }
  }

  Future<void> _loadComments({bool more = false}) async {
    final repo = context.read<Repo>();
    final status = _status;
    if (more && (_end || _loadingMore)) return;
    final sort = _sort;
    final request = ++_commentsRequest;
    setState(() {
      if (more) {
        _loadingMore = true;
      } else {
        _loadingComments = true;
        _loadingMore = false;
      }
    });
    try {
      final page = await repo.comments(
        widget.statusId,
        mid: status?.mid ?? widget.mid,
        sort: sort,
        maxId: more && sort == CommentSort.hot ? _maxId : null,
        maxIdType: _maxIdType,
        page: more && sort == CommentSort.time ? _page + 1 : 1,
      );
      if (!mounted || request != _commentsRequest) return;
      var added = page.items.length;
      setState(() {
        if (more) {
          added = appendUnique(_comments, page.items, (comment) => comment.id);
          _dryMore = added == 0 ? _dryMore + 1 : 0;
          if (sort == CommentSort.time) {
            final ordered = sortCommentsByTime(_comments);
            _comments
              ..clear()
              ..addAll(ordered);
          }
        } else {
          _dryMore = 0;
          _previewFilled.clear();
          _comments
            ..clear()
            ..addAll(
              sort == CommentSort.time
                  ? sortCommentsByTime(page.items)
                  : page.items,
            );
        }
        if (sort == CommentSort.hot) {
          final nextMax = page.maxId;
          _end =
              _end ||
              page.items.isEmpty ||
              nextMax.isEmpty ||
              nextMax == _maxId ||
              _dryMore >= 2;
          _maxId = nextMax.isEmpty ? _maxId : nextMax;
          _maxIdType = page.maxIdType;
        } else {
          _page = more ? _page + 1 : 1;
          _end = page.nextPage == 0 || page.items.isEmpty || _dryMore >= 2;
        }
      });
      unawaited(_fillReplyPreviews(page.items));
    } on Object catch (e) {
      if (!mounted || request != _commentsRequest) return;
      if (!more) setState(() => _error = e.toString());
    } finally {
      if (mounted && request == _commentsRequest) {
        setState(() {
          _loadingComments = false;
          _loadingMore = false;
        });
      }
    }
  }

  static const maxPreviewFills = 4;
  final Set<String> _previewFilled = {};

  Future<void> _fillReplyPreviews(List<Comment> page) async {
    final repo = context.read<Repo>();
    final targets = <Comment>[];
    for (final comment in page) {
      if (targets.length >= maxPreviewFills) break;
      if (comment.replyCount <= 0 || comment.replies.isNotEmpty) continue;
      if (comment.id.isEmpty || _previewFilled.contains(comment.id)) continue;
      _previewFilled.add(comment.id);
      targets.add(comment);
    }
    if (targets.isEmpty) return;
    var dirty = false;
    for (final target in targets) {
      if (!mounted) return;
      try {
        final replies = await repo.commentReplies(target.id);
        if (!mounted) return;
        final preview = replies.items.take(3).toList();
        if (preview.isEmpty) continue;
        final index = _comments.indexWhere((c) => c.id == target.id);
        if (index < 0) continue;
        _comments[index] = _comments[index].copyWith(replies: preview);
        dirty = true;
      } on Object {
        // 单条预览失败不影响其它评论，点进楼中楼仍可看全。
      }
    }
    if (dirty && mounted) setState(() {});
  }

  void _switchSort(CommentSort sort) {
    if (sort == _sort) return;
    setState(() {
      _sort = sort;
      _comments.clear();
      _maxId = '';
      _maxIdType = 0;
      _page = 1;
      _dryMore = 0;
      _end = false;
    });
    _loadComments();
  }

  Future<void> _toggleLike() async {
    final status = _status;
    if (status == null) return;
    final repo = context.read<Repo>();
    if (repo.likeBlocked) {
      showHoboToast(context, '点赞太频繁，稍后再试', level: BannerLevel.warning);
      return;
    }
    final next = !status.liked;
    setState(() {
      _status = status.copyWith(
        liked: next,
        attitudes: status.attitudes + (next ? 1 : -1),
      );
    });
    try {
      await repo.like(status.id, liked: status.liked);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _status = status);
      showHoboToast(
        context,
        e.toString(),
        level: repo.likeBlocked ? BannerLevel.warning : BannerLevel.error,
      );
    }
  }

  Future<void> _toggleFavorite() async {
    final status = _status;
    if (status == null) return;
    final repo = context.read<Repo>();
    final result = await repo.toggleFavorite(status);
    if (!mounted) return;
    setState(() => _status = status.copyWith(favorited: result.favorited));
    final label = result.favorited ? '已收藏' : '已取消收藏';
    final error = result.syncError;
    showHoboToast(
      context,
      error == null ? label : '$label，微博收藏失败：$error',
      level: error == null ? BannerLevel.info : BannerLevel.warning,
    );
  }

  Future<void> _comment() async {
    final status = _status;
    if (status == null) return;
    final text = await showHoboInputDialog(
      context,
      title: '评论',
      hint: '说点什么…',
      multiline: true,
      confirmText: '发送',
    );
    if (text == null || text.isEmpty || !mounted) return;
    final repo = context.read<Repo>();
    await runGuarded(context, () async {
      await repo.comment(status.id, status.mid, text);
      if (!mounted) return;
      showHoboToast(context, '评论已发送');
      _loadComments();
    });
  }

  Future<void> _reply(Comment comment) async {
    final status = _status;
    if (status == null) return;
    final text = await showHoboInputDialog(
      context,
      title: '回复 @${comment.user?.name ?? ''}',
      hint: '回复…',
      multiline: true,
      confirmText: '发送',
    );
    if (text == null || text.isEmpty || !mounted) return;
    final repo = context.read<Repo>();
    await runGuarded(context, () async {
      await repo.replyComment(status.id, status.mid, comment.id, text);
      if (!mounted) return;
      showHoboToast(context, '回复已发送');
      _loadComments();
    });
  }

  Future<void> _repost() async {
    final status = _status;
    if (status == null) return;
    final text = await showHoboInputDialog(
      context,
      title: '转发',
      initial: '',
      hint: '说点什么（可留空）',
      multiline: true,
      confirmText: '转发',
    );
    if (text == null || !mounted) return;
    final repo = context.read<Repo>();
    await runGuarded(context, () async {
      await repo.repost(status.id, status.mid, text);
      if (!mounted) return;
      showHoboToast(context, '已转发');
      _loadStatus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return HoboPage(
      title: '微博',
      leading: const HoboBackButton(),
      actions: [
        if (status != null)
          IconButton(
            onPressed: () => showStatusActions(context, status),
            tooltip: '更多',
            icon: const GlyphIcon(HoboGlyphs.more, size: 22),
          ),
      ],
      body: _buildBody(status),
    );
  }

  Widget _buildBody(Status? status) {
    if (_loading && status == null) {
      return const HoboLoading(label: '正在加载…');
    }
    if (status == null) {
      return HoboEmpty(
        title: _error ?? '微博不见了',
        message: '可能已经被删除或仅自己可见',
        action: TextButton(
          onPressed: _loadStatus,
          child: const Text('重试'),
        ),
      );
    }
    final scheme = context.colorScheme;
    final sheetColor = context.surfaceLevel.next.colorOf(scheme);
    final topInset = pageTopInset(context);
    final bottomInset = 24 + MediaQuery.paddingOf(context).bottom;
    final (:commentStyle, :commentSpacing) = context.select<
      Settings,
      ({CommentStyle commentStyle, double commentSpacing})
    >((s) => (commentStyle: s.commentStyle, commentSpacing: s.commentSpacing));

    final headerWidgets = <Widget>[
      StatusCard(
        status: status,
        detail: true,
        expandingText: _expandingFullText,
        onOpen: null,
        onOpenQuoted: (quoted) => openStatus(context, quoted),
        onUser: (user) => openUser(context, user),
        onImage: (pics, index) => openImages(context, pics: pics, index: index),
        onLongPressImage: (pics, index) =>
            showImageActions(context, pics: pics, index: index),
        onVideo: (videos, index) => openVideos(context, videos, index: index),
        onLongPress: () => showHoboCopyDialog(context, statusCopyText(status)),
        onLink: (url) => handleLink(context, url),
        onLike: _toggleLike,
        onComment: _comment,
        onRepost: _repost,
        onFavorite: _toggleFavorite,
        onMore: () => showStatusActions(context, status),
        onEditHistory: () => openStatusEditHistory(context, status),
        onQuotedEditHistory: (quoted) => openStatusEditHistory(context, quoted),
      ),
      if (status.isEdited) ...[
        const SizedBox(height: 10),
        HoboCard(
          onPressed: () => openStatusEditHistory(context, status),
          child: Row(
            children: [
              GlyphIcon(
                HoboGlyphs.edit,
                size: 18,
                color: scheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: status.editCount > 0
                            ? '已编辑 ${status.editCount} 次'
                            : '已编辑',
                        style: AppTextStyle.footnote.of(context).copyWith(
                          fontSize: 13.5,
                          color: scheme.onSurface,
                        ),
                      ),
                      TextSpan(
                        text: ' · 查看编辑历史',
                        style: AppTextStyle.footnote.of(context).copyWith(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: scheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              GlyphIcon(
                Glyphs.chevronForward,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ],
      if (status.isVote && status.voteId != null) ...[
        const SizedBox(height: 10),
        HoboCard(
          onPressed: () => openVote(context, status.voteId!, status: status),
          child: Row(
            children: [
              GlyphIcon(
                HoboGlyphs.vote,
                size: 20,
                color: scheme.primary,
              ),
              const SizedBox(width: 10),
              const Expanded(child: Text('参与投票')),
              GlyphIcon(
                Glyphs.chevronForward,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 12),
    ];

    // 评论区顶栏：直接铺在连续通栏评论面的顶部，与下方评论融为同一张面。
    final commentHeaderBar = DecoratedBox(
      decoration: BoxDecoration(
        color: sheetColor,
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
            width: 0.6,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
        child: Row(
          children: [
            Text(
              '评论 ${status.comments}',
              style: AppTextStyle.headline.of(context).copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
            const Spacer(),
            GestureDetector(
              onTap: () => _switchSort(
                _sort == CommentSort.hot ? CommentSort.time : CommentSort.hot,
              ),
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _sort == CommentSort.hot ? '按热度' : '按时间',
                      style: AppTextStyle.footnote.of(context).copyWith(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 4),
                    GlyphIcon(
                      Glyphs.sort,
                      size: 15,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return HoboRefresh(
      onRefresh: _loadAll,
      topInset: topInset,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(12, topInset, 12, 0),
            sliver: SliverList(delegate: SliverChildListDelegate(headerWidgets)),
          ),
          SliverToBoxAdapter(child: commentHeaderBar),
          if (_loadingComments && _comments.isEmpty)
            SliverToBoxAdapter(
              child: ColoredBox(
                color: sheetColor,
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(child: ActivityIndicator(size: 22)),
                ),
              ),
            )
          else if (_comments.isEmpty)
            SliverToBoxAdapter(
              child: ColoredBox(
                color: sheetColor,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Center(
                    child: Text(
                      '还没有评论',
                      style: AppTextStyle.footnote.of(context).copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            )
          else
            SliverList.builder(
              itemCount: _comments.length,
              itemBuilder: (context, i) {
                final comment = _comments[i];
                return ColoredBox(
                  color: sheetColor,
                  child: CommentTile(
                    key: ValueKey(comment.id.isEmpty ? 'c$i' : comment.id),
                    comment: comment,
                    floor: i + 1,
                    authorId: status.user?.id ?? '',
                    style: commentStyle,
                    spacing: commentSpacing,
                    showDivider: i > 0,
                    onReply: () => _reply(comment),
                    onLike: () => _likeComment(comment),
                    onUser: (user) => openUser(context, user),
                    onLink: (url) => handleLink(context, url),
                    onOpenImage: (pics, index) =>
                        openImages(context, pics: pics, index: index),
                    onLongPressImage: (pics, index) =>
                        showImageActions(context, pics: pics, index: index),
                    onLongPress: () => showCommentActions(
                      context,
                      comment,
                      onReply: () => _reply(comment),
                    ),
                    onOpenReplies: () => openReplies(
                      context,
                      statusId: status.id,
                      mid: status.mid,
                      comment: comment,
                      authorId: status.user?.id ?? '',
                    ),
                  ),
                );
              },
            ),
          if (_comments.isNotEmpty)
            SliverToBoxAdapter(
              child: ColoredBox(
                color: sheetColor,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: _end
                        ? Text(
                            '没有更多评论了',
                            style: AppTextStyle.caption1.of(context).copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          )
                        : TextButton(
                            onPressed: _loadingMore
                                ? null
                                : () => _loadComments(more: true),
                            child: _loadingMore
                                ? const ActivityIndicator(size: 16)
                                : const Text('加载更多评论'),
                          ),
                  ),
                ),
              ),
            ),
          SliverFillRemaining(
            hasScrollBody: false,
            child: ColoredBox(
              color: sheetColor,
              child: SizedBox(height: bottomInset),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _likeComment(Comment comment) async {
    final repo = context.read<Repo>();
    final index = _comments.indexWhere((c) => c.id == comment.id);
    if (index < 0) return;
    final next = !comment.liked;
    setState(() {
      _comments[index] = comment.copyWith(
        liked: next,
        likes: comment.likes + (next ? 1 : -1),
      );
    });
    try {
      await repo.likeComment(comment.id, liked: comment.liked);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _comments[index] = comment);
      showHoboToast(context, e.toString(), level: BannerLevel.error);
    }
  }
}
