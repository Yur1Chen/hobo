import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/font_scale.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../font_tuning.dart';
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
    this.style = CommentStyle.card,
    this.spacing = 1,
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

  /// 保留样式枚举参数以兼容设置页与既有调用点；当前统一走通栏紧凑流。
  final CommentStyle style;

  /// 评论区松紧（设置里的「行距与留白」，1.0 为默认）。
  final double spacing;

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
          (nested ? 10 : 12) * spacing,
          horizontalPadding,
          (nested ? 10 : 11) * spacing,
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
                  SizedBox(height: 3 * spacing),
                  _content(context, bodyStyle: bodyStyle),
                  SizedBox(height: 5 * spacing),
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
                    SizedBox(height: 7 * spacing),
                    _SubReplyRail(
                      replies: comment.replies,
                      total: replyTotal,
                      authorId: authorId,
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
          if (user?.verified == true) ...[
            const SizedBox(width: 4),
            const VerifiedBadge(size: 12),
          ],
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WeiboText(
          html: comment.textHtml,
          style: bodyStyle,
          linkColor: scheme.primary.withValues(alpha: 0.84),
          onLink: onLink,
          maxLines: 40,
        ),
        if (comment.pics.isNotEmpty) ...[
          const SizedBox(height: 8),
          PicGrid(
            pics: comment.pics,
            heroScope: comment.id.isNotEmpty ? 'c:${comment.id}' : null,
            onOpen: onOpenImage,
            onLongPress: onLongPressImage,
            hero: comment.id.isNotEmpty,
            maxWidthFactor: nested ? 0.6 : 0.78,
          ),
        ],
        if (!nested && comment.reply != null) ...[
          const SizedBox(height: 6),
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
        ],
      ],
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
        ? scheme.error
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
    this.onOpenReplies,
  });

  final List<Comment> replies;
  final int total;
  final String authorId;
  final VoidCallback? onOpenReplies;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final accent = scheme.primary.withValues(alpha: 0.88);
    final shown = replies.take(3).toList();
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
                  TextSpan(text: shown[i].plainText, style: bodyStyle),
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
