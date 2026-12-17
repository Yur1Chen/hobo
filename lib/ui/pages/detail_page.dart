import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/html_text.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/store.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/capsule.dart';
import '../widgets/comment_tile.dart';
import '../widgets/common.dart';
import '../widgets/copy_dialog.dart';
import '../widgets/glyphs.dart';
import '../widgets/image_actions.dart';
import '../widgets/refresh.dart';
import '../widgets/status_card.dart';
import '../widgets/user_list.dart';

enum _DetailTab { repost, comment, like }

/// 微博详情：正文 + 转发 / 评论 / 赞三栏列表（评论支持热门 / 按时间排序）。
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
  bool _fullTextFailed = false;
  bool _started = false;
  bool _loadingComments = true;
  bool _loadingMore = false;
  bool _end = false;
  String? _error;
  String? _commentsError;
  int _statusRequest = 0;

  /// 投票结果版本：投票页回传后递增，晚到的网页版详情响应不得覆盖新结果。
  int _voteRevision = 0;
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

  _DetailTab _tab = _DetailTab.comment;

  final List<Status> _reposts = [];
  bool _repostsStarted = false;
  bool _loadingReposts = false;
  bool _loadingMoreReposts = false;
  bool _repostEnd = false;
  String? _repostError;
  int _repostPage = 1;
  int _repostRequest = 0;
  int _dryReposts = 0;

  final List<User> _likeUsers = [];
  bool _likesStarted = false;
  bool _loadingLikes = false;
  bool _loadingMoreLikes = false;
  bool _likeEnd = false;
  String? _likeError;
  int _likePage = 1;
  int _likeRequest = 0;
  int _dryLikes = 0;

  bool _looksTruncated(Status? s) =>
      s != null && isTruncatedWeiboHtml(s.textHtml);

  @override
  void initState() {
    super.initState();
    final prefill = widget.status;
    if (prefill != null) {
      _status = prefill;
      _loading = false;
      _expandingFullText = _looksTruncated(prefill);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_loadStatus());
    scheduleMicrotask(() {
      if (mounted) unawaited(_loadComments());
    });
  }

  Future<void> _loadAll() async {
    final active = switch (_tab) {
      _DetailTab.repost => _loadReposts(),
      _DetailTab.comment => _loadComments(),
      _DetailTab.like => _loadLikes(),
    };
    await Future.wait([_loadStatus(forceVote: true), active]);
  }

  void _switchTab(_DetailTab tab) {
    if (tab == _tab) return;
    setState(() => _tab = tab);
    if (tab == _DetailTab.repost &&
        !_repostsStarted &&
        !_loadingReposts) {
      unawaited(_loadReposts());
    } else if (tab == _DetailTab.like &&
        !_likesStarted &&
        !_loadingLikes) {
      unawaited(_loadLikes());
    }
  }

  Future<void> _loadReposts({bool more = false}) async {
    if (more &&
        (_loadingMoreReposts || _loadingReposts || _repostEnd)) {
      return;
    }
    final repo = context.read<Repo>();
    final request = ++_repostRequest;
    final targetPage = more ? _repostPage + 1 : 1;
    final loadedBefore = more ? _reposts.length : 0;
    setState(() {
      _repostsStarted = true;
      if (more) {
        _loadingMoreReposts = true;
      } else {
        _loadingReposts = true;
        _loadingMoreReposts = false;
        _repostError = null;
      }
    });
    try {
      final page = await repo.repostTimeline(
        widget.statusId,
        page: targetPage,
        loadedBefore: loadedBefore,
        force: true,
      );
      if (!mounted || request != _repostRequest) return;
      setState(() {
        if (more) {
          final added = appendUnique(_reposts, page.items, (s) => s.id);
          _dryReposts = added == 0 ? _dryReposts + 1 : 0;
          _repostEnd =
              page.hasMore == false ||
              page.items.isEmpty ||
              _dryReposts >= 2;
        } else {
          _dryReposts = 0;
          _reposts
            ..clear()
            ..addAll(page.items);
          _repostEnd = page.hasMore == false || page.items.isEmpty;
        }
        _repostPage = targetPage;
        _loadingMoreReposts = false;
        _loadingReposts = false;
      });
    } on Object catch (e) {
      if (!mounted || request != _repostRequest) return;
      setState(() {
        if (more) {
          _loadingMoreReposts = false;
        } else {
          _repostError = e.toString();
          _loadingReposts = false;
        }
      });
      if (more || _reposts.isNotEmpty) {
        showHoboToast(
          context,
          more ? '加载更多转发失败：$e' : '刷新转发失败：$e',
          level: BannerLevel.error,
        );
      }
    }
  }

  Future<void> _loadLikes({bool more = false}) async {
    if (more && (_loadingMoreLikes || _loadingLikes || _likeEnd)) return;
    final repo = context.read<Repo>();
    final request = ++_likeRequest;
    final targetPage = more ? _likePage + 1 : 1;
    setState(() {
      _likesStarted = true;
      if (more) {
        _loadingMoreLikes = true;
      } else {
        _loadingLikes = true;
        _loadingMoreLikes = false;
        _likeError = null;
      }
    });
    try {
      final users = await repo.statusLikes(
        widget.statusId,
        page: targetPage,
        force: true,
      );
      if (!mounted || request != _likeRequest) return;
      setState(() {
        if (more) {
          final added = appendUnique(_likeUsers, users, (u) => u.id);
          _dryLikes = added == 0 ? _dryLikes + 1 : 0;
          _likeEnd = users.isEmpty || _dryLikes >= 2;
        } else {
          _dryLikes = 0;
          _likeUsers
            ..clear()
            ..addAll(users);
          _likeEnd = users.isEmpty;
        }
        _likePage = targetPage;
        _loadingMoreLikes = false;
        _loadingLikes = false;
      });
    } on Object catch (e) {
      if (!mounted || request != _likeRequest) return;
      setState(() {
        if (more) {
          _loadingMoreLikes = false;
        } else {
          _likeError = e.toString();
          _loadingLikes = false;
        }
      });
      if (more || _likeUsers.isNotEmpty) {
        showHoboToast(
          context,
          more ? '加载更多点赞失败：$e' : '刷新点赞失败：$e',
          level: BannerLevel.error,
        );
      }
    }
  }

  void _markRepostsStale() {
    _repostsStarted = false;
    _repostRequest++;
    _loadingReposts = false;
    _loadingMoreReposts = false;
    _repostEnd = false;
    _repostError = null;
    _dryReposts = 0;
  }

  void _markLikesStale() {
    _likesStarted = false;
    _likeRequest++;
    _loadingLikes = false;
    _loadingMoreLikes = false;
    _likeEnd = false;
    _likeError = null;
    _dryLikes = 0;
  }

  Future<void> _loadStatus({bool forceVote = false}) async {
    final repo = context.read<Repo>();
    final request = ++_statusRequest;
    final needsFullText = _expandingFullText;
    String? resolvedFullText;
    Future<String?>? fullTextFuture;

    bool isCurrent() => mounted && request == _statusRequest;

    void applyFullText(String full) {
      if (!isCurrent()) return;
      resolvedFullText = full;
      final current = _status ?? widget.status;
      setState(() {
        if (current != null) {
          _status = current.copyWith(textHtml: full);
        }
        _loading = false;
        _expandingFullText = false;
        _fullTextFailed = false;
      });
    }

    if (needsFullText) {
      // 若缓存里已有这条微博的完整详情，先用缓存立刻铺出全文，减少首屏跳动。
      unawaited(() async {
        try {
          final cached = await repo.cachedDetail(widget.statusId);
          if (!isCurrent()) return;
          if (cached != null && !_looksTruncated(cached)) {
            resolvedFullText = cached.textHtml;
            setState(() {
              _status = cached;
              _loading = false;
              _expandingFullText = false;
              _fullTextFailed = false;
            });
          }
        } on Object {
          // 缓存不可用时继续走远端回源。
        }
      }());

      // 并行回源全文，先于详情返回时立即替换正文并释放 ArrivalHold，
      // 避免详情页转场结束后才把图片往下挤。
      fullTextFuture = repo
          .statusFullText(widget.statusId, force: true)
          .then<String?>((full) => full)
          .catchError((Object _) => null);
      unawaited(
        fullTextFuture.then((full) {
          if (full == null || full.isEmpty) return;
          if (!isCurrent()) return;
          if (resolvedFullText == full && !_expandingFullText) return;
          applyFullText(full);
        }),
      );
    }

    try {
      var status = await repo.detail(widget.statusId, force: true);
      if (!mounted || request != _statusRequest) return;
      if (status != null && _looksTruncated(status)) {
        var full = resolvedFullText;
        if (full == null || full.isEmpty) {
          try {
            full = fullTextFuture != null
                ? await fullTextFuture
                : await repo.statusFullText(status.id, force: true);
          } on Object {
            // 长文回源失败时保留详情接口正文，下面统一结束展开态。
            full = null;
          }
          if (!mounted || request != _statusRequest) return;
        }
        if (full != null && full.isNotEmpty) {
          resolvedFullText = full;
          status = status.copyWith(textHtml: full);
        }
      }
      if (status != null && status.isVote && status.voteInfo == null) {
        // 预填只作兜底：优先当前页面上较新的状态（可能含刚投票回传的结果），
        // 再退回进入页面时带的旧状态，避免刷新把已投结果盖回去。
        final previous = _status ?? widget.status;
        if (previous != null &&
            (previous.voteInfo != null || previous.voteId != null)) {
          status = status.copyWith(
            voteId: previous.voteId ?? status.voteId,
            voteInfo: previous.voteInfo ?? status.voteInfo,
          );
        }
      }
      if (!mounted || request != _statusRequest) return;
      final resolvedStatus = status;
      if (resolvedStatus != null) {
        context.read<Store>().addStatusHistory(resolvedStatus);
      }
      setState(() {
        _status = resolvedStatus;
        _loading = false;
        _expandingFullText = false;
        _fullTextFailed = _looksTruncated(resolvedStatus);
      });
      if (resolvedStatus != null && resolvedStatus.isVote) {
        // 预填不代表数据新鲜：投票微博每次都异步回源网页版详情，失败才保留现有数据。
        unawaited(
          _enrichVoteInfo(
            resolvedStatus.id,
            request,
            force: forceVote,
          ),
        );
      }
    } on Object catch (e) {
      if (!mounted || request != _statusRequest) return;
      setState(() {
        _error = e.toString();
        _loading = false;
        _expandingFullText = false;
        _fullTextFailed = _looksTruncated(_status);
      });
    }
  }

  /// 移动端详情先铺出来，再异步补网页版 `vote_object`，不阻塞首屏与刷新。
  Future<void> _enrichVoteInfo(
    String statusId,
    int request, {
    bool force = false,
  }) async {
    final repo = context.read<Repo>();
    final revision = _voteRevision;
    try {
      final desktop = await repo.desktopDetail(statusId, force: force);
      if (!mounted || request != _statusRequest) return;
      if (revision != _voteRevision) return;
      if (desktop == null) return;
      final latest = _status;
      if (latest == null || latest.id != statusId) return;
      final nextVoteId = desktop.voteId ?? latest.voteId;
      final nextVoteInfo = desktop.voteInfo ?? latest.voteInfo;
      if (nextVoteId == latest.voteId && nextVoteInfo == latest.voteInfo) {
        return;
      }
      setState(() {
        _status = latest.copyWith(
          voteId: nextVoteId,
          voteInfo: nextVoteInfo,
        );
      });
    } on Object {
      // 网页版详情失败时保留移动端 isVote 或预填的投票数据，入口仍可走短链解析。
    }
  }

  /// 投票页回传最新结果：合并 H5 数据与网页版结构化的截止时间/作者信息。
  void _applyVoteUpdate(VoteInfo updatedVote) {
    final current = _status;
    if (current == null) return;
    _voteRevision++;
    final merged = mergeVoteInfo(current.voteInfo, updatedVote);
    setState(() {
      _status = current.copyWith(
        voteId: merged.id.isNotEmpty ? merged.id : current.voteId,
        voteInfo: merged,
      );
    });
  }

  void _openVoteForStatus(Status? status) {
    if (status == null) return;
    final voteId = status.voteId?.isNotEmpty == true
        ? status.voteId!
        : status.voteInfo?.id ?? '';
    openVote(
      context,
      voteId,
      status: status,
      onVoteChanged: _applyVoteUpdate,
    );
  }

  void _handleLink(String url) {
    handleLink(
      context,
      url,
      status: _status,
      onVoteChanged: _applyVoteUpdate,
    );
  }

  void _updateRepostVote(String id, Status Function(Status current) transform) {
    if (!mounted) return;
    final index = _reposts.indexWhere((repost) => repost.id == id);
    if (index < 0) return;
    final next = transform(_reposts[index]);
    if (identical(next, _reposts[index])) return;
    setState(() {
      _reposts[index] = next;
    });
  }

  void _retryFullText() {
    if (_status == null) return;
    setState(() {
      _expandingFullText = true;
      _fullTextFailed = false;
    });
    unawaited(_loadStatus());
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
        _commentsError = null;
      }
    });
    try {
      final prevMaxId = _maxId;
      final page = await repo.comments(
        widget.statusId,
        mid: status?.mid ?? widget.mid,
        uid: status?.user?.id ?? '',
        sort: sort,
        maxId: more && prevMaxId.isNotEmpty ? prevMaxId : null,
        maxIdType: _maxIdType,
        page: more && sort == CommentSort.time && prevMaxId.isEmpty
            ? _page + 1
            : 1,
        // 详情页列表始终回源，避免旧缓存 / 失败包 / 过期游标把刷新或续页卡死。
        force: true,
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
        final usesCursor =
            sort == CommentSort.hot ||
            page.maxId.isNotEmpty ||
            (page.nextPage == 0 && (!more || prevMaxId.isNotEmpty));
        if (usesCursor) {
          final nextMax = page.maxId;
          // 游标不往前走就是到底了；一页全是拿过的（翻页重叠）再给一页机会。
          // 游标是 (max_id, max_id_type) 一对，类型变了不算原地打转。
          final sameCursor =
              more && nextMax == prevMaxId && page.maxIdType == _maxIdType;
          _end =
              _end ||
              page.items.isEmpty ||
              nextMax.isEmpty ||
              sameCursor ||
              _dryMore >= 2;
          _maxId = nextMax.isEmpty ? (more ? prevMaxId : '') : nextMax;
          _maxIdType = page.maxIdType;
        } else {
          _maxId = '';
          _page = more ? _page + 1 : 1;
          _end = page.nextPage == 0 || page.items.isEmpty || _dryMore >= 2;
        }
      });
      // 这一页里「有回复数、但列表没带楼中楼预览」的评论，补一次预览：
      // 热门榜与按时间流都会有部分评论未内联前几条，补上后楼中楼预览在评论流里能直接看到。
      unawaited(_fillReplyPreviews(page.items, request));
    } on Object catch (e) {
      if (!mounted || request != _commentsRequest) return;
      if (more) {
        showHoboToast(
          context,
          '加载更多评论失败：$e',
          level: BannerLevel.error,
        );
      } else {
        setState(() => _commentsError = e.toString());
        if (_comments.isNotEmpty) {
          showHoboToast(
            context,
            '刷新评论失败：$e',
            level: BannerLevel.error,
          );
        }
      }
    } finally {
      if (mounted && request == _commentsRequest) {
        setState(() {
          _loadingComments = false;
          _loadingMore = false;
        });
      }
    }
  }

  /// 这一页里还没带楼中楼预览的评论（`回复数 > 0` 且 `replies` 为空），
  /// 逐条补一次首屏回复；一次最多补 [maxPreviewFills] 条，别把评论列表打成爬虫。
  static const maxPreviewFills = 6;
  final Set<String> _previewFilled = {};

  Future<void> _fillReplyPreviews(List<Comment> page, int request) async {
    final repo = context.read<Repo>();
    final authorUid = _status?.user?.id ?? '';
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
      if (!mounted || request != _commentsRequest) return;
      try {
        final replies = await repo.commentReplies(
          target.id,
          uid: authorUid,
          force: true,
        );
        if (!mounted || request != _commentsRequest) return;
        final preview = replies.items.take(3).toList();
        if (preview.isEmpty) continue;
        final index = _comments.indexWhere((c) => c.id == target.id);
        if (index < 0) continue;
        final current = _comments[index];
        final nextTotal = replies.nextPage > current.replyCount
            ? replies.nextPage
            : current.replyCount;
        _comments[index] = current.copyWith(
          replies: preview,
          replyCount: nextTotal,
        );
        dirty = true;
      } on Object {
        // 单条预览失败不影响其它评论，点进楼中楼仍可看全。
      }
    }
    if (dirty && mounted && request == _commentsRequest) setState(() {});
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
      _commentsError = null;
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
      if (!mounted) return;
      if (_likesStarted || _likeUsers.isNotEmpty) {
        setState(_markLikesStale);
        if (_tab == _DetailTab.like) unawaited(_loadLikes());
      }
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
    setState(() {
      final latest = _status;
      if (latest != null && latest.id == status.id) {
        _status = latest.copyWith(favorited: result.favorited);
      }
    });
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
      final latest = _status;
      if (latest != null) {
        setState(
          () => _status = latest.copyWith(comments: latest.comments + 1),
        );
      }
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
      if (_repostsStarted || _reposts.isNotEmpty) {
        setState(_markRepostsStale);
        if (_tab == _DetailTab.repost) unawaited(_loadReposts());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return ArrivalHold(
      ready: !_expandingFullText,
      limit: const Duration(milliseconds: 400),
      child: HoboPage(
        title: '微博',
        leading: const HoboBackButton(),
        actions: [
          if (status != null)
            IconButton(
              onPressed: () => showStatusActions(
                context,
                status,
                detail: true,
                onFavoriteChanged: (fav) {
                  if (!mounted) return;
                  setState(() {
                    final latest = _status;
                    if (latest != null && latest.id == status.id) {
                      _status = latest.copyWith(favorited: fav);
                    }
                  });
                },
                onDeleted: () {
                  if (mounted) Navigator.of(context).maybePop();
                },
              ),
              tooltip: '更多',
              icon: const GlyphIcon(HoboGlyphs.more, size: 22),
            ),
        ],
        body: _buildBody(status),
      ),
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
    const bottomInset = 24.0;

    final headerWidgets = <Widget>[
      StatusCard(
        status: status,
        detail: true,
        showActions: false,
        expandingText: _expandingFullText,
        onOpen: null,
        onOpenQuoted: (quoted) => openStatus(context, quoted),
        onUser: (user) => openUser(context, user),
        onImage: (pics, index) => openImages(context, pics: pics, index: index),
        onLongPressImage: (pics, index) =>
            showImageActions(context, pics: pics, index: index),
        onVideo: (videos, index) => openVideos(context, videos, index: index),
        onLongPress: () => showHoboCopyDialog(context, statusCopyText(status)),
        onLink: _handleLink,
        onQuotedLink: (url) => handleLink(context, url),
        onOpenVote: () => _openVoteForStatus(status),
        onEditHistory: () => openStatusEditHistory(context, status),
        onQuotedEditHistory: (quoted) => openStatusEditHistory(context, quoted),
        onQuotedFullTextLoaded: (full) {
          if (!mounted || full.isEmpty) return;
          final latest = _status;
          final quoted = latest?.retweeted;
          if (latest == null || quoted == null || quoted.textHtml == full) {
            return;
          }
          setState(() {
            _status = latest.copyWith(
              retweeted: quoted.copyWith(textHtml: full),
            );
          });
        },
      ),
      if (_fullTextFailed && _looksTruncated(status))
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _retryFullText,
              child: const Text('重新加载全文'),
            ),
          ),
        ),
      const SizedBox(height: 12),
    ];

    // 内容顶栏：沿用原评论区顶栏的面与描边，把标题换成站内胶囊三段切换。
    final tabHeaderBar = DecoratedBox(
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
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Row(
          children: [
            Expanded(
              child: HoboCapsule<_DetailTab>(
                key: const ValueKey('detail-engagement-tabs'),
                value: _tab,
                onChanged: _switchTab,
                segments: [
                  (_DetailTab.repost, '转发 ${formatCount(status.reposts)}'),
                  (_DetailTab.comment, '评论 ${formatCount(status.comments)}'),
                  (_DetailTab.like, '赞 ${formatCount(status.attitudes)}'),
                ],
              ),
            ),
            // 右侧排序区始终占位：转发 / 赞栏虽然不显示排序按钮，胶囊宽度仍与
            // 评论栏一致，并整体往左略收一点，右边留空。
            const SizedBox(width: 24),
            Visibility(
              visible: _tab == _DetailTab.comment,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: GestureDetector(
                onTap: () => _switchSort(
                  _sort == CommentSort.hot
                      ? CommentSort.time
                      : CommentSort.hot,
                ),
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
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
            ),
          ],
        ),
      ),
    );

    return Column(
      children: [
        Expanded(
          child: HoboRefresh(
            onRefresh: _loadAll,
            topInset: topInset,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: ClampingScrollPhysics(),
              ),
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(12, topInset, 12, 0),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate(headerWidgets),
                  ),
                ),
                SliverToBoxAdapter(child: tabHeaderBar),
                ..._tabSlivers(context, status, sheetColor),
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: ColoredBox(
                    color: sheetColor,
                    child: SizedBox(height: bottomInset),
                  ),
                ),
              ],
            ),
          ),
        ),
        _buildActionFooter(status, sheetColor),
      ],
    );
  }

  Widget _buildActionFooter(Status status, Color sheetColor) {
    final scheme = context.colorScheme;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final iconColor = scheme.onSurface.withValues(alpha: 0.82);
    return ColoredBox(
      color: sheetColor,
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, 8, 6, 8 + bottom),
        child: Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 40,
                child: PressSurface(
                  fill: scheme.surfaceContainerHigh,
                  shape: AppShape.full,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  onPressed: _comment,
                  child: Row(
                    children: [
                      GlyphIcon(
                        HoboGlyphs.edit,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '写评论…',
                        style: AppTextStyle.body.of(context).copyWith(
                          fontSize: 14.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              onPressed: _repost,
              tooltip: '转发',
              icon: GlyphIcon(
                HoboGlyphs.repost,
                size: 22,
                color: iconColor,
              ),
            ),
            IconButton(
              onPressed: _toggleLike,
              tooltip: status.liked ? '取消赞' : '赞',
              icon: _footerGlyph(
                HoboGlyphs.like,
                filled: status.liked,
                color: status.liked ? context.like : iconColor,
              ),
            ),
            Builder(
              builder: (context) {
                final favorited = status.id.isEmpty
                    ? status.favorited
                    : context.select<Repo, bool>(
                        (r) => r.isFavorited(status.id),
                      );
                return IconButton(
                  onPressed: _toggleFavorite,
                  tooltip: favorited ? '取消收藏' : '收藏',
                  icon: _footerGlyph(
                    HoboGlyphs.bookmark,
                    filled: favorited,
                    color: favorited ? scheme.primary : iconColor,
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _footerGlyph(
    Glyph glyph, {
    required bool filled,
    required Color color,
  }) {
    return IconTheme.merge(
      data: IconThemeData(color: color, size: 22),
      child: context.disableAnimations
          ? GlyphIcon(glyph, fill: filled ? 1 : 0)
          : AnimatedGlyph(glyph: glyph, filled: filled),
    );
  }

  List<Widget> _tabSlivers(
    BuildContext context,
    Status status,
    Color sheetColor,
  ) {
    return switch (_tab) {
      _DetailTab.repost => _repostSlivers(context, sheetColor),
      _DetailTab.comment => _commentSlivers(context, status, sheetColor),
      _DetailTab.like => _likeSlivers(context, sheetColor),
    };
  }

  List<Widget> _commentSlivers(
    BuildContext context,
    Status status,
    Color sheetColor,
  ) {
    final scheme = context.colorScheme;
    return [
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
      else if (_comments.isEmpty && _commentsError != null)
        _tabEmptySliver(
          context,
          sheetColor,
          text: _commentsError!,
          onRetry: _loadComments,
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
    ];
  }

  List<Widget> _repostSlivers(BuildContext context, Color sheetColor) {
    return [
      if (_loadingReposts && _reposts.isEmpty)
        _tabLoadingSliver(sheetColor)
      else if (_reposts.isEmpty)
        _tabEmptySliver(
          context,
          sheetColor,
          text: _repostError == null ? '还没有转发' : _repostError!,
          onRetry: _repostError == null ? null : () => _loadReposts(),
        )
      else
        SliverList.builder(
          itemCount: _reposts.length,
          itemBuilder: (context, i) {
            final repost = _reposts[i];
            return ColoredBox(
              color: sheetColor,
              child: Padding(
                padding: EdgeInsets.fromLTRB(12, i == 0 ? 12 : 0, 12, 10),
                child: StatusCard(
                  key: ValueKey(repost.id.isEmpty ? 'r$i' : repost.id),
                  status: repost,
                  showActions: false,
                  onOpen: () =>
                      openStatusById(context, repost.id, repost.mid),
                  onOpenQuoted: (quoted) => openStatus(context, quoted),
                  onOpenVote: () => openStatusVote(
                    context,
                    repost,
                    onUpdated: (transform) =>
                        _updateRepostVote(repost.id, transform),
                  ),
                  onUser: (user) => openUser(context, user),
                  onImage: (pics, index) => openImages(
                    context,
                    pics: pics,
                    index: index,
                    status: repost,
                  ),
                  onLongPressImage: (pics, index) =>
                      showImageActions(context, pics: pics, index: index),
                  onVideo: (videos, index) =>
                      openVideos(context, videos, index: index),
                  onLink: (url) => handleLink(context, url),
                  onLongPress: () =>
                      showHoboCopyDialog(context, statusCopyText(repost)),
                  onEditHistory: () => openStatusEditHistory(context, repost),
                  onQuotedEditHistory: (quoted) =>
                      openStatusEditHistory(context, quoted),
                ),
              ),
            );
          },
        ),
      if (_reposts.isNotEmpty)
        _tabFooterSliver(
          context,
          sheetColor,
          loading: _loadingReposts || _loadingMoreReposts,
          atEnd: _repostEnd,
          endLabel: '没有更多转发了',
          moreLabel: '加载更多转发',
          onMore: () => _loadReposts(more: true),
        ),
    ];
  }

  List<Widget> _likeSlivers(BuildContext context, Color sheetColor) {
    return [
      if (_loadingLikes && _likeUsers.isEmpty)
        _tabLoadingSliver(sheetColor)
      else if (_likeUsers.isEmpty)
        _tabEmptySliver(
          context,
          sheetColor,
          text: _likeError == null ? '还没有人赞' : _likeError!,
          onRetry: _likeError == null ? null : () => _loadLikes(),
        )
      else
        SliverList.builder(
          itemCount: _likeUsers.length,
          itemBuilder: (context, i) {
            final user = _likeUsers[i];
            return ColoredBox(
              color: sheetColor,
              child: Padding(
                padding: EdgeInsets.fromLTRB(12, i == 0 ? 12 : 0, 12, 8),
                child: UserTile(
                  key: ValueKey(user.id.isEmpty ? 'l$i' : user.id),
                  user: user,
                  onTap: () => openUser(context, user),
                ),
              ),
            );
          },
        ),
      if (_likeUsers.isNotEmpty)
        _tabFooterSliver(
          context,
          sheetColor,
          loading: _loadingLikes || _loadingMoreLikes,
          atEnd: _likeEnd,
          endLabel: '没有更多点赞用户了',
          moreLabel: '加载更多点赞用户',
          onMore: () => _loadLikes(more: true),
        ),
    ];
  }

  Widget _tabLoadingSliver(Color sheetColor) {
    return SliverToBoxAdapter(
      child: ColoredBox(
        color: sheetColor,
        child: const Padding(
          padding: EdgeInsets.symmetric(vertical: 28),
          child: Center(child: ActivityIndicator(size: 22)),
        ),
      ),
    );
  }

  Widget _tabEmptySliver(
    BuildContext context,
    Color sheetColor, {
    required String text,
    VoidCallback? onRetry,
  }) {
    final scheme = context.colorScheme;
    return SliverToBoxAdapter(
      child: ColoredBox(
        color: sheetColor,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 28),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  text,
                  textAlign: TextAlign.center,
                  style: AppTextStyle.footnote.of(context).copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (onRetry != null) ...[
                  const SizedBox(height: 6),
                  TextButton(onPressed: onRetry, child: const Text('重试')),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabFooterSliver(
    BuildContext context,
    Color sheetColor, {
    required bool loading,
    required bool atEnd,
    required String endLabel,
    required String moreLabel,
    required VoidCallback onMore,
  }) {
    final scheme = context.colorScheme;
    return SliverToBoxAdapter(
      child: ColoredBox(
        color: sheetColor,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Center(
            child: atEnd
                ? Text(
                    endLabel,
                    style: AppTextStyle.caption1.of(context).copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  )
                : TextButton(
                    onPressed: loading ? null : onMore,
                    child: loading
                        ? const ActivityIndicator(size: 16)
                        : Text(moreLabel),
                  ),
          ),
        ),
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
