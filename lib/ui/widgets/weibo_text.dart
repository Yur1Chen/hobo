import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/html_text.dart';
import '../../data/image_disk_cache.dart';
import '../../data/repost_chain.dart';
import 'glyphs.dart';

/// 正文末尾的行内操作链接（例如 `… 查看全文`）：省略号沿用正文样式，
/// 链接文字用 linkColor 并复用正常的点击识别体系。
class WeiboTrailingAction {
  const WeiboTrailingAction({
    this.leading = '… ',
    required this.label,
    required this.onTap,
  });

  final String leading;
  final String label;
  final VoidCallback onTap;
}

/// 微博正文的富文本：链接可点，`<img>` 表情按行高内联成图片。
///
/// 支持两种入参：
/// - 默认构造传原始 [html]；
/// - [WeiboText.segments] 直接传已拆解好的 [List<WeiboSegment>]（供转发链节点复用）。
///
/// 开启 [pillViewImageLinks] 时，「查看图片 / 查看大图 / 查看原图」链接会渲染为
/// 紧凑内联胶囊，避免在转发链和正文中与普通蓝链混杂。
class WeiboText extends StatefulWidget {
  const WeiboText({
    super.key,
    required this.html,
    this.style,
    this.maxLines = 200,
    this.onLink,
    this.onLinkSegment,
    this.linkColor,
    this.textAlign = TextAlign.start,
    this.pillViewImageLinks = false,
    this.prefixSpans = const [],
    this.onOverflowChanged,
    this.trailingAction,
  }) : segments = null;

  const WeiboText.segments({
    super.key,
    required List<WeiboSegment> this.segments,
    this.style,
    this.maxLines = 200,
    this.onLink,
    this.onLinkSegment,
    this.linkColor,
    this.textAlign = TextAlign.start,
    this.pillViewImageLinks = true,
    this.prefixSpans = const [],
    this.onOverflowChanged,
    this.trailingAction,
  }) : html = '';

  final String html;
  final List<WeiboSegment>? segments;
  final TextStyle? style;
  final int maxLines;
  final ValueChanged<String>? onLink;

  /// 需要链接文字时用这个（「查看图片」要直接进看图页）；给了它就不再走 [onLink]。
  final void Function(String url, String text)? onLinkSegment;
  final Color? linkColor;
  final TextAlign textAlign;

  /// 将「查看图片」类链接渲染为内联图标胶囊。
  final bool pillViewImageLinks;

  /// 可选前置 span（例如转发链节点前的 `@作者` 加粗前缀，与正文无缝同行混排）。
  final List<InlineSpan> prefixSpans;

  /// 布局后文本是否超出 [maxLines]（仅传入时启用额外测量）。
  final ValueChanged<bool>? onOverflowChanged;

  /// 末尾行内操作链接；回调每次点击时现读当前 widget，避免闭包陈旧。
  final WeiboTrailingAction? trailingAction;

  @override
  State<WeiboText> createState() => _WeiboTextState();
}

class _WeiboTextState extends State<WeiboText> {
  @override
  void didUpdateWidget(covariant WeiboText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onOverflowChanged == null &&
        widget.onOverflowChanged != null) {
      _reportedOverflow = null;
    }
  }

  final List<TapGestureRecognizer> _recognizers = [];
  final GlobalKey _paragraphKey = GlobalKey();
  String? _builtHtml;
  List<WeiboSegment>? _builtSegments;
  TextStyle? _builtStyle;
  int? _builtMaxLines;
  Color? _builtLinkColor;
  bool? _builtTappable;
  bool? _builtPillViewImage;
  List<InlineSpan>? _builtPrefixSpans;
  bool? _builtHasTrailingAction;
  String? _builtTrailingLeading;
  String? _builtTrailingLabel;
  TextSpan? _span;
  bool? _reportedOverflow;
  double? _reportedWidth;
  String? _reportedHtml;
  int? _reportedMaxLines;
  List<WeiboSegment>? _reportedSegments;
  TextStyle? _reportedStyle;
  TextScaler? _reportedScaler;

  void _queueOverflowCheck(double? width) {
    if (widget.onOverflowChanged == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final render = _paragraphKey.currentContext?.findRenderObject();
      if (render is! RenderParagraph) return;
      final overflow = render.didExceedMaxLines;
      final scaler = MediaQuery.maybeTextScalerOf(context);
      if (_reportedOverflow == overflow &&
          _reportedWidth == width &&
          _reportedHtml == widget.html &&
          _reportedMaxLines == widget.maxLines &&
          identical(_reportedSegments, widget.segments) &&
          _reportedStyle == widget.style &&
          _reportedScaler == scaler) {
        return;
      }
      _reportedOverflow = overflow;
      _reportedWidth = width;
      _reportedHtml = widget.html;
      _reportedMaxLines = widget.maxLines;
      _reportedSegments = widget.segments;
      _reportedStyle = widget.style;
      _reportedScaler = scaler;
      widget.onOverflowChanged?.call(overflow);
    });
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  /// 识别器是缓存的，回调里现读 [widget]，避免拿到上一次 build 的闭包。
  void _handleLinkTap(String url, String text) {
    final segment = widget.onLinkSegment;
    if (segment != null) {
      segment(url, text);
      return;
    }
    widget.onLink?.call(url);
  }

  TextSpan _buildSpan(TextStyle style, Color linkColor) {
    final base = MediaQuery.textScalerOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final fontSize = style.fontSize ?? 15;
    final emojiSize = base.scale(fontSize) * 1.02;
    final emojiCacheWidth = (emojiSize * dpr).round().clamp(32, 128);
    final spans = <InlineSpan>[...widget.prefixSpans];
    final segments = widget.segments ?? parseWeiboHtml(widget.html);
    if (segments.isEmpty && spans.isEmpty && widget.trailingAction == null) {
      return TextSpan(text: '', style: style);
    }
    final tappable = widget.onLink != null || widget.onLinkSegment != null;

    for (final segment in segments) {
      switch (segment) {
        case WeiboTextSegment(:final text):
          spans.add(TextSpan(text: text));
        case WeiboLinkSegment(:final text, :final url):
          if (widget.pillViewImageLinks && isViewImageLink(text)) {
            spans.add(
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: _InlineViewImagePill(
                  label: text.trim(),
                  onTap: tappable ? () => _handleLinkTap(url, text) : null,
                ),
              ),
            );
            break;
          }
          TapGestureRecognizer? recognizer;
          if (tappable) {
            recognizer = TapGestureRecognizer()
              ..onTap = () => _handleLinkTap(url, text);
            _recognizers.add(recognizer);
          }
          spans.add(
            TextSpan(
              text: text,
              recognizer: recognizer,
              style: TextStyle(color: linkColor),
            ),
          );
        case WeiboEmojiSegment(:final alt, :final url):
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1),
                child: Image(
                  image: ResizeImage.resizeIfNeeded(
                    emojiCacheWidth,
                    null,
                    HoboNetworkImage(url),
                  ),
                  width: emojiSize,
                  height: emojiSize,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => Text(
                    alt,
                    style: TextStyle(fontSize: fontSize),
                  ),
                ),
              ),
            ),
          );
      }
    }
    final trailing = widget.trailingAction;
    if (trailing != null) {
      if (trailing.leading.isNotEmpty) {
        spans.add(TextSpan(text: trailing.leading));
      }
      final recognizer = TapGestureRecognizer()
        ..onTap = () => widget.trailingAction?.onTap();
      _recognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: trailing.label,
          recognizer: recognizer,
          style: TextStyle(color: linkColor),
        ),
      );
    }
    return TextSpan(children: spans, style: style);
  }

  @override
  Widget build(BuildContext context) {
    final baseStyle =
        widget.style ??
        AppTextStyle.body.of(context).copyWith(
          fontSize: 15,
          height: 1.58,
          color: context.colorScheme.onSurface,
        );
    final linkColor = widget.linkColor ?? context.colorScheme.primary;
    final tappable = widget.onLink != null || widget.onLinkSegment != null;
    final trailing = widget.trailingAction;
    final hasTrailing = trailing != null;
    final trailingLeading = trailing?.leading ?? '';
    final trailingLabel = trailing?.label ?? '';
    if (_span == null ||
        _builtHtml != widget.html ||
        !identical(_builtSegments, widget.segments) ||
        _builtStyle != baseStyle ||
        _builtMaxLines != widget.maxLines ||
        _builtLinkColor != linkColor ||
        _builtTappable != tappable ||
        _builtPillViewImage != widget.pillViewImageLinks ||
        !identical(_builtPrefixSpans, widget.prefixSpans) ||
        _builtHasTrailingAction != hasTrailing ||
        _builtTrailingLeading != trailingLeading ||
        _builtTrailingLabel != trailingLabel) {
      _disposeRecognizers();
      _span = _buildSpan(baseStyle, linkColor);
      _builtHtml = widget.html;
      _builtSegments = widget.segments;
      _builtStyle = baseStyle;
      _builtMaxLines = widget.maxLines;
      _builtLinkColor = linkColor;
      _builtTappable = tappable;
      _builtPillViewImage = widget.pillViewImageLinks;
      _builtPrefixSpans = widget.prefixSpans;
      _builtHasTrailingAction = hasTrailing;
      _builtTrailingLeading = trailingLeading;
      _builtTrailingLabel = trailingLabel;
    }
    final rich = Text.rich(
      _span!,
      key: _paragraphKey,
      maxLines: widget.maxLines,
      overflow: TextOverflow.ellipsis,
      textAlign: widget.textAlign,
      style: baseStyle,
    );
    if (widget.onOverflowChanged == null) return rich;
    return LayoutBuilder(
      builder: (context, constraints) {
        _queueOverflowCheck(
          constraints.hasBoundedWidth ? constraints.maxWidth : null,
        );
        return rich;
      },
    );
  }
}

/// 转发链与正文中的内联「查看图片」微缩胶囊。
class _InlineViewImagePill extends StatelessWidget {
  const _InlineViewImagePill({required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final pill = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: ShapeDecoration(
          color: scheme.primaryContainer.withValues(alpha: 0.65),
          shape: AppShape.full,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlyphIcon(
              HoboGlyphs.image,
              size: 12,
              color: scheme.onPrimaryContainer,
            ),
            const SizedBox(width: 3),
            Text(
              label,
              style: AppTextStyle.caption2.of(context).copyWith(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                height: 1.2,
                color: scheme.onPrimaryContainer,
              ),
            ),
          ],
        ),
      ),
    );
    if (onTap == null) return pill;
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: pill,
      ),
    );
  }
}
