import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/font_scale.dart';
import '../../data/html_text.dart';
import '../../data/image_disk_cache.dart';
import '../../data/links.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/repost_chain.dart';
import '../font_tuning.dart';
import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';
import 'remote_image.dart';
import 'vote_card.dart';
import 'weibo_text.dart';

/// 信息流列表态默认露出的有效中间转发层数（其余折叠，点击原地展开）。
const _defaultVisibleRepostHops = 1;

/// 缩略图与看图页共用的 Hero tag：点开缩略图时做放大动画。
String hoboPicHeroTag(String url) => 'hobo-pic:$url';

/// 一张图在卡片与看图页里用同一个 tag（优先使用带作用域的唯一 tag，防止同屏重图冲突）。
String picHeroTag(Pic pic) => pic.heroTag.isNotEmpty
    ? pic.heroTag
    : hoboPicHeroTag(pic.thumb.isNotEmpty ? pic.thumb : pic.large);

/// 长图（或放大态图片）在看图页中的 Hero 矩形可能远高于屏幕；
/// 展开/收起时把超屏矩形裁剪到可视视口内，避免穿梭层往屏外猛拉几千像素。
Rect clampLongHeroRect(Rect rect, Size viewport) {
  if (viewport.isEmpty || rect.height <= viewport.height + 1.0) return rect;
  final clipped = rect.intersect(Offset.zero & viewport);
  return clipped.isEmpty ? rect : clipped;
}

/// 优先取当前 Navigator 的可视尺寸（与 Flutter Hero 坐标系一致，平板分栏下也能
/// 准确对齐右栏视口），拿不到时再退回整个窗口尺寸。
Size _heroViewportOf(BuildContext context) {
  final box = Navigator.maybeOf(context)?.context.findRenderObject();
  if (box is RenderBox && box.hasSize && !box.size.isEmpty) return box.size;
  return MediaQuery.sizeOf(context);
}

/// 卡片缩略图 Hero 的穿梭层：让穿梭层和两端缩略图用同一档圆角。
///
/// 收起（pop）时目的地 Hero 的穿梭层优先于来源 Hero；若来源页（看图页）自带
/// 穿梭层，就交给它负责，避免这里的简化圆角层盖掉看图页的超椭圆与滚动对齐动画。
Widget _picFlightShuttle(
  BuildContext flightContext,
  Animation<double> animation,
  HeroFlightDirection flightDirection,
  BuildContext fromHeroContext,
  BuildContext toHeroContext,
) {
  final hero =
      (flightDirection == HeroFlightDirection.push
              ? toHeroContext.widget
              : fromHeroContext.widget)
          as Hero;
  if (flightDirection == HeroFlightDirection.pop &&
      hero.flightShuttleBuilder != null &&
      hero.flightShuttleBuilder != _picFlightShuttle) {
    return hero.flightShuttleBuilder!(
      flightContext,
      animation,
      flightDirection,
      fromHeroContext,
      toHeroContext,
    );
  }
  return ClipRRect(
    borderRadius: BorderRadius.circular(AppCorner.md),
    child: hero.child,
  );
}

/// 「查看图片」链接指向的那张图。微博把它包在 `sinaurl?u=` 里，解开后是
/// `sinaimg.cn/large/xxx.jpg` 这样的直链；解不出图片地址就返回 null。
Pic? _linkedPic(String url) {
  final resolved = unwrapSinaUrl(url) ?? url;
  if (!isImageLink(resolved)) return null;
  return Pic(thumb: resolved, large: resolved);
}

/// 点「查看图片」时该看哪几张：链接自己指向的那张优先，其次本条配图，
/// 最后退回转发原博的配图。
List<Pic> _viewImageTargets(Status status, String url) {
  final linked = _linkedPic(url);
  if (linked != null) return [linked];
  if (status.pics.isNotEmpty) return status.pics;
  return status.retweeted?.pics ?? const [];
}

/// 改版微博卡片：支持无框阅读流（列表默认）与圆角卡片（详情页默认）。
///
/// 包含：减法头部 + 呼吸感正文 + 平级竖线折叠转发链 + 媒体区 + 原博/失效条 + 降噪操作栏。
class StatusCard extends StatelessWidget {
  const StatusCard({
    super.key,
    required this.status,
    this.onOpen,
    this.onUser,
    this.onImage,
    this.onLongPressImage,
    this.onVideo,
    this.onLongPress,
    this.onLink,
    this.onQuotedLink,
    this.onLike,
    this.onComment,
    this.onRepost,
    this.onFavorite,
    this.onMore,
    this.onOpenQuoted,
    this.onOpenVote,
    this.onEditHistory,
    this.onQuotedEditHistory,
    this.onQuotedFullTextLoaded,
    this.showActions = true,
    this.detail = false,
    this.expandingText = false,
    this.selected = false,
    this.frameless,
    this.snapshot = false,
  });

  final Status status;
  final VoidCallback? onOpen;
  final ValueChanged<User>? onUser;
  final void Function(List<Pic> pics, int index)? onImage;

  /// 长按缩略图：看原图 / 存到相册。
  final void Function(List<Pic> pics, int index)? onLongPressImage;

  /// 点缩略图打开播放器：第一个参数是这条微博的全部视频，第二个是当前序号。
  final void Function(List<VideoInfo> videos, int index)? onVideo;
  final VoidCallback? onLongPress;
  final ValueChanged<String>? onLink;

  /// 转发块/引用链里的链接；详情页主卡用它避免引用里的投票链接回写主微博。
  final ValueChanged<String>? onQuotedLink;
  final VoidCallback? onLike;
  final VoidCallback? onComment;
  final VoidCallback? onRepost;
  final VoidCallback? onFavorite;
  final VoidCallback? onMore;

  /// 点转发块时打开被引用的原微博。
  final ValueChanged<Status>? onOpenQuoted;

  /// 点内嵌投票面板或「投票」入口时打开投票页。
  final VoidCallback? onOpenVote;

  /// 点击「已编辑」标签查看编辑历史。
  final VoidCallback? onEditHistory;

  /// 点击转发块里的「已编辑」标签查看原博编辑历史。
  final ValueChanged<Status>? onQuotedEditHistory;

  /// 详情页引用原博回源成功：把完整正文回写给父级，保证复制/分享一致。
  final ValueChanged<String>? onQuotedFullTextLoaded;
  final bool showActions;
  final bool detail;

  /// 详情页正在异步拉取长微博全文时为 true，配合平滑撑开与轻提示避免媒体瞬移。
  final bool expandingText;

  /// 平板双栏里右栏正在显示这一条时高亮指示，列表和详情对得上。
  final bool selected;

  /// 是否使用无框通栏阅读流样式。默认：信息流列表为 true，详情页为 false。
  final bool? frameless;

  /// 离屏导出卡片图片模式：禁止原博自动发起全文网络请求与展开动画，避免截到加载中占位文案。
  final bool snapshot;

  void _handleLinkSegment(String url, String text) {
    if (isViewImageLink(text)) {
      final pics = _viewImageTargets(status, url);
      if (pics.isNotEmpty) {
        onImage?.call(pics, 0);
        return;
      }
    }
    // 投票卡片缺失时正文里的投票短链就是兜底入口：统一走 onOpenVote，
    // 让列表/主页/收藏也能拿到投票结果回写。
    if (status.isVote &&
        onOpenVote != null &&
        isVoteDisplayLink(text, url)) {
      onOpenVote!.call();
      return;
    }
    onLink?.call(url);
  }

  void _handleQuotedLinkSegment(String url, String text) {
    if (isViewImageLink(text)) {
      final pics = _viewImageTargets(status, url);
      if (pics.isNotEmpty) {
        onImage?.call(pics, 0);
        return;
      }
    }
    (onQuotedLink ?? onLink)?.call(url);
  }

  @override
  Widget build(BuildContext context) {
    // 默认采用「圆角外卡 + 贴边灰带」；传 frameless: true 可切换为无外卡通栏模式。
    final useFrameless = frameless ?? false;
    final hasRetweet = status.retweeted != null;
    final previewTruncated = isTruncatedWeiboHtml(status.textHtml);
    final cleanHtml = previewTruncated
        ? stripFullTextHint(status.textHtml)
        : status.textHtml;
    // 投票卡片已经在卡片内展示时，正文里的「网页链接」投票短链只作为失败兜底，不再露出。
    final displayHtml = status.isVote && status.voteInfo != null
        ? stripVoteDisplayLinkHtml(cleanHtml)
        : cleanHtml;
    final chain = hasRetweet ? parseRepostChain(displayHtml) : null;
    final isSilentLead = chain != null && chain.isLeadSilent;
    final promoteOrigin = chain != null && chain.isAllSilent;

    final scheme = context.colorScheme;
    final bodyLinkColor = scheme.primary.withValues(alpha: 0.82);
    final hPad = useFrameless ? 18.0 : 16.0;
    final cardFill = useFrameless
        ? (snapshot
              ? SurfaceLevel.card.colorOf(scheme)
              : (selected
                    ? scheme.primaryContainer.withValues(alpha: 0.22)
                    : scheme.surface))
        : context.surfaceLevel.next.colorOf(scheme);
    final hideMediaWhileExpanding = detail && expandingText;

    final topChildren = <Widget>[
      _Header(
        status: status,
        detail: detail || snapshot,
        snapshot: snapshot,
        silentRepost: isSilentLead,
        onUser: onUser,
        onEditHistory: onEditHistory,
      ),
      // 正文区：非转发直接渲染；转发且当前博主写了字时只渲染当前博主这一段；
      // 当前博主纯转发没写字时跳过正文占位，避免无意义留白。
      // 详情页等待长微博全文时先不铺媒体，全文与图片同帧出现在最终位置。
      if (!hasRetweet) ...[
        const SizedBox(height: 10),
        _DetailExpandableText(
          animate: detail,
          expanding: detail && expandingText,
          child: _PreviewWeiboText(
            html: displayHtml,
            previewTruncated: previewTruncated,
            appendEllipsis: previewTruncated,
            detail: detail,
            collapsedLines: 8,
            showFullTextAction: !snapshot && onOpen != null,
            onShowFullText: onOpen,
            style: context
                .tuneText(
                  AppTextStyle.body,
                  FontCategory.body,
                  fontSize: 15,
                  height: 1.6,
                  color: scheme.onSurface,
                )
                .copyWith(letterSpacing: 0.15),
            linkColor: bodyLinkColor,
            pillViewImageLinks: true,
            onLink: onLink,
            onLinkSegment: (onLink == null && onOpenVote == null)
                ? null
                : _handleLinkSegment,
          ),
        ),
      ] else if (chain != null)
        _RetweetChainSection(
          chain: chain,
          previewTruncated: previewTruncated,
          detail: detail,
          snapshot: snapshot,
          expandingText: detail && expandingText,
          showLead: !isSilentLead && chain.lead.segments.isNotEmpty,
          onShowFullText: !detail && !snapshot && onOpen != null
              ? onOpen
              : null,
          onLink: onQuotedLink ?? onLink,
          onLinkSegment: (onQuotedLink ?? onLink) == null
              ? null
              : _handleQuotedLinkSegment,
        ),
      if (status.media.isNotEmpty && !hideMediaWhileExpanding) ...[
        const SizedBox(height: 10),
        StatusMediaView(
          media: status.media,
          // 列表态与详情态用不同 scope：跨页推进 DetailPage 时不触发图片 Hero 飞行，
          // 而点图进入 ImageViewerRoute 时仍能按 picHeroTag 匹配衔接。
          heroScope: status.id.isNotEmpty
              ? '${detail ? 'd' : 's'}:${status.id}'
              : null,
          collapseOverflow: !detail && !snapshot,
          onImage: onImage,
          onLongPressImage: onLongPressImage,
          onVideo: onVideo,
        ),
      ],
      if (status.bigPic != null && !hideMediaWhileExpanding) ...[
        const SizedBox(height: 10),
        _BigPicBlock(
          bigPic: status.bigPic!,
          onTap: () => onImage?.call(
            [Pic(thumb: status.bigPic!.url, large: status.bigPic!.url)],
            0,
          ),
        ),
      ],
      // 投票面板和正文同在一张卡片里（Share 同款），不再拆成两张卡；
      // 拿不到网页版投票数据时退回卡片内的「投票 / 参与投票」入口。
      if (status.isVote) ...[
        const SizedBox(height: 10),
        if (status.voteInfo != null)
          VoteCard(vote: status.voteInfo!, onOpen: onOpenVote)
        else
          _VoteTag(detail: detail && !snapshot, onTap: onOpenVote),
      ],
    ];

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            hPad,
            snapshot ? 18 : (detail ? 10 : 15),
            hPad,
            hasRetweet || showActions ? 0 : (snapshot ? 18 : 14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: topChildren,
          ),
        ),
        // 原博区：左右彻底贴满外卡/屏幕边缘的平铺灰带，零左右白缝、零内层圆角。
        if (hasRetweet) ...[
          SizedBox(height: promoteOrigin ? 10 : 11),
          if (isUnavailableRetweet(status.retweeted!))
            _UnavailableRetweetStrip(
              label: unavailableRetweetLabel(status.retweeted!),
              horizontalPadding: hPad,
              behind: cardFill,
            )
          else
            RetweetBlock(
              status: status.retweeted!,
              heroScope:
                  '${detail ? 'drt' : 'rt'}:${status.id}:${status.retweeted!.id}',
              promoted: promoteOrigin,
              detail: detail,
              snapshot: snapshot,
              collapseOverflow: !detail && !snapshot,
              autoLoadFullText: !snapshot,
              showFullTextAction: !snapshot,
              onFullTextLoaded: onQuotedFullTextLoaded,
              horizontalPadding: hPad,
              behind: cardFill,
              onOpen: onOpenQuoted == null
                  ? null
                  : () => onOpenQuoted!(status.retweeted!),
              onUser: onUser,
              onImage: onImage,
              onLongPressImage: onLongPressImage,
              onVideo: onVideo,
              onLink: onQuotedLink ?? onLink,
              onEditHistory: onQuotedEditHistory == null
                  ? null
                  : () => onQuotedEditHistory!(status.retweeted!),
            ),
        ],
        if (showActions)
          Padding(
            padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 10),
            child: ActionRow(
              status: status,
              onLike: onLike,
              onComment: onComment,
              onRepost: onRepost,
              onFavorite: onFavorite,
              onMore: onMore,
              compact: !detail,
            ),
          ),
      ],
    );

    Widget surface;
    if (!useFrameless) {
      // 圆角外卡 + 贴边灰带：统一补上克制的细描边与浅色微投影，
      // 转发灰带裁在内层，细描边画在前景层，卡片边缘与背景绝不融为一体。
      final dark = scheme.brightness == Brightness.dark;
      final borderSide = selected
          ? BorderSide(color: scheme.primary.withValues(alpha: 0.55), width: 1.5)
          : BorderSide(
              color: scheme.outlineVariant.withValues(
                alpha: dark ? 0.30 : 0.65,
              ),
              width: 0.6,
            );
      final cardRadius = BorderRadius.circular(hoboCardRadius);
      if (hasRetweet) {
        // 用标准圆角矩形 + ClipRRect 替代超椭圆外框/裁剪，并省掉列表每卡极淡的模糊投影，
        // 底色、裁剪与细描边几何完全重合，降低信息流 120Hz 滚动期间的逐卡光栅开销。
        surface = DecoratedBox(
          decoration: ShapeDecoration(
            color: cardFill,
            shape: RoundedRectangleBorder(borderRadius: cardRadius),
          ),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: ShapeDecoration(
              shape: RoundedRectangleBorder(
                borderRadius: cardRadius,
                side: borderSide,
              ),
            ),
            child: ClipRRect(
              borderRadius: cardRadius,
              child: content,
            ),
          ),
        );
      } else {
        surface = DecoratedBox(
          decoration: ShapeDecoration(
            color: cardFill,
            shape: RoundedRectangleBorder(
              borderRadius: cardRadius,
              side: borderSide,
            ),
          ),
          child: content,
        );
      }
    } else {
      surface = ColoredBox(color: cardFill, child: content);
      if (selected) {
        surface = Stack(
          children: [
            surface,
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 3,
              child: ColoredBox(color: scheme.primary),
            ),
          ],
        );
      }
    }

    if (onOpen == null && onLongPress == null) return surface;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onOpen,
      onLongPress: onLongPress == null
          ? null
          : () {
              Feedback.forLongPress(context);
              onLongPress!();
            },
      child: surface,
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.status,
    required this.detail,
    required this.silentRepost,
    this.snapshot = false,
    this.onUser,
    this.onEditHistory,
  });

  final Status status;
  final bool detail;
  final bool silentRepost;
  final bool snapshot;
  final ValueChanged<User>? onUser;
  final VoidCallback? onEditHistory;

  @override
  Widget build(BuildContext context) {
    final user = status.user;
    final scheme = context.colorScheme;

    // 列表态减法头部：单行展示「34px 头像 + 昵称」与右对齐「转发标记 · 相对时间」。
    // 精确时间、机型来源与 IP 属地下沉到详情页，避免每条顶部变成元数据仪表盘。
    if (!detail && !snapshot) {
      final timeLabel = formatWeiboTime(status.createdAt);
      final metaStyle = AppTextStyle.caption1.of(context).copyWith(
        fontSize: 12,
        height: 1.25,
        leadingDistribution: TextLeadingDistribution.even,
        color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
      );
      const metaStrut = StrutStyle(
        fontSize: 12,
        height: 1.25,
        forceStrutHeight: true,
        leadingDistribution: TextLeadingDistribution.even,
      );
      final headerRow = Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Avatar(
            url: user?.avatar ?? '',
            size: 34,
            onTap: user == null ? null : () => onUser?.call(user),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: user == null ? null : () => onUser?.call(user),
              child: Text(
                user?.name ?? '微博',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.tuneText(
                  AppTextStyle.subheadline,
                  FontCategory.author,
                  emphasized: true,
                  fontSize: 14.5,
                  color: scheme.onSurface,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            flex: 0,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 180),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (silentRepost) ...[
                    GlyphIcon(
                      HoboGlyphs.repost,
                      size: 12.5,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
                    ),
                    const SizedBox(width: 3),
                  ],
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        if (silentRepost)
                          Text('转发 · ', style: metaStyle, strutStyle: metaStrut),
                        Flexible(
                          child: Text(
                            timeLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: metaStyle,
                            strutStyle: metaStrut,
                          ),
                        ),
                        if (status.isEdited) ...[
                          Text(
                            ' · ',
                            style: metaStyle.copyWith(
                              color: scheme.onSurfaceVariant.withValues(
                                alpha: 0.55,
                              ),
                            ),
                            strutStyle: metaStrut,
                          ),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: onEditHistory,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Text(
                                '已编辑',
                                style: metaStyle.copyWith(
                                  color: onEditHistory != null
                                      ? scheme.primary.withValues(alpha: 0.85)
                                      : scheme.onSurfaceVariant.withValues(
                                          alpha: 0.72,
                                        ),
                                ),
                                strutStyle: metaStrut,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
      return _withVisibilityAbove(headerRow);
    }

    // 详情页与导出卡片统一保留完整元数据（精确时间、机型来源、IP 属地）；
    // 导出卡片隐藏静态图无意义的「已编辑」胶囊，改为右上角极简 Mambo 矢量标识。
    final exactTime = formatWeiboTimeExact(
      status.createdAt,
      alwaysShowDate: true,
    );
    final timeLabel = exactTime.isNotEmpty
        ? exactTime
        : formatWeiboTime(status.createdAt);
    final meta = joinMeta([
      timeLabel,
      if (snapshot && silentRepost) '转发',
      status.source,
      if (status.region.isNotEmpty) status.region,
    ]);
    final headerRow = Row(
      crossAxisAlignment: meta.isEmpty
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        Avatar(
          url: user?.avatar ?? '',
          size: 40,
          onTap: user == null ? null : () => onUser?.call(user),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: user == null ? null : () => onUser?.call(user),
                      child: Text(
                        user?.name ?? '微博',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.tuneText(
                          AppTextStyle.subheadline,
                          FontCategory.author,
                          emphasized: true,
                          fontSize: 15,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                  if (status.isEdited && !snapshot)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: _EditedTag(onTap: onEditHistory, compact: true),
                    ),
                ],
              ),
              if (meta.isNotEmpty) ...[
                const SizedBox(height: 3),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: user == null ? null : () => onUser?.call(user),
                  child: Text(
                    meta,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption1.of(context).copyWith(
                      fontSize: 12,
                      height: 1.35,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (snapshot) ...[
          const SizedBox(width: 10),
          Padding(
            padding: EdgeInsets.only(top: meta.isEmpty ? 0 : 2),
            child: _MamboBrandMark(
              key: const ValueKey('mambo-card-brand-mark'),
              size: 22,
            ),
          ),
        ],
      ],
    );
    return _withVisibilityAbove(headerRow);
  }

  /// 可见范围标签（仅粉丝可见等）贴在头像与昵称行上方：
  /// 列表和详情共用同一入口，两端位置与优先级始终一致。
  Widget _withVisibilityAbove(Widget headerRow) {
    final visibility = status.visibility;
    if (visibility == null || visibility.isPublic) return headerRow;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _VisibilityTag(label: visibility.label),
        const SizedBox(height: 6),
        headerRow,
      ],
    );
  }
}

/// 导出卡片右上角 Mambo 渐变矢量标识（复刻 `mambo_icon.svg` 的四段品牌渐变，
/// 与应用图标同色；无位图资源 IO，在任意高清倍率下边缘完全锐利）。
class _MamboBrandMark extends StatelessWidget {
  const _MamboBrandMark({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: const CustomPaint(painter: _MamboBrandMarkPainter()),
    );
  }
}

class _MamboBrandMarkPainter extends CustomPainter {
  const _MamboBrandMarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    // 原矢量有效区域约为 [162, 892] x [166, 830]，按统一比例居中绘制。
    const contentSpan = 760.0;
    final scale =
        (size.width < size.height ? size.width : size.height) / contentSpan;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.translate(-527.0, -498.0);

    final lowerCard = RRect.fromLTRBR(
      162,
      486,
      162 + 372,
      486 + 344,
      const Radius.circular(58),
    );
    final upperCard = RRect.fromLTRBR(
      369,
      317,
      369 + 372,
      317 + 344,
      const Radius.circular(58),
    );

    final lowerFill = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true
      ..shader = ui.Gradient.linear(
        const Offset(162, 830),
        const Offset(534, 486),
        const [Color(0xFFF21A31), Color(0xFFFA3534), Color(0xFFFC4435)],
        const [0.0, 0.55, 1.0],
      );
    canvas.drawRRect(lowerCard, lowerFill);

    final upperFill = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true
      ..shader = ui.Gradient.linear(
        const Offset(369, 661),
        const Offset(741, 317),
        const [Color(0xFFFF3D5A), Color(0xFFFF4C72), Color(0xFFFF6699)],
        const [0.0, 0.55, 1.0],
      );
    canvas.drawRRect(upperCard, upperFill);

    final overlapFill = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true
      ..shader = ui.Gradient.linear(
        const Offset(369, 661),
        const Offset(534, 486),
        const [Color(0xFFFF866B), Color(0xFFFFA95F), Color(0xFFFFD15C)],
        const [0.0, 0.5, 1.0],
      );
    canvas.save();
    canvas.clipRRect(lowerCard);
    canvas.drawRRect(upperCard, overlapFill);
    canvas.restore();

    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 34
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true
      ..shader = ui.Gradient.linear(
        const Offset(685, 373),
        const Offset(875, 185),
        const [Color(0xFFFA3346), Color(0xFFFF4A6B), Color(0xFFFF6392)],
        const [0.0, 0.55, 1.0],
      );

    final innerArc = Path()
      ..moveTo(692, 253)
      ..arcToPoint(
        const Offset(805, 366),
        radius: const Radius.circular(120),
        clockwise: true,
      );
    canvas.drawPath(innerArc, arcPaint);

    final outerArc = Path()
      ..moveTo(692, 183)
      ..arcToPoint(
        const Offset(875, 366),
        radius: const Radius.circular(190),
        clockwise: true,
      );
    canvas.drawPath(outerArc, arcPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_MamboBrandMarkPainter oldDelegate) => false;
}

/// 统一的轻量文字操作链接（「查看全文」「重新加载全文」等），
/// 让正文兜底入口与引用块详情重试共用同一套点击区、语义和排版。
class _TextLinkAction extends StatelessWidget {
  const _TextLinkAction({
    required this.label,
    required this.onTap,
    this.color,
  });

  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? context.colorScheme.primary.withValues(alpha: 0.86);
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            label,
            style: AppTextStyle.caption1.of(context).copyWith(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}

/// 列表/详情通用的微博正文预览：
/// - 接口截断预览：剥离接口原生「全文/展开」链接，按 [collapsedLines] 折叠，并在下方
///   显示统一的「查看全文」入口（点击跳详情页）；快照/无跳转回调时不显示入口。
/// - 非接口截断但布局溢出：同样在下方显示「查看全文」兜底入口。
/// - 详情态：剥离原生链接后完整展示（最多 400 行），不显示入口。
class _PreviewWeiboText extends StatefulWidget {
  const _PreviewWeiboText({
    required this.html,
    this.segments,
    required this.previewTruncated,
    required this.detail,
    required this.collapsedLines,
    required this.showFullTextAction,
    required this.onShowFullText,
    required this.style,
    required this.linkColor,
    this.onLink,
    this.onLinkSegment,
    this.pillViewImageLinks = false,
    this.appendEllipsis = false,
    this.textKey,
    this.onOverflowChanged,
  });

  final String html;
  final List<WeiboSegment>? segments;
  final bool previewTruncated;
  final bool detail;
  final int collapsedLines;
  final bool showFullTextAction;
  final VoidCallback? onShowFullText;
  final TextStyle style;
  final Color linkColor;
  final ValueChanged<String>? onLink;
  final void Function(String url, String text)? onLinkSegment;
  final bool pillViewImageLinks;

  /// 预览被接口截断时，是否在可见正文末尾补 `…`（由外层决定落点，转发链只在最后一个内容节点补）。
  final bool appendEllipsis;
  final Key? textKey;
  final ValueChanged<bool>? onOverflowChanged;

  @override
  State<_PreviewWeiboText> createState() => _PreviewWeiboTextState();
}

class _PreviewWeiboTextState extends State<_PreviewWeiboText> {
  bool _overflow = false;
  String? _cleanHtmlSource;
  String? _cleanHtmlValue;
  List<WeiboSegment>? _ellipsisSource;
  List<WeiboSegment>? _ellipsisValue;

  @override
  void didUpdateWidget(covariant _PreviewWeiboText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.html != widget.html ||
        !identical(oldWidget.segments, widget.segments) ||
        oldWidget.previewTruncated != widget.previewTruncated ||
        oldWidget.detail != widget.detail ||
        oldWidget.showFullTextAction != widget.showFullTextAction ||
        oldWidget.collapsedLines != widget.collapsedLines) {
      _overflow = false;
    }
  }

  void _handleOverflow(bool overflow) {
    if (!mounted) return;
    widget.onOverflowChanged?.call(overflow);
    if (_overflow == overflow) return;
    setState(() => _overflow = overflow);
  }

  String _cleanHtml(String html) {
    if (!widget.previewTruncated) return html;
    if (_cleanHtmlSource == html && _cleanHtmlValue != null) {
      return _cleanHtmlValue!;
    }
    final cleaned = stripFullTextHint(html);
    _cleanHtmlSource = html;
    _cleanHtmlValue = cleaned;
    return cleaned;
  }

  List<WeiboSegment> _segmentsWithEllipsis(List<WeiboSegment> segments) {
    if (segments.isEmpty) return segments;
    if (identical(_ellipsisSource, segments) && _ellipsisValue != null) {
      return _ellipsisValue!;
    }
    final out = List<WeiboSegment>.unmodifiable([
      ...segments,
      const WeiboTextSegment('…'),
    ]);
    _ellipsisSource = segments;
    _ellipsisValue = out;
    return out;
  }

  Widget _buildText({
    required int maxLines,
    bool appendEllipsis = false,
    ValueChanged<bool>? onOverflowChanged,
  }) {
    final segments = widget.segments;
    if (segments != null) {
      if (segments.isEmpty) return const SizedBox.shrink();
      final effectiveSegments = appendEllipsis
          ? _segmentsWithEllipsis(segments)
          : segments;
      return WeiboText.segments(
        key: widget.textKey,
        segments: effectiveSegments,
        style: widget.style,
        maxLines: maxLines,
        linkColor: widget.linkColor,
        pillViewImageLinks: widget.pillViewImageLinks,
        onLink: widget.onLink,
        onLinkSegment: widget.onLinkSegment,
        onOverflowChanged: onOverflowChanged,
      );
    }
    final html = _cleanHtml(widget.html);
    if (!hasVisibleWeiboHtml(html)) return const SizedBox.shrink();
    // 接口截断的预览统一补一个省略号：内容没超出行数时它显示在末尾；
    // 超出时由 maxLines 的 overflow ellipsis 接管，两者不会重复。
    final effectiveHtml = appendEllipsis ? '$html…' : html;
    return WeiboText(
      key: widget.textKey,
      html: effectiveHtml,
      style: widget.style,
      maxLines: maxLines,
      linkColor: widget.linkColor,
      pillViewImageLinks: widget.pillViewImageLinks,
      onLink: widget.onLink,
      onLinkSegment: widget.onLinkSegment,
      onOverflowChanged: onOverflowChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final showAction =
        !widget.detail &&
        widget.showFullTextAction &&
        widget.onShowFullText != null;
    if (widget.detail) {
      return _buildText(maxLines: 400, appendEllipsis: widget.appendEllipsis);
    }
    if (widget.previewTruncated) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildText(
            maxLines: widget.collapsedLines,
            appendEllipsis: widget.appendEllipsis,
          ),
          if (showAction)
            _TextLinkAction(label: '查看全文', onTap: widget.onShowFullText!),
        ],
      );
    }
    final detectOverflow = showAction || widget.onOverflowChanged != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildText(
          maxLines: widget.collapsedLines,
          onOverflowChanged: detectOverflow ? _handleOverflow : null,
        ),
        if (showAction && _overflow)
          _TextLinkAction(label: '查看全文', onTap: widget.onShowFullText!),
      ],
    );
  }
}

/// 转发微博的「当前博主正文 + 中间转发链」整体区域：统一管理两段文本的溢出与
/// 「查看全文」入口，保证整张卡片最多只出现一个入口、且点击跳当前微博详情页。
class _RetweetChainSection extends StatefulWidget {
  const _RetweetChainSection({
    required this.chain,
    required this.previewTruncated,
    required this.detail,
    required this.snapshot,
    required this.expandingText,
    required this.showLead,
    required this.onShowFullText,
    required this.onLink,
    required this.onLinkSegment,
  });

  final ParsedRepostChain chain;
  final bool previewTruncated;
  final bool detail;
  final bool snapshot;
  final bool expandingText;
  final bool showLead;
  final VoidCallback? onShowFullText;
  final ValueChanged<String>? onLink;
  final void Function(String url, String text)? onLinkSegment;

  @override
  State<_RetweetChainSection> createState() => _RetweetChainSectionState();
}

class _RetweetChainSectionState extends State<_RetweetChainSection> {
  bool _leadOverflow = false;
  bool _hopOverflow = false;

  @override
  void didUpdateWidget(covariant _RetweetChainSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chain != widget.chain ||
        oldWidget.previewTruncated != widget.previewTruncated ||
        oldWidget.detail != widget.detail ||
        oldWidget.showLead != widget.showLead) {
      _leadOverflow = false;
      _hopOverflow = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final bodyLinkColor = scheme.primary.withValues(alpha: 0.82);
    final chain = widget.chain;
    final hasHops = chain.hops.isNotEmpty;
    final hasEffectiveHops = chain.effectiveHops.isNotEmpty;
    final actionAllowed =
        !widget.detail && !widget.snapshot && widget.onShowFullText != null;

    final leadOwnsPreviewAction =
        actionAllowed && widget.previewTruncated && !hasHops && widget.showLead;
    final leadOwnsOverflowAction =
        actionAllowed &&
        !widget.previewTruncated &&
        !hasHops &&
        widget.showLead;
    final detectLeadOverflow =
        actionAllowed && !widget.previewTruncated && hasHops && widget.showLead;
    final detectHopOverflow =
        actionAllowed && !widget.previewTruncated && hasHops;
    final previewSectionAction =
        actionAllowed &&
        widget.previewTruncated &&
        (hasHops || !widget.showLead);
    final overflowSectionAction =
        actionAllowed &&
        !widget.previewTruncated &&
        hasHops &&
        (_leadOverflow || _hopOverflow);
    final showSectionAction = previewSectionAction || overflowSectionAction;

    final children = <Widget>[];
    if (widget.showLead) {
      children.add(const SizedBox(height: 10));
      children.add(
        _DetailExpandableText(
          animate: widget.detail,
          expanding: widget.expandingText,
          child: _PreviewWeiboText(
            html: '',
            segments: chain.lead.segments,
            previewTruncated: widget.previewTruncated,
            appendEllipsis:
                widget.previewTruncated &&
                widget.showLead &&
                !hasEffectiveHops,
            detail: widget.detail,
            collapsedLines: 8,
            showFullTextAction: leadOwnsPreviewAction || leadOwnsOverflowAction,
            onShowFullText: widget.onShowFullText,
            onOverflowChanged: detectLeadOverflow
                ? (overflow) {
                    if (!mounted || _leadOverflow == overflow) return;
                    setState(() => _leadOverflow = overflow);
                  }
                : null,
            style: context
                .tuneText(
                  AppTextStyle.body,
                  FontCategory.body,
                  fontSize: 15,
                  height: 1.6,
                  color: scheme.onSurface,
                )
                .copyWith(letterSpacing: 0.15),
            linkColor: bodyLinkColor,
            pillViewImageLinks: true,
            onLink: widget.onLink,
            onLinkSegment: widget.onLinkSegment,
          ),
        ),
      );
    }
    if (hasHops) {
      children.add(SizedBox(height: widget.showLead ? 9 : 10));
      children.add(
        _RepostChainBlock(
          chain: chain,
          initiallyExpanded: widget.detail,
          detail: widget.detail,
          snapshot: widget.snapshot,
          previewTruncated: widget.previewTruncated,
          appendEllipsis:
              widget.previewTruncated &&
              (hasEffectiveHops || !widget.showLead),
          onOverflowChanged: detectHopOverflow
              ? (overflow) {
                  if (!mounted || _hopOverflow == overflow) return;
                  setState(() => _hopOverflow = overflow);
                }
              : null,
          onLink: widget.onLink,
          onLinkSegment: widget.onLinkSegment,
        ),
      );
    } else if (showSectionAction && !widget.showLead) {
      children.add(const SizedBox(height: 8));
    }
    if (showSectionAction) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 2));
      children.add(
        _TextLinkAction(label: '查看全文', onTap: widget.onShowFullText!),
      );
    }
    if (children.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }
}

/// 平级左侧 2px 细竖线折叠转发链。
///
/// 无论转发叠了多少层，始终保持单一缩进深度；默认只露出前 1 条有效发言，
/// 纯转发噪音自动折叠，展开按钮动态提示被折叠层数与含图数。
class _RepostChainBlock extends StatefulWidget {
  const _RepostChainBlock({
    required this.chain,
    this.initiallyExpanded = false,
    this.detail = false,
    this.snapshot = false,
    this.previewTruncated = false,
    this.appendEllipsis = false,
    this.onOverflowChanged,
    this.onLink,
    this.onLinkSegment,
  });

  final ParsedRepostChain chain;
  final bool initiallyExpanded;
  final bool detail;
  final bool snapshot;
  final bool previewTruncated;
  final bool appendEllipsis;
  final ValueChanged<bool>? onOverflowChanged;
  final ValueChanged<String>? onLink;
  final void Function(String url, String text)? onLinkSegment;

  @override
  State<_RepostChainBlock> createState() => _RepostChainBlockState();
}

class _RepostChainBlockState extends State<_RepostChainBlock> {
  late bool _expanded = widget.initiallyExpanded;
  final Set<int> _overflowHops = <int>{};
  bool _reportedAnyOverflow = false;

  int get _visibleHopCount {
    final total = widget.chain.effectiveHops.length;
    if (widget.detail || _expanded) return total;
    return total < _defaultVisibleRepostHops ? total : _defaultVisibleRepostHops;
  }

  bool get _hasVisibleOverflow =>
      _overflowHops.any((index) => index < _visibleHopCount);

  void _notifyOverflow() {
    final any = _hasVisibleOverflow;
    if (_reportedAnyOverflow == any) return;
    _reportedAnyOverflow = any;
    widget.onOverflowChanged?.call(any);
  }

  @override
  void didUpdateWidget(covariant _RepostChainBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chain != widget.chain ||
        oldWidget.initiallyExpanded != widget.initiallyExpanded ||
        oldWidget.detail != widget.detail ||
        oldWidget.snapshot != widget.snapshot ||
        oldWidget.previewTruncated != widget.previewTruncated) {
      _expanded = widget.initiallyExpanded;
      _overflowHops.clear();
      _reportedAnyOverflow = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final chain = widget.chain;
    final scheme = context.colorScheme;
    // 全链都是无正文转发时，不画空的竖线轨。
    if (chain.effectiveHops.isEmpty) {
      if (chain.noiseHops.isEmpty) return const SizedBox.shrink();
      return Text(
        widget.appendEllipsis
            ? '经 ${chain.noiseHops.length} 人转发…'
            : '经 ${chain.noiseHops.length} 人转发',
        style: AppTextStyle.caption1.of(context).copyWith(
          fontSize: 12,
          color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
        ),
      );
    }

    final visibleHops = widget.detail || _expanded
        ? chain.effectiveHops
        : chain.effectiveHops.take(_defaultVisibleRepostHops).toList();
    final hiddenTotal = chain.hiddenTotalCount(_defaultVisibleRepostHops);
    final hiddenImages = chain.hiddenImageCount(_defaultVisibleRepostHops);
    final hasCollapsible =
        !widget.detail && !widget.snapshot && hiddenTotal > 0;
    final enableOverflowCheck =
        !widget.detail &&
        !widget.previewTruncated &&
        widget.onOverflowChanged != null;

    final expandLabel = _expanded
        ? '收起中间转发'
        : hiddenImages > 0
            ? '展开其余 $hiddenTotal 层转发 · 含 $hiddenImages 张图'
            : '展开其余 $hiddenTotal 层转发';

    final noiseNames = chain.noiseHops
        .map((h) => h.author ?? '')
        .where((name) => name.isNotEmpty)
        .take(3)
        .join('、');
    final noiseSuffix = chain.noiseHops.length > 3 ? ' 等' : '';

    return Container(
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.7),
            width: 2,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < visibleHops.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            _RepostHopTile(
              key: ValueKey('hop:$i:${visibleHops[i].author ?? ''}'),
              hop: visibleHops[i],
              detail: widget.detail,
              enableOverflowCheck: enableOverflowCheck,
              appendEllipsis:
                  widget.appendEllipsis && i == visibleHops.length - 1,
              onOverflowChanged: (overflow) {
                if (!mounted) return;
                final changed = overflow
                    ? _overflowHops.add(i)
                    : _overflowHops.remove(i);
                if (changed) setState(() {});
                _notifyOverflow();
              },
              onLink: widget.onLink,
              onLinkSegment: widget.onLinkSegment,
            ),
          ],
          if (_expanded && chain.noiseHops.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              noiseNames.isNotEmpty
                  ? '已折叠 ${chain.noiseHops.length} 条无正文转发（$noiseNames$noiseSuffix）'
                  : '已折叠 ${chain.noiseHops.length} 条无正文转发',
              style: AppTextStyle.caption1.of(context).copyWith(
                fontSize: 12,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.68),
              ),
            ),
          ],
          if (hasCollapsible) ...[
            const SizedBox(height: 6),
            Semantics(
              button: true,
              label: expandLabel,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  setState(() => _expanded = !_expanded);
                  _notifyOverflow();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: ShapeDecoration(
                    color: scheme.surfaceContainerHigh.withValues(alpha: 0.65),
                    shape: AppShape.full,
                  ),
                  child: Text(
                    expandLabel,
                    style: AppTextStyle.caption1.of(context).copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RepostHopTile extends StatefulWidget {
  const _RepostHopTile({
    super.key,
    required this.hop,
    this.detail = false,
    this.enableOverflowCheck = false,
    this.appendEllipsis = false,
    this.onOverflowChanged,
    this.onLink,
    this.onLinkSegment,
  });

  final RepostHop hop;
  final bool detail;
  final bool enableOverflowCheck;
  final bool appendEllipsis;
  final ValueChanged<bool>? onOverflowChanged;
  final ValueChanged<String>? onLink;
  final void Function(String url, String text)? onLinkSegment;

  @override
  State<_RepostHopTile> createState() => _RepostHopTileState();
}

class _RepostHopTileState extends State<_RepostHopTile> {
  TapGestureRecognizer? _authorRecognizer;
  List<WeiboSegment>? _ellipsisSource;
  List<WeiboSegment>? _ellipsisValue;

  @override
  void dispose() {
    _authorRecognizer?.dispose();
    super.dispose();
  }

  List<WeiboSegment> _segmentsForDisplay(List<WeiboSegment> segments) {
    if (!widget.appendEllipsis || segments.isEmpty) return segments;
    if (identical(_ellipsisSource, segments) && _ellipsisValue != null) {
      return _ellipsisValue!;
    }
    final out = List<WeiboSegment>.unmodifiable([
      ...segments,
      const WeiboTextSegment('…'),
    ]);
    _ellipsisSource = segments;
    _ellipsisValue = out;
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final hop = widget.hop;
    final hasAuthor = hop.author != null && hop.author!.isNotEmpty;
    final linkable = hasAuthor &&
        hop.authorUrl != null &&
        hop.authorUrl!.isNotEmpty &&
        widget.onLink != null;
    if (linkable) {
      // recognizer 跨 rebuild 复用，只更新回调；放在 build 里 dispose 会让
      // WeiboText 缓存中的旧 TextSpan 继续引用已释放的 recognizer。
      final recognizer = _authorRecognizer ??= TapGestureRecognizer();
      recognizer.onTap = () => widget.onLink?.call(hop.authorUrl!);
    } else if (_authorRecognizer != null) {
      _authorRecognizer!.dispose();
      _authorRecognizer = null;
    }

    final prefixSpans = <InlineSpan>[];
    if (hasAuthor) {
      prefixSpans.add(
        TextSpan(
          text: '${hop.author!} ',
          recognizer: linkable ? _authorRecognizer : null,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: scheme.onSurface,
          ),
        ),
      );
    }

    return WeiboText.segments(
      segments: _segmentsForDisplay(hop.segments),
      prefixSpans: prefixSpans,
      style: context.tuneText(
        AppTextStyle.body,
        FontCategory.retweet,
        fontSize: 13.5,
        height: 1.52,
        color: scheme.onSurfaceVariant,
      ),
      linkColor: scheme.primary.withValues(alpha: 0.8),
      maxLines: widget.detail ? 400 : 6,
      pillViewImageLinks: true,
      onLink: widget.onLink,
      onLinkSegment: widget.onLinkSegment,
      onOverflowChanged: widget.detail || !widget.enableOverflowCheck
          ? null
          : widget.onOverflowChanged,
    );
  }
}

/// 原博已删除/不可见时的单行贴边失效灰带（无孤立 `@`，禁用点击）。
class _UnavailableRetweetStrip extends StatelessWidget {
  const _UnavailableRetweetStrip({
    required this.label,
    this.horizontalPadding = 16,
    this.behind,
  });

  final String label;
  final double horizontalPadding;
  final Color? behind;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final fg = scheme.onSurfaceVariant.withValues(alpha: 0.68);
    final bandFill = _retweetBandFill(scheme, behind: behind);
    return ColoredBox(
      color: bandFill,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: horizontalPadding,
          vertical: 10,
        ),
        child: Row(
          children: [
            GlyphIcon(HoboGlyphs.info, size: 14, color: fg),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.caption1.of(context).copyWith(
                  fontSize: 12.5,
                  color: fg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Color _retweetBandFill(ColorScheme scheme, {Color? behind}) {
  if (scheme.brightness == Brightness.light) {
    // 浅色模式固定用比页面画布(#EFEFF2)更浅一档的柔和灰带(#F6F7F9)，
    // 既与纯白主卡区分，又彻底避免左右贴边与页面背景撞色。
    return scheme.surfaceContainerLow;
  }
  final base = behind ?? scheme.surface;
  return Color.alphaBlend(const Color(0x14FFFFFF), base);
}

/// 详情页长微博正文平滑撑开包装：仅在详情页启用，信息流卡片零开销直通。
class _DetailExpandableText extends StatelessWidget {
  const _DetailExpandableText({
    required this.animate,
    required this.expanding,
    required this.child,
  });

  final bool animate;
  final bool expanding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!animate) return child;
    final scheme = context.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        child,
        if (expanding)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '正在展开全文…',
              style: AppTextStyle.caption1.of(context).copyWith(
                fontSize: 12,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
              ),
            ),
          ),
      ],
    );
  }
}

/// 卡片右上角与转发块里的「已编辑」标签：支持直接点击查看编辑历史。
class _EditedTag extends StatelessWidget {
  const _EditedTag({this.onTap, this.compact = false});

  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final clickable = onTap != null;
    final fg = clickable ? scheme.primary : scheme.onSurfaceVariant;
    final bg = clickable
        ? scheme.primaryContainer.withValues(alpha: 0.55)
        : scheme.surfaceContainerHighest.withValues(alpha: 0.7);
    final pill = Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 7,
        vertical: compact ? 2 : 3,
      ),
      decoration: ShapeDecoration(color: bg, shape: AppShape.full),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlyphIcon(HoboGlyphs.edit, size: compact ? 10 : 11, color: fg),
          const SizedBox(width: 3),
          Text(
            '已编辑',
            style: AppTextStyle.caption2.of(context).copyWith(
              fontSize: compact ? 10 : 11,
              fontWeight: clickable ? FontWeight.w500 : FontWeight.w400,
              color: fg,
            ),
          ),
        ],
      ),
    );
    if (!clickable) return pill;
    return Semantics(
      button: true,
      label: '查看编辑历史',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: pill,
        ),
      ),
    );
  }
}

class _VisibilityTag extends StatelessWidget {
  const _VisibilityTag({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: ShapeDecoration(
        color: context.colorScheme.primaryContainer.withValues(alpha: 0.6),
        shape: AppShape.full,
      ),
      child: Text(
        label,
        style: AppTextStyle.caption2.of(context).copyWith(
          fontSize: 11,
          color: context.colorScheme.onPrimaryContainer,
        ),
      ),
    );
  }
}

/// 九宫格。单图按原图比例完整显示（竖图不裁切），两张/四张走两列，其余三列。
class PicGrid extends StatelessWidget {
  const PicGrid({
    super.key,
    required this.pics,
    this.onOpen,
    this.onLongPress,
    this.hero = true,
    this.collapseOverflow = false,
    this.heroScope,
    this.maxWidthFactor = 1,
  });

  final List<Pic> pics;
  final void Function(List<Pic> pics, int index)? onOpen;
  final void Function(List<Pic> pics, int index)? onLongPress;
  final bool hero;

  /// 信息流里超过 9 张图时折叠为 3×3 九宫格，在第 9 格叠加 `+N` 角标；
  /// 点击任意缩略图仍把完整图集交给看图页。
  final bool collapseOverflow;
  final String? heroScope;
  final double maxWidthFactor;

  static const _maxCollapsedCount = 9;

  List<Pic> get _taggedPics {
    if (!hero) return pics;
    final scope = heroScope;
    if (scope == null || scope.isEmpty) return pics;
    return [
      for (var i = 0; i < pics.length; i++)
        pics[i].heroTag.isNotEmpty
            ? pics[i]
            : pics[i].withHeroTag('$scope#$i:${picHeroTag(pics[i])}'),
    ];
  }

  int get _columns => pics.length == 1
      ? 1
      : (pics.length == 2 || pics.length == 4)
      ? 2
      : 3;

  @override
  Widget build(BuildContext context) {
    if (pics.isEmpty) return const SizedBox.shrink();
    final items = _taggedPics;
    final columns = _columns;
    return LayoutBuilder(
      builder: (context, constraints) {
        final full = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 320.0;
        final available = mediaMaxWidthFor(full) * maxWidthFactor;
        if (items.length == 1) {
          final pic = items.first;
          final ratio = pic.width > 0 && pic.height > 0
              ? pic.width / pic.height
              : 3 / 4;
          final portrait = ratio < 1;
          return Align(
            alignment: AlignmentDirectional.centerStart,
            child: SizedBox(
              width: available,
              child: Row(
                children: [
                  Flexible(
                    child: FractionallySizedBox(
                      widthFactor: portrait ? 0.52 : 1.0,
                      alignment: AlignmentDirectional.centerStart,
                      child: _SinglePic(
                        pic: pic,
                        hero: hero,
                        aspectRatio: ratio.clamp(0.55, 2.2),
                        width: available * (portrait ? 0.52 : 1.0),
                        onTap: onOpen == null ? null : () => onOpen!(items, 0),
                        onLongPress: onLongPress == null
                            ? null
                            : () => onLongPress!(items, 0),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        final overflowCount =
            collapseOverflow && items.length > _maxCollapsedCount
            ? items.length - _maxCollapsedCount
            : 0;
        final visibleItems = overflowCount > 0
            ? items.sublist(0, _maxCollapsedCount)
            : items;
        final cellWidth = (available - 4.0 * (columns - 1)) / columns;
        final rows = <Widget>[];
        for (var row = 0; row * columns < visibleItems.length; row++) {
          final slice = visibleItems.skip(row * columns).take(columns).toList();
          rows.add(
            Padding(
              padding: EdgeInsets.only(top: row == 0 ? 0 : 4),
              child: SizedBox(
                width: available,
                child: Row(
                  children: [
                    for (var col = 0; col < columns; col++) ...[
                      if (col > 0) const SizedBox(width: 4),
                      Expanded(
                        child: col < slice.length
                            ? _PicTile(
                                pic: slice[col],
                                hero: hero,
                                width: cellWidth > 0 ? cellWidth : null,
                                overflowCount:
                                    overflowCount > 0 &&
                                        row * columns + col ==
                                            _maxCollapsedCount - 1
                                    ? overflowCount
                                    : 0,
                                onTap: onOpen == null
                                    ? null
                                    : () => onOpen!(
                                        items,
                                        row * columns + col,
                                      ),
                                onLongPress: onLongPress == null
                                    ? null
                                    : () => onLongPress!(
                                        items,
                                        row * columns + col,
                                      ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: rows,
        );
      },
    );
  }
}

class _SinglePic extends StatelessWidget {
  const _SinglePic({
    required this.pic,
    required this.aspectRatio,
    required this.width,
    this.hero = true,
    this.onTap,
    this.onLongPress,
  });

  final Pic pic;
  final double aspectRatio;
  final double width;
  final bool hero;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final isSnapshot = CardSnapshotScope.isSnapshot(context);
    final raw = pic.large.isNotEmpty ? pic.large : pic.thumb;
    final url = (isSnapshot &&
            pic.large.isNotEmpty &&
            ImageDiskCache.isCachedSync(pic.large))
        ? pic.large
        : sizedImageUrl(raw, 690);
    final isTallLong = pic.width > 0 && pic.height > pic.width * 3;
    Widget image = RemoteImage(
      url: url,
      width: width,
      maxCacheWidth: isTallLong ? (isSnapshot ? 1080 : 480) : 1080,
      fit: BoxFit.cover,
      alignment: pic.isLong ? Alignment.topCenter : Alignment.center,
      filterQuality: isSnapshot ? FilterQuality.high : FilterQuality.low,
      placeholderColor: context.colorScheme.surfaceContainerHighest,
    );
    if (hero) {
      image = Hero(
        tag: picHeroTag(pic),
        createRectTween: (begin, end) => RectTween(
          begin: begin == null
              ? null
              : clampLongHeroRect(begin, _heroViewportOf(context)),
          end: end,
        ),
        flightShuttleBuilder: _picFlightShuttle,
        child: image,
      );
    }
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        foregroundDecoration: ShapeDecoration(
          shape: AppShape.all(AppCorner.md).copyWith(
            side: BorderSide(
              color: context.colorScheme.outlineVariant.withValues(alpha: 0.45),
              width: 0.6,
            ),
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppCorner.md),
          child: AspectRatio(
            aspectRatio: aspectRatio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                image,
                if (pic.isLive)
                  const Positioned(
                    right: 8,
                    top: 8,
                    child: _LiveBadge(),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: const ShapeDecoration(
        color: Color(0x99000000),
        shape: AppShape.full,
      ),
      child: Text(
        'LIVE',
        style: AppTextStyle.caption2.of(context).copyWith(
          fontSize: 9,
          fontWeight: FontWeight.w700,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    );
  }
}

class _PicTile extends StatelessWidget {
  const _PicTile({
    required this.pic,
    this.hero = true,
    this.width,
    this.overflowCount = 0,
    this.onTap,
    this.onLongPress,
  });

  final Pic pic;
  final bool hero;
  final double? width;
  final int overflowCount;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final isSnapshot = CardSnapshotScope.isSnapshot(context);
    String url;
    if (isSnapshot && pic.large.isNotEmpty) {
      // 快照导出优先用已缓存原图；否则选 mw690 中图，避免网格图仍用 360px 缩略图被放大发糊。
      url = ImageDiskCache.isCachedSync(pic.large)
          ? pic.large
          : sizedImageUrl(pic.large, 690);
    } else {
      url = pic.thumb.isNotEmpty ? pic.thumb : pic.large;
    }
    final isTallLong = pic.width > 0 && pic.height > pic.width * 3;
    Widget image = RemoteImage(
      url: url,
      width: width,
      height: null,
      maxCacheWidth: isTallLong ? (isSnapshot ? 720 : 360) : 720,
      fit: BoxFit.cover,
      alignment: pic.isLong ? Alignment.topCenter : Alignment.center,
      filterQuality: isSnapshot ? FilterQuality.high : FilterQuality.low,
      placeholderColor: context.colorScheme.surfaceContainerHighest,
    );
    if (hero) {
      image = Hero(
        tag: picHeroTag(pic),
        createRectTween: (begin, end) => RectTween(
          begin: begin == null
              ? null
              : clampLongHeroRect(begin, _heroViewportOf(context)),
          end: end,
        ),
        flightShuttleBuilder: _picFlightShuttle,
        child: image,
      );
    }
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        foregroundDecoration: ShapeDecoration(
          shape: AppShape.all(AppCorner.md).copyWith(
            side: BorderSide(
              color: context.colorScheme.outlineVariant.withValues(alpha: 0.45),
              width: 0.6,
            ),
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppCorner.md),
          child: AspectRatio(
            aspectRatio: 1,
            child: Stack(
              fit: StackFit.expand,
              children: [
                image,
                if (pic.isLive && overflowCount <= 0)
                  const Positioned(
                    right: 6,
                    top: 6,
                    child: _LiveBadge(),
                  ),
                if (overflowCount > 0)
                  ColoredBox(
                    color: const Color(0x8A000000),
                    child: Center(
                      child: Text(
                        '+$overflowCount',
                        style: AppTextStyle.title3.of(context).copyWith(
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFFFFFFFF),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 卡片上的媒体区：按接口顺序铺图片与视频。
class StatusMediaView extends StatelessWidget {
  const StatusMediaView({
    super.key,
    required this.media,
    this.heroScope,
    this.collapseOverflow = false,
    this.onImage,
    this.onLongPressImage,
    this.onVideo,
  });

  final List<StatusMedia> media;
  final String? heroScope;
  final bool collapseOverflow;
  final void Function(List<Pic> pics, int index)? onImage;
  final void Function(List<Pic> pics, int index)? onLongPressImage;
  final void Function(List<VideoInfo> videos, int index)? onVideo;

  @override
  Widget build(BuildContext context) {
    if (media.isEmpty) return const SizedBox.shrink();
    final videos = [
      for (final item in media)
        if (item.video != null) item.video!,
    ];
    final hero = heroScope != null && heroScope!.isNotEmpty;

    final runs = <_MediaRun>[];
    for (final item in media) {
      if (runs.isNotEmpty && runs.last.isVideo == item.isVideo) {
        runs.last.add(item);
      } else {
        runs.add(_MediaRun(isVideo: item.isVideo, first: item));
      }
    }

    final blocks = <Widget>[];
    var videoCursor = 0;
    for (var run = 0; run < runs.length; run++) {
      final current = runs[run];
      if (current.isVideo) {
        final runVideos = [for (final item in current.items) item.video!];
        final start = videoCursor;
        videoCursor += runVideos.length;
        blocks.add(
          runVideos.length == 1
              ? _VideoBlock(
                  video: runVideos.single,
                  onTap: () => onVideo?.call(videos, start),
                )
              : _VideoGrid(
                  videos: runVideos,
                  startIndex: start,
                  total: videos.length,
                  onTap: (index) => onVideo?.call(videos, start + index),
                ),
        );
      } else {
        blocks.add(
          PicGrid(
            pics: [for (final item in current.items) item.pic!],
            heroScope: runs.length == 1 ? heroScope : '${heroScope ?? 'm'}#r$run',
            hero: hero,
            collapseOverflow: collapseOverflow,
            onOpen: onImage,
            onLongPress: onLongPressImage,
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < blocks.length; i++) ...[
          if (i > 0) const SizedBox(height: 4),
          blocks[i],
        ],
      ],
    );
  }
}

class _MediaRun {
  _MediaRun({required this.isVideo, required StatusMedia first}) {
    items.add(first);
  }

  final bool isVideo;
  final List<StatusMedia> items = [];

  void add(StatusMedia item) => items.add(item);
}

class _VideoGrid extends StatelessWidget {
  const _VideoGrid({
    required this.videos,
    required this.startIndex,
    required this.total,
    required this.onTap,
  });

  final List<VideoInfo> videos;
  final int startIndex;
  final int total;
  final void Function(int index) onTap;

  int get _columns => videos.length == 2 ? 2 : 3;

  @override
  Widget build(BuildContext context) {
    final columns = _columns;
    return LayoutBuilder(
      builder: (context, constraints) {
        final full = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width - 64;
        final cellWidth =
            (mediaMaxWidthFor(full) - 4.0 * (columns - 1)) / columns;
        final rows = <Widget>[];
        for (var row = 0; row * columns < videos.length; row++) {
          final slice = videos.skip(row * columns).take(columns).toList();
          rows.add(
            Padding(
              padding: EdgeInsets.only(top: row == 0 ? 0 : 4),
              child: Row(
                children: [
                  for (var col = 0; col < columns; col++) ...[
                    if (col > 0) const SizedBox(width: 4),
                    Expanded(
                      child: col < slice.length
                          ? _VideoTile(
                              key: ValueKey(
                                'video-tile-${startIndex + row * columns + col + 1}',
                              ),
                              video: slice[col],
                              width: cellWidth > 0 ? cellWidth : null,
                              position: startIndex + row * columns + col + 1,
                              total: total,
                              onTap: () => onTap(row * columns + col),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          );
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows);
      },
    );
  }
}

class _VideoTile extends StatelessWidget {
  const _VideoTile({
    super.key,
    required this.video,
    this.width,
    required this.position,
    required this.total,
    required this.onTap,
  });

  final VideoInfo video;
  final double? width;
  final int position;
  final int total;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final duration = video.durationLabel;
    return Semantics(
      button: true,
      label: total > 1 ? '第 $position 个视频，共 $total 个' : '播放视频',
      child: GestureDetector(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppCorner.md),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: [
                RemoteImage(
                  url: video.cover,
                  width: width,
                  fit: BoxFit.cover,
                  placeholderColor: const Color(0xFF1A1A1A),
                ),
                const Center(child: _PlayBadge(size: 34)),
                if (total > 1)
                  Positioned(
                    left: 6,
                    top: 6,
                    child: _MediaCounter(label: '$position/$total'),
                  ),
                if (duration.isNotEmpty)
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: _MediaCounter(label: duration),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MediaCounter extends StatelessWidget {
  const _MediaCounter({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: const ShapeDecoration(
        color: Color(0x99000000),
        shape: AppShape.full,
      ),
      child: Text(
        label,
        style: AppTextStyle.caption2.of(context).copyWith(
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    );
  }
}

class _VideoBlock extends StatelessWidget {
  const _VideoBlock({required this.video, required this.onTap});

  final VideoInfo video;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width - 64;
        return GestureDetector(
          onTap: onTap,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppCorner.md),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RemoteImage(
                    url: video.cover,
                    width: width,
                    fit: BoxFit.cover,
                    placeholderColor: const Color(0xFF1A1A1A),
                  ),
                  const Center(child: _PlayBadge()),
                  if (video.title.isNotEmpty)
                    Positioned(
                      left: 10,
                      right: 10,
                      bottom: 8,
                      child: Text(
                        video.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption1.of(context).copyWith(
                          fontSize: 12,
                          color: const Color(0xFFFFFFFF),
                          shadows: const [
                            Shadow(color: Color(0x99000000), blurRadius: 4),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PlayBadge extends StatelessWidget {
  const _PlayBadge({this.size = 46});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const ShapeDecoration(
        color: Color(0x73000000),
        shape: AppShape.full,
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: 3),
        child: GlyphIcon(
          HoboGlyphs.play,
          size: size * 0.48,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    );
  }
}

class _BigPicBlock extends StatelessWidget {
  const _BigPicBlock({required this.bigPic, required this.onTap});

  final BigPicInfo bigPic;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width - 64;
        return GestureDetector(
          onTap: onTap,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppCorner.md),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: RemoteImage(
                url: sizedImageUrl(bigPic.url, 690),
                width: width,
                fit: BoxFit.cover,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _VoteTag extends StatelessWidget {
  const _VoteTag({this.detail = false, this.onTap});

  final bool detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final row = Row(
      children: [
        GlyphIcon(
          HoboGlyphs.vote,
          size: detail ? 20 : 16,
          color: scheme.primary,
        ),
        const SizedBox(width: 6),
        Text(
          detail ? '参与投票' : '投票',
          style: AppTextStyle.caption1.of(context).copyWith(
            fontSize: 12,
            color: scheme.primary,
          ),
        ),
        if (detail) ...[
          const Spacer(),
          GlyphIcon(
            Glyphs.chevronForward,
            size: 18,
            color: scheme.onSurfaceVariant,
          ),
        ],
      ],
    );
    final content = Padding(
      padding: EdgeInsets.symmetric(vertical: detail ? 4 : 1),
      child: row,
    );
    if (onTap == null) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: content,
    );
  }
}

/// 源微博引用块：左右贴满外卡边缘的平铺浅灰带（零内层圆角、无「原博」角标、保留弱色热度行）。
///
/// 当 [promoted] 为 true（全链无正文纯转发）时，抬升字号与字色让源微博成为主角。
/// 列表态只展示预览，截断时给「查看全文」入口并跳转被引用原博详情页；
/// 详情页（[detail]）自动回源完整正文，不再按 6/8 行折叠。
class RetweetBlock extends StatefulWidget {
  const RetweetBlock({
    super.key,
    required this.status,
    this.heroScope,
    this.promoted = false,
    this.detail = false,
    this.snapshot = false,
    this.collapseOverflow = false,
    this.autoLoadFullText = true,
    this.showFullTextAction = true,
    this.horizontalPadding = 16,
    this.behind,
    this.onOpen,
    this.onUser,
    this.onImage,
    this.onLongPressImage,
    this.onVideo,
    this.onLink,
    this.onEditHistory,
    this.loadFullText,
    this.onFullTextLoaded,
  });

  final Status status;
  final String? heroScope;
  final bool promoted;
  final bool detail;
  final bool snapshot;
  final bool collapseOverflow;
  final bool autoLoadFullText;
  final bool showFullTextAction;
  final double horizontalPadding;
  final Color? behind;
  final VoidCallback? onOpen;
  final ValueChanged<User>? onUser;
  final void Function(List<Pic> pics, int index)? onImage;
  final void Function(List<Pic> pics, int index)? onLongPressImage;
  final void Function(List<VideoInfo> videos, int index)? onVideo;
  final ValueChanged<String>? onLink;
  final VoidCallback? onEditHistory;

  /// 测试或特殊页面可注入的全文加载器；默认走 [Repo.statusFullText]。
  final Future<String?> Function(String id)? loadFullText;

  /// 详情态回源成功后回调完整正文，供父级回写状态以保持一致。
  final ValueChanged<String>? onFullTextLoaded;

  @override
  State<RetweetBlock> createState() => _RetweetBlockState();
}

class _RetweetBlockState extends State<RetweetBlock> {
  bool _loading = false;
  bool _fetching = false;
  bool _startedDetailLoad = false;
  bool _loadFailed = false;
  int _loadRequest = 0;
  String? _fullHtml;

  String get _displayHtml => _fullHtml ?? widget.status.textHtml;

  bool get _needsDetailLoad =>
      widget.detail &&
      widget.autoLoadFullText &&
      isTruncatedWeiboHtml(widget.status.textHtml);

  @override
  void initState() {
    super.initState();
    if (_needsDetailLoad) {
      _loading = true;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loading && !_startedDetailLoad) {
      _startedDetailLoad = true;
      _loadDetailFullText(syncInit: true);
    }
  }

  @override
  void didUpdateWidget(covariant RetweetBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status.id != widget.status.id ||
        oldWidget.status.textHtml != widget.status.textHtml) {
      _loadRequest++;
      _loading = false;
      _fetching = false;
      _startedDetailLoad = false;
      _loadFailed = false;
      _fullHtml = null;
      if (_needsDetailLoad) {
        _loading = true;
        _startedDetailLoad = true;
        _loadDetailFullText(syncInit: true);
      }
    } else if (!oldWidget.detail &&
        widget.detail &&
        widget.autoLoadFullText &&
        _fullHtml == null &&
        isTruncatedWeiboHtml(_displayHtml)) {
      _loadRequest++;
      _fetching = false;
      _loadFailed = false;
      _loading = true;
      _startedDetailLoad = true;
      _loadDetailFullText(syncInit: true);
    }
  }

  Future<String?> _fetchFullText(String targetId) {
    final loader = widget.loadFullText;
    if (loader != null) return loader(targetId);
    return context.read<Repo>().statusFullText(targetId);
  }

  Future<void> _loadDetailFullText({bool syncInit = false}) async {
    if (!mounted || _fetching || _fullHtml != null) return;
    final targetId = widget.status.id;
    final request = ++_loadRequest;
    if (targetId.isEmpty) {
      final failed = widget.detail && isTruncatedWeiboHtml(_displayHtml);
      if (_loading || _loadFailed != failed) {
        if (syncInit) {
          _loading = false;
          _fetching = false;
          _loadFailed = failed;
        } else {
          setState(() {
            _loading = false;
            _fetching = false;
            _loadFailed = failed;
          });
        }
      }
      return;
    }
    if (syncInit) {
      _fetching = true;
      _loading = true;
      _loadFailed = false;
    } else {
      setState(() {
        _fetching = true;
        _loading = true;
        _loadFailed = false;
      });
    }
    String? loadedText;
    try {
      final text = await _fetchFullText(targetId);
      if (!mounted || widget.status.id != targetId || request != _loadRequest) {
        return;
      }
      final loaded = text != null && text.isNotEmpty;
      setState(() {
        if (loaded) {
          _fullHtml = text;
          _loadFailed = false;
          loadedText = text;
        } else {
          _loadFailed = true;
        }
        _fetching = false;
        _loading = false;
      });
    } on Object {
      if (!mounted || widget.status.id != targetId || request != _loadRequest) {
        return;
      }
      setState(() {
        _fetching = false;
        _loading = false;
        _loadFailed = true;
      });
    }
    if (!mounted || request != _loadRequest) return;
    final full = loadedText;
    if (full != null && full.isNotEmpty) {
      widget.onFullTextLoaded?.call(full);
    }
  }

  String _statsLine(Status status) {
    final parts = <String>[
      if (status.reposts > 0) '转发 ${formatCount(status.reposts)}',
      if (status.comments > 0) '评论 ${formatCount(status.comments)}',
      if (status.attitudes > 0) '点赞 ${formatCount(status.attitudes)}',
    ];
    return parts.join(' · ');
  }

  Widget _mutedHint(BuildContext context, String label) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Text(
        label,
        style: AppTextStyle.caption1.of(context).copyWith(
          fontSize: 12,
          color: context.colorScheme.onSurfaceVariant.withValues(alpha: 0.72),
        ),
      ),
    );
  }

  Widget? _buildTextToggle(BuildContext context, ColorScheme scheme) {
    if (!widget.detail || widget.snapshot) return null;
    if (_loading) return _mutedHint(context, '正在展开全文…');
    if (_loadFailed && isTruncatedWeiboHtml(_displayHtml)) {
      if (widget.status.id.isEmpty) {
        return _mutedHint(context, '原博暂时无法加载全文');
      }
      return _TextLinkAction(
        label: '重新加载全文',
        color: scheme.primary.withValues(alpha: 0.85),
        onTap: () {
          _loadDetailFullText();
        },
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final status = widget.status;
    final authorName = status.user?.name.trim() ?? '';
    final stats = _statsLine(status);
    final bandFill = _retweetBandFill(scheme, behind: widget.behind);
    final toggle = _buildTextToggle(context, scheme);
    final previewTruncated = isTruncatedWeiboHtml(_displayHtml);
    final textContent = _PreviewWeiboText(
      textKey: ValueKey(widget.status.id),
      html: _displayHtml,
      previewTruncated: previewTruncated,
      appendEllipsis: previewTruncated,
      detail: widget.detail,
      collapsedLines: widget.promoted ? 8 : 6,
      showFullTextAction: widget.showFullTextAction && widget.onOpen != null,
      onShowFullText: widget.onOpen,
      style: context.tuneText(
        AppTextStyle.body,
        FontCategory.retweet,
        fontSize: widget.promoted ? 14.5 : 14,
        height: widget.promoted ? 1.58 : 1.52,
        color: widget.promoted
            ? scheme.onSurface
            : scheme.onSurfaceVariant,
      ),
      linkColor: scheme.primary.withValues(alpha: 0.8),
      pillViewImageLinks: true,
      onLink: widget.onLink,
      onLinkSegment: widget.onLink == null
          ? null
          : (url, text) {
              if (isViewImageLink(text)) {
                final pics = _viewImageTargets(status, url);
                if (pics.isNotEmpty) {
                  widget.onImage?.call(pics, 0);
                  return;
                }
              }
              widget.onLink?.call(url);
            },
    );
    final content = GestureDetector(
      onTap: widget.onOpen,
      behavior: HitTestBehavior.opaque,
      child: ColoredBox(
        color: bandFill,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            widget.horizontalPadding,
            11,
            widget.horizontalPadding,
            widget.snapshot ? 16 : 12,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (authorName.isNotEmpty)
                Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: status.user == null
                            ? null
                            : () => widget.onUser?.call(status.user!),
                        child: Text(
                          '@$authorName',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.tuneText(
                            AppTextStyle.caption1,
                            FontCategory.author,
                            emphasized: true,
                            fontSize: widget.promoted ? 14 : 13.5,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                    if (status.isEdited && !widget.snapshot) ...[
                      const SizedBox(width: 8),
                      _EditedTag(onTap: widget.onEditHistory, compact: true),
                    ],
                  ],
                ),
              if (authorName.isNotEmpty) const SizedBox(height: 4),
              textContent,
              if (toggle != null) ...[
                const SizedBox(height: 2),
                toggle,
              ],
              if (stats.isNotEmpty) ...[
                const SizedBox(height: 5),
                Text(
                  stats,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption1.of(context).copyWith(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              if (status.media.isNotEmpty && !(widget.detail && _loading)) ...[
                const SizedBox(height: 8),
                StatusMediaView(
                  media: status.media,
                  heroScope:
                      widget.heroScope ??
                      (status.id.isNotEmpty
                          ? '${widget.detail ? 'drt' : 'rt'}:${status.id}'
                          : null),
                  collapseOverflow: widget.collapseOverflow,
                  onImage: widget.onImage,
                  onLongPressImage: widget.onLongPressImage,
                  onVideo: widget.onVideo,
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (!widget.detail || widget.snapshot) return content;
    return ArrivalHold(
      ready: !_loading,
      limit: const Duration(milliseconds: 400),
      child: content,
    );
  }
}

/// 操作栏：列表态左对齐定距、隐藏 0 计数并缩写大数字；详情页保留完整文案与收藏/更多。
class ActionRow extends StatelessWidget {
  const ActionRow({
    super.key,
    required this.status,
    this.onLike,
    this.compact = true,
    this.onComment,
    this.onRepost,
    this.onFavorite,
    this.onMore,
  });

  final Status status;
  final VoidCallback? onLike;
  final bool compact;
  final VoidCallback? onComment;
  final VoidCallback? onRepost;
  final VoidCallback? onFavorite;
  final VoidCallback? onMore;

  String _label(int count, String fallback) {
    if (!compact) {
      return count > 0 ? '$fallback ${formatCount(count)}' : fallback;
    }
    return count > 0 ? formatCount(count) : '';
  }

  bool _isFavorited(BuildContext context) {
    if (status.id.isEmpty) return status.favorited;
    try {
      return context.select<Repo, bool>((r) => r.isFavorited(status.id));
    } on ProviderNotFoundException {
      return status.favorited;
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = context.colorScheme.onSurfaceVariant.withValues(alpha: 0.74);
    final favorited = _isFavorited(context);

    if (compact) {
      return Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: _ActionButton(
                    glyph: HoboGlyphs.repost,
                    label: _label(status.reposts, '转发'),
                    semanticLabel: '转发 ${status.reposts}',
                    color: muted,
                    compact: true,
                    onPressed: onRepost,
                  ),
                ),
                const SizedBox(width: 18),
                Flexible(
                  child: _ActionButton(
                    glyph: HoboGlyphs.comment,
                    label: _label(status.comments, '评论'),
                    semanticLabel: '评论 ${status.comments}',
                    color: muted,
                    compact: true,
                    onPressed: onComment,
                  ),
                ),
                const SizedBox(width: 18),
                Flexible(
                  child: _ActionButton(
                    glyph: HoboGlyphs.like,
                    label: _label(status.attitudes, '赞'),
                    semanticLabel: status.liked
                        ? '取消赞 ${status.attitudes}'
                        : '赞 ${status.attitudes}',
                    filled: status.liked,
                    animateFill: true,
                    color: status.liked ? context.like : muted,
                    compact: true,
                    onPressed: onLike,
                  ),
                ),
              ],
            ),
          ),
          if (onFavorite != null || onMore != null) const SizedBox(width: 8),
          if (onFavorite != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: _ActionButton(
                glyph: HoboGlyphs.bookmark,
                label: '',
                semanticLabel: favorited ? '取消收藏' : '收藏',
                filled: favorited,
                animateFill: true,
                color: favorited ? context.colorScheme.primary : muted,
                compact: true,
                onPressed: onFavorite,
              ),
            ),
          if (onFavorite != null && onMore != null) const SizedBox(width: 8),
          if (onMore != null)
            Semantics(
              button: true,
              label: '更多',
              onTap: onMore,
              excludeSemantics: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onMore,
                child: SizedBox(
                  height: 32,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Center(
                      child: GlyphIcon(
                        HoboGlyphs.more,
                        size: 18,
                        color: muted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    }

    final row = Row(
      children: [
        Expanded(
          child: Center(
            child: _ActionButton(
              glyph: HoboGlyphs.repost,
              label: _label(status.reposts, '转发'),
              semanticLabel: '转发 ${status.reposts}',
              onPressed: onRepost,
            ),
          ),
        ),
        Expanded(
          child: Center(
            child: _ActionButton(
              glyph: HoboGlyphs.comment,
              label: _label(status.comments, '评论'),
              semanticLabel: '评论 ${status.comments}',
              onPressed: onComment,
            ),
          ),
        ),
        Expanded(
          child: Center(
            child: _ActionButton(
              glyph: HoboGlyphs.like,
              label: _label(status.attitudes, '赞'),
              semanticLabel: status.liked
                  ? '取消赞 ${status.attitudes}'
                  : '赞 ${status.attitudes}',
              filled: status.liked,
              animateFill: true,
              color: status.liked ? context.like : null,
              onPressed: onLike,
            ),
          ),
        ),
        if (onFavorite != null)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: _ActionButton(
              glyph: HoboGlyphs.bookmark,
              label: favorited ? '已收藏' : '收藏',
              semanticLabel: favorited ? '取消收藏' : '收藏',
              filled: favorited,
              animateFill: true,
              color: favorited ? context.colorScheme.primary : null,
              onPressed: onFavorite,
            ),
          ),
        if (onMore != null)
          Semantics(
            button: true,
            label: '更多',
            onTap: onMore,
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onMore,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: GlyphIcon(
                  HoboGlyphs.more,
                  size: 20,
                  color: context.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
      ],
    );
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SizedBox(width: double.infinity, child: row),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.glyph,
    required this.label,
    required this.semanticLabel,
    this.onPressed,
    this.color,
    this.filled = false,
    this.animateFill = false,
    this.compact = false,
  });

  final Glyph glyph;
  final String label;
  final String semanticLabel;
  final VoidCallback? onPressed;
  final Color? color;
  final bool filled;
  final bool animateFill;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? context.colorScheme.onSurfaceVariant;
    return Semantics(
      button: true,
      label: semanticLabel,
      onTap: onPressed,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onPressed,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          height: compact ? 32 : 40,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ActionGlyph(
                glyph: glyph,
                filled: filled,
                animateFill: animateFill,
                color: tint,
                size: compact ? 15.5 : 17,
              ),
              if (label.isNotEmpty) ...[
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption1.of(context).copyWith(
                      fontSize: 12,
                      color: tint,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionGlyph extends StatelessWidget {
  const _ActionGlyph({
    required this.glyph,
    required this.filled,
    required this.animateFill,
    required this.color,
    this.size = 17,
  });

  final Glyph glyph;
  final bool filled;
  final bool animateFill;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return IconTheme.merge(
      data: IconThemeData(color: color, size: size),
      child: !animateFill || context.disableAnimations
          ? GlyphIcon(glyph, fill: filled ? 1 : 0)
          : AnimatedGlyph(glyph: glyph, filled: filled),
    );
  }
}
