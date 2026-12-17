import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/comment_content.dart';
import '../../data/font_scale.dart';
import '../../data/html_text.dart';
import '../../data/models.dart';
import '../../data/repost_chain.dart';
import '../font_tuning.dart';
import '../theme.dart';
import 'glyphs.dart';
import 'remote_image.dart';
import 'status_card.dart' show PicGrid;
import 'weibo_text.dart';

/// 一条评论：通栏紧凑流排版（去卡片化）。
///
/// 左侧固定 30px 头像，右侧垂直对齐：顶部「昵称 + 身份标 + 右上角点赞」，
/// 中间正文与配图，下方单行「时间 · 属地 · 回复」，楼中楼改用 2px 左侧细竖线，
/// 彻底去掉“一条评论一张大圆角卡 + 重灰子回复盒”的视觉嵌套。
class CommentTile extends StatelessWidget {
  const CommentTile({
    super.key,
    required this.comment,
    this.authorId = '',
    this.floor,
    this.onReply,
    this.onLike,
    this.onUser,
    this.onLink,
    this.onOpenImage,
    this.onLongPressImage,
    this.onOpenReplies,
    this.onLongPress,
    this.nested = false,
    this.showReplies = true,
    this.showDivider = false,
    this.horizontalPadding = 16,
  });

  final Comment comment;

  /// 微博作者 uid：用来在评论和回复上打「博主」标。
  final String authorId;

  /// 楼层号（保留参数兼容，紧凑流默认隐藏以减少元数据噪音）。
  final int? floor;

  final VoidCallback? onReply;
  final VoidCallback? onLike;
  final ValueChanged<User>? onUser;
  final ValueChanged<String>? onLink;

  /// 点评论配图；长按出「看原图 / 存到相册」。
  final void Function(List<Pic> pics, int index)? onOpenImage;
  final void Function(List<Pic> pics, int index)? onLongPressImage;
  final VoidCallback? onOpenReplies;
  final VoidCallback? onLongPress;
  final bool nested;

  /// 一级评论是否内联楼中楼预览 /「共 N 条回复」入口。
  final bool showReplies;

  /// 是否在顶部画一条与正文左缘对齐（56px 缩进）的细分隔线。
  final bool showDivider;

  /// 左右内边距，默认 16px。
  final double horizontalPadding;

  bool get _isAuthor => authorId.isNotEmpty && comment.user?.id == authorId;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final avatarSize = nested ? 28.0 : 30.0;
    final dividerIndent = horizontalPadding + avatarSize + 10;
    final meta = _metaText();
    final replyTotal = comment.replyCount > 0
        ? comment.replyCount
        : comment.replies.length;

    final bodyStyle = context.tuneText(
      AppTextStyle.subheadline,
      nested ? FontCategory.subcomment : FontCategory.comment,
      fontSize: nested ? 14 : 14.5,
      height: 1.54,
      color: scheme.onSurface,
    );

    final row = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: onLongPress == null
          ? null
          : () {
              Feedback.forLongPress(context);
              onLongPress!();
            },
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          horizontalPadding,
          nested ? 10 : 12,
          horizontalPadding,
          nested ? 10 : 11,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: _avatar(context, size: avatarSize),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: _nameRow(context)),
                      const SizedBox(width: 8),
                      _CompactLikeButton(
                        likes: comment.likes,
                        liked: comment.liked,
                        onTap: onLike,
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  _content(context, bodyStyle: bodyStyle),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      if (meta.isNotEmpty)
                        Flexible(
                          child: Text(
                            meta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption1.of(context).copyWith(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant.withValues(
                                alpha: 0.78,
                              ),
                            ),
                          ),
                        ),
                      if (onReply != null) ...[
                        if (meta.isNotEmpty) const SizedBox(width: 12),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onReply,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 2,
                              vertical: 2,
                            ),
                            child: Text(
                              '回复',
                              style: AppTextStyle.caption1.of(context).copyWith(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (showReplies &&
                      !nested &&
                      (replyTotal > 0 || comment.replies.isNotEmpty)) ...[
                    const SizedBox(height: 7),
                    _SubReplyRail(
                      replies: comment.replies,
                      total: replyTotal,
                      authorId: authorId,
                      onOpenImage: onOpenImage,
                      onLongPressImage: onLongPressImage,
                      onOpenReplies: onOpenReplies,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );

    if (!showDivider) return row;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(
            left: dividerIndent,
            right: horizontalPadding,
          ),
          child: ColoredBox(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
            child: const SizedBox(height: 0.6),
          ),
        ),
        row,
      ],
    );
  }

  Widget _avatar(BuildContext context, {required double size}) {
    final user = comment.user;
    final url = user?.avatar ?? '';
    final Widget avatar = url.isEmpty
        ? Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: ShapeDecoration(
              color: context.colorScheme.surfaceContainerHighest,
              shape: AppShape.full,
            ),
            child: Text(
              user != null && user.name.isNotEmpty
                  ? user.name.substring(0, 1)
                  : '评',
              style: TextStyle(
                fontSize: size * 0.42,
                fontWeight: FontWeight.w600,
                color: context.colorScheme.onSurfaceVariant,
              ),
            ),
          )
        : Avatar(url: url, size: size);
    if (user == null) return avatar;
    return GestureDetector(onTap: () => onUser?.call(user), child: avatar);
  }

  Widget _nameRow(BuildContext context) {
    final scheme = context.colorScheme;
    final user = comment.user;
    final style = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.author,
      emphasized: true,
      fontSize: nested ? 12.5 : 13,
      color: scheme.onSurfaceVariant,
    );
    return GestureDetector(
      onTap: user == null ? null : () => onUser?.call(user),
      behavior: HitTestBehavior.opaque,
      child: Row(
        children: [
          Flexible(
            child: Text(
              user?.name.isNotEmpty == true ? user!.name : '评论',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          if (_isAuthor) ...[
            const SizedBox(width: 5),
            const _AuthorBadge(),
          ],
        ],
      ),
    );
  }

  Widget _content(BuildContext context, {required TextStyle bodyStyle}) {
    final scheme = context.colorScheme;
    final linkColor = scheme.primary.withValues(alpha: 0.84);
    final parsed = parseCommentContent(comment);
    final children = <Widget>[];
    if (parsed.hasLead) {
      children.add(
        WeiboText.segments(
          segments: parsed.leadSegments,
          style: bodyStyle,
          linkColor: linkColor,
          onLink: onLink,
          maxLines: 40,
          pillViewImageLinks: false,
        ),
      );
    }
    if (parsed.hasPics) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 8));
      children.add(
        PicGrid(
          pics: comment.pics,
          heroScope: comment.id.isNotEmpty ? 'c:${comment.id}' : null,
          onOpen: onOpenImage,
          onLongPress: onLongPressImage,
          hero: comment.id.isNotEmpty,
          maxWidthFactor: nested ? 0.6 : 0.78,
        ),
      );
    }
    if (parsed.hasQuote) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 8));
      children.add(
        _QuotedCommentBlock(
          hops: parsed.quotedHops,
          initiallyExpanded: !parsed.hasLead,
          bodyStyle: bodyStyle,
          linkColor: linkColor,
          onLink: onLink,
        ),
      );
    }
    if (!nested && comment.reply != null) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 6));
      children.add(
        WeiboText(
          html: _replyHtml(comment.reply!),
          maxLines: 3,
          onLink: onLink,
          style: context.tuneText(
            AppTextStyle.footnote,
            FontCategory.subcomment,
            fontSize: 12.5,
            height: 1.44,
            color: scheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  String _replyHtml(Comment reply) {
    final user = reply.user;
    final name = user?.name ?? '';
    final target = user != null && user.id.isNotEmpty
        ? '<a href="/u/${user.id}">@$name</a>'
        : (name.isNotEmpty ? '<a href="/n/$name">@$name</a>' : '');
    final body = reply.textHtml.isNotEmpty ? reply.textHtml : reply.plainText;
    return target.isEmpty ? body : '回复 $target：$body';
  }

  String _metaText() {
    final parts = <String>[
      if (comment.createdAt.isNotEmpty) formatWeiboTime(comment.createdAt),
      if (comment.region.isNotEmpty) comment.region,
      if (comment.region.isEmpty && comment.source.isNotEmpty) comment.source,
    ];
    return parts.where((part) => part.isNotEmpty).join(' · ');
  }
}

/// 数字展示：万/亿 这种短写法，避免长数字把按钮撑开。
String formatCountOf(int value) {
  if (value < 10000) return '$value';
  final wan = value / 10000;
  final text = wan >= 1000 ? wan.toStringAsFixed(0) : wan.toStringAsFixed(1);
  return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text}万';
}

/// 保留旧工具函数导出以兼容其它页面的引用。
Color neutralBlockFill(ColorScheme scheme, {Color? behind}) {
  final base = behind ?? scheme.surface;
  return Color.alphaBlend(
    scheme.brightness == Brightness.dark
        ? const Color(0x1FFFFFFF)
        : const Color(0x1A000000),
    base,
  );
}

/// 保留旧工具函数导出以兼容其它页面的引用。
OutlinedBorder replyCardShape(ColorScheme scheme) => AppShape.all(AppCorner.md)
    .copyWith(
      side: BorderSide(
        color: scheme.primary.withValues(alpha: 0.45),
        width: 1.1,
      ),
    );

/// 昵称行右上角的紧凑点赞按钮：小图标 + 弱色数字，0 计数不占位。
class _CompactLikeButton extends StatelessWidget {
  const _CompactLikeButton({
    required this.likes,
    required this.liked,
    this.onTap,
  });

  final int likes;
  final bool liked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final color = liked
        ? context.like
        : scheme.onSurfaceVariant.withValues(alpha: 0.78);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconTheme.merge(
              data: IconThemeData(size: 14, color: color),
              child: context.disableAnimations
                  ? GlyphIcon(HoboGlyphs.like, fill: liked ? 1 : 0)
                  : AnimatedGlyph(glyph: HoboGlyphs.like, filled: liked),
            ),
            if (likes > 0) ...[
              const SizedBox(width: 4),
              Text(
                formatCountOf(likes),
                maxLines: 1,
                style: AppTextStyle.caption1.of(context).copyWith(
                  fontSize: 12,
                  color: color,
                  fontWeight: liked ? FontWeight.w600 : FontWeight.w400,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 楼中楼预览：去掉重灰圆角盒子，改为 2px 左侧细竖线紧凑列表。
class _SubReplyRail extends StatelessWidget {
  const _SubReplyRail({
    required this.replies,
    required this.total,
    required this.authorId,
    this.onOpenImage,
    this.onLongPressImage,
    this.onOpenReplies,
  });

  final List<Comment> replies;
  final int total;
  final String authorId;
  final void Function(List<Pic> pics, int index)? onOpenImage;
  final void Function(List<Pic> pics, int index)? onLongPressImage;
  final VoidCallback? onOpenReplies;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final accent = scheme.primary.withValues(alpha: 0.88);
    final shown = replies.take(3).toList();
    final previews = [for (final reply in shown) commentPreviewContent(reply)];
    final bodyStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.subcomment,
      fontSize: 13,
      height: 1.48,
      color: scheme.onSurfaceVariant,
    );
    final nameStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.author,
      emphasized: false,
      fontSize: 13,
      height: 1.48,
      color: accent,
    ).copyWith(fontWeight: FontWeight.w500);
    final tagStyle = bodyStyle.copyWith(
      fontSize: 11.5,
      fontWeight: FontWeight.w600,
      color: scheme.primary.withValues(alpha: 0.78),
    );

    final rail = Container(
      width: double.infinity,
      padding: const EdgeInsets.only(left: 10),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.72),
            width: 2,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0) const SizedBox(height: 4),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: shown[i].user?.name ?? '',
                    style: nameStyle,
                  ),
                  if (authorId.isNotEmpty && shown[i].user?.id == authorId)
                    TextSpan(
                      text: ' 博主',
                      style: nameStyle.copyWith(
                        fontSize: (nameStyle.fontSize ?? 13) * 0.84,
                      ),
                    ),
                  if (shown[i].reply?.user?.name.isNotEmpty == true)
                    TextSpan(
                      text: ' 回复 ${shown[i].reply!.user!.name}',
                      style: bodyStyle,
                    ),
                  TextSpan(text: '：', style: bodyStyle),
                  ..._replyPreviewSpans(
                    shown[i],
                    previews[i],
                    tagStyle,
                    bodyStyle,
                  ),
                ],
              ),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (total > shown.length || shown.isEmpty) ...[
            if (shown.isNotEmpty) const SizedBox(height: 4),
            Text(
              shown.isEmpty ? '共 $total 条回复' : '共 $total 条回复',
              style: AppTextStyle.caption1.of(context).copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: accent,
              ),
            ),
          ],
        ],
      ),
    );

    if (onOpenReplies == null) return rail;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onOpenReplies,
      child: rail,
    );
  }

  List<InlineSpan> _replyPreviewSpans(
    Comment reply,
    CommentPreviewContent preview,
    TextStyle tagStyle,
    TextStyle bodyStyle,
  ) {
    final spans = <InlineSpan>[];
    final imagePics = <Pic>[];
    final bodySpans = _previewBodySpans(
      preview,
      bodyStyle,
      imagePics: preview.hasPics ? null : imagePics,
    );
    final leading = <InlineSpan>[];
    if (preview.hasPics) {
      final tag = Text('[图片]', style: tagStyle);
      final hasPics = reply.pics.isNotEmpty;
      final canOpen = onOpenImage != null && hasPics;
      final canLongPress = onLongPressImage != null && hasPics;
      leading.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: canOpen || canLongPress
              ? GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: canOpen ? () => onOpenImage!(reply.pics, 0) : null,
                  onLongPress: canLongPress
                      ? () => onLongPressImage!(reply.pics, 0)
                      : null,
                  child: tag,
                )
              : tag,
        ),
      );
    } else if (imagePics.isNotEmpty) {
      // 图片链接胶囊提前到正文前，长回复被截成 3 行时依然可见可点。
      final onOpen = onOpenImage;
      final onLong = onLongPressImage;
      leading.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: InlineViewImagePill(
            label: '查看图片',
            onTap: onOpen == null ? null : () => onOpen(imagePics, 0),
            onLongPress: onLong == null ? null : () => onLong(imagePics, 0),
          ),
        ),
      );
    }
    if (preview.hasQuote) {
      leading.add(
        TextSpan(text: '[引用 ${preview.quoteCount}]', style: tagStyle),
      );
    }
    for (var i = 0; i < leading.length; i++) {
      if (i > 0) spans.add(TextSpan(text: ' ', style: tagStyle));
      spans.add(leading[i]);
    }
    if (leading.isNotEmpty && bodySpans.isNotEmpty) {
      spans.add(TextSpan(text: ' ', style: bodyStyle));
    }
    spans.addAll(bodySpans);
    if (bodySpans.isEmpty && leading.isEmpty) {
      spans.add(TextSpan(text: '（无正文）', style: bodyStyle));
    }
    return spans;
  }

  List<InlineSpan> _previewBodySpans(
    CommentPreviewContent preview,
    TextStyle bodyStyle, {
    List<Pic>? imagePics,
  }) {
    final spans = <InlineSpan>[];
    final seenImages = <String>{};
    for (final segment in preview.segments) {
      switch (segment) {
        case WeiboTextSegment(:final text):
          if (text.isNotEmpty) {
            spans.add(TextSpan(text: text, style: bodyStyle));
          }
        case WeiboEmojiSegment(:final alt):
          spans.add(TextSpan(text: alt, style: bodyStyle));
        case WeiboLinkSegment():
          final pic = imagePics == null ? null : commentImageLinkPic(segment);
          if (pic != null) {
            final key = pic.large.isNotEmpty ? pic.large : pic.thumb;
            if (seenImages.add(key)) imagePics!.add(pic);
          } else {
            spans.add(TextSpan(text: segment.text, style: bodyStyle));
          }
      }
    }
    return spans;
  }
}

/// 评论正文里的 `//@` 引用链：默认折叠成一行摘要，点摘要行展开/收起。
///
/// 只由摘要行响应折叠，展开后的引用正文与作者链接不会误触发收起。
class _QuotedCommentBlock extends StatefulWidget {
  const _QuotedCommentBlock({
    required this.hops,
    required this.initiallyExpanded,
    required this.bodyStyle,
    required this.linkColor,
    required this.onLink,
  });

  final List<RepostHop> hops;
  final bool initiallyExpanded;
  final TextStyle bodyStyle;
  final Color linkColor;
  final ValueChanged<String>? onLink;

  @override
  State<_QuotedCommentBlock> createState() => _QuotedCommentBlockState();
}

class _QuotedCommentBlockState extends State<_QuotedCommentBlock> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  void didUpdateWidget(covariant _QuotedCommentBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initiallyExpanded != widget.initiallyExpanded ||
        !_sameHops(oldWidget.hops, widget.hops)) {
      _expanded = widget.initiallyExpanded;
    }
  }

  bool _sameHops(List<RepostHop> a, List<RepostHop> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].author != b[i].author ||
          a[i].authorUrl != b[i].authorUrl ||
          !_sameSegments(a[i].segments, b[i].segments)) {
        return false;
      }
    }
    return true;
  }

  bool _sameSegments(List<WeiboSegment> a, List<WeiboSegment> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final left = a[i];
      final right = b[i];
      if (left is WeiboTextSegment && right is WeiboTextSegment) {
        if (left.text != right.text) return false;
      } else if (left is WeiboLinkSegment && right is WeiboLinkSegment) {
        if (left.text != right.text || left.url != right.url) return false;
      } else if (left is WeiboEmojiSegment && right is WeiboEmojiSegment) {
        if (left.alt != right.alt || left.url != right.url) return false;
      } else {
        return false;
      }
    }
    return true;
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final quoteStyle = widget.bodyStyle.copyWith(
      fontSize: (widget.bodyStyle.fontSize ?? 14) * 0.92,
      height: 1.5,
      color: scheme.onSurfaceVariant.withValues(alpha: 0.88),
    );
    final summary = quotedHopsSummary(widget.hops);
    return Container(
      padding: const EdgeInsets.only(left: 10),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.72),
            width: 2,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            button: true,
            excludeSemantics: true,
            label: '${_expanded ? '收起引用评论' : '展开引用评论'}：$summary',
            onTap: _toggle,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggle,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        summary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption1.of(context).copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: scheme.onSurfaceVariant.withValues(
                            alpha: 0.82,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    RotatedBox(
                      quarterTurns: _expanded ? 2 : 0,
                      child: GlyphIcon(
                        Glyphs.chevronDown,
                        size: 14,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.68),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_expanded)
            ...[
              for (var i = 0; i < widget.hops.length; i++) ...[
                if (i > 0) const SizedBox(height: 4),
                _QuotedHopView(
                  hop: widget.hops[i],
                  style: quoteStyle,
                  linkColor: widget.linkColor,
                  onLink: widget.onLink,
                ),
              ],
            ],
        ],
      ),
    );
  }
}

/// 引用链里的单层评论：`@作者：正文`，作者名可点进主页/链接。
class _QuotedHopView extends StatefulWidget {
  const _QuotedHopView({
    required this.hop,
    required this.style,
    required this.linkColor,
    required this.onLink,
  });

  final RepostHop hop;
  final TextStyle style;
  final Color linkColor;
  final ValueChanged<String>? onLink;

  @override
  State<_QuotedHopView> createState() => _QuotedHopViewState();
}

class _QuotedHopViewState extends State<_QuotedHopView> {
  TapGestureRecognizer? _authorRecognizer;

  @override
  void dispose() {
    _authorRecognizer?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final hop = widget.hop;
    final author = hopAuthorLabel(hop);
    final url = hop.authorUrl?.trim() ?? '';
    final linkable =
        author.isNotEmpty && url.isNotEmpty && widget.onLink != null;
    if (linkable) {
      final recognizer = _authorRecognizer ??= TapGestureRecognizer();
      recognizer.onTap = () => widget.onLink?.call(url);
    }
    final prefixSpans = <InlineSpan>[];
    if (author.isNotEmpty) {
      prefixSpans.add(
        TextSpan(
          text: '$author：',
          recognizer: linkable ? _authorRecognizer : null,
          style: TextStyle(
            color: linkable
                ? scheme.primary.withValues(alpha: 0.85)
                : scheme.onSurfaceVariant,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
    }
    if (hop.segments.isEmpty) {
      prefixSpans.add(const TextSpan(text: '（无正文）'));
    }
    return WeiboText.segments(
      segments: hop.segments,
      prefixSpans: prefixSpans,
      style: widget.style,
      linkColor: widget.linkColor,
      onLink: widget.onLink,
      maxLines: 6,
      pillViewImageLinks: false,
    );
  }
}

class _AuthorBadge extends StatelessWidget {
  const _AuthorBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: ShapeDecoration(
        color: context.colorScheme.primary.withValues(alpha: 0.14),
        shape: AppShape.xs,
      ),
      child: Text(
        '博主',
        style: AppTextStyle.caption2.of(context).copyWith(
          fontSize: 9.5,
          height: 1.1,
          fontWeight: FontWeight.w600,
          color: context.colorScheme.primary,
        ),
      ),
    );
  }
}
