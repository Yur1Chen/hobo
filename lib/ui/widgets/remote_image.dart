import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/image_aspect_cache.dart';
import '../../data/image_disk_cache.dart';
import '../../data/repo.dart';

/// 离屏导出卡片时的渲染作用域：让子树里的 [RemoteImage] / 媒体块自动切到高清晰度重采样，
/// 并放宽下采样宽度上限，避免导出卡片上的头像与配图发糊。
class CardSnapshotScope extends InheritedWidget {
  const CardSnapshotScope({
    super.key,
    required this.pixelRatio,
    required super.child,
  });

  final double pixelRatio;

  static CardSnapshotScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CardSnapshotScope>();

  static bool isSnapshot(BuildContext context) => maybeOf(context) != null;

  @override
  bool updateShouldNotify(CardSnapshotScope oldWidget) =>
      pixelRatio != oldWidget.pixelRatio;
}

/// 微博的图片。附件域名（`attachment.api.weibo.com`）不带 cookie 直接 403，
/// 所以给微博域名挂上当前会话的 cookie 与 UA。
class RemoteImage extends StatelessWidget {
  const RemoteImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.radius = 0,
    this.placeholderColor,
    this.filterQuality = FilterQuality.low,
    this.maxCacheWidth = 1080,
  });

  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final AlignmentGeometry alignment;
  final double radius;
  final Color? placeholderColor;
  final FilterQuality filterQuality;

  /// 解码宽度上限（物理像素）；超长图可传更小的值防止单张纹理打爆内存缓存。
  final int maxCacheWidth;

  Map<String, String>? _headers(BuildContext context) {
    final uri = Uri.tryParse(url);
    final host = uri?.host.toLowerCase() ?? '';
    if (host.isEmpty) return null;
    if (!(host == 'weibo.com' || host.endsWith('.weibo.com'))) return null;
    final cookie = context.read<Repo>().cookie();
    if (cookie == null || cookie.isEmpty) return null;
    return {'Cookie': cookie, 'User-Agent': 'Mozilla/5.0'};
  }

  @override
  Widget build(BuildContext context) {
    final placeholder = placeholderColor ??
        context.surfaceLevel.next.colorOf(context.colorScheme);
    final snapshotScope = CardSnapshotScope.maybeOf(context);
    final isSnapshot = snapshotScope != null;
    // 按实际显示尺寸解码：微博原图动辄几千像素，列表里全尺寸解码会把
    // 模拟器/低端机的显存吃光。导出卡片快照时按目标高清倍率放宽上限并启用高质量重采样。
    final screenDpr = MediaQuery.devicePixelRatioOf(context);
    final effectiveDpr = isSnapshot && snapshotScope.pixelRatio > screenDpr
        ? snapshotScope.pixelRatio
        : screenDpr;
    final effectiveMaxCache = isSnapshot
        ? (maxCacheWidth < 2048 ? 2048 : maxCacheWidth)
        : maxCacheWidth;
    final cacheWidth = width == null || !width!.isFinite
        ? null
        : isSnapshot
        ? (width! * effectiveDpr * 1.25)
              .round()
              .clamp(256, effectiveMaxCache)
        : (width! * effectiveDpr).round().clamp(64, effectiveMaxCache);
    final effectiveFilterQuality =
        isSnapshot ? FilterQuality.high : filterQuality;
    Widget image;
    if (url.isEmpty) {
      image = _placeholder(placeholder);
    } else {
      final provider = ResizeImage.resizeIfNeeded(
        cacheWidth,
        null,
        HoboNetworkImage(url, headers: _headers(context)),
      );
      image = Image(
        image: provider,
        width: width,
        height: height,
        fit: fit,
        alignment: alignment,
        filterQuality: effectiveFilterQuality,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) {
            _rememberAspect(url, child);
            return child;
          }
          return _placeholder(placeholder);
        },
        errorBuilder: (context, error, stack) => _placeholder(
          placeholder,
          child: Center(
            child: GlyphIcon(
              // 头像只有几十像素，图标跟着缩，别顶满整块。
              Glyphs.eyeOff,
              size: (width == null ? 20.0 : width! * 0.5).clamp(12.0, 20.0),
              color: context.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    if (radius <= 0) return image;
    if (width != null &&
        height != null &&
        width == height &&
        radius >= width! / 2) {
      return ClipOval(child: image);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: image,
    );
  }

  /// `Image` 的 `frameBuilder` 会把 RawImage 包在 Semantics 里，剥开后记录自然比例。
  static void _rememberAspect(String url, Widget child) {
    Widget? current = child;
    while (current != null) {
      if (current is RawImage) {
        final image = current.image;
        if (image != null) {
          ImageAspectCache.remember(url, image.width, image.height);
        }
        return;
      }
      if (current is Semantics) {
        current = current.child;
        continue;
      }
      return;
    }
  }

  /// 占位与失败态也要占住同样的地方。
  ///
  /// 只铺底色的 `ColoredBox` 在松约束下会缩成 0×0，图片解码完那一帧又变成目标尺寸：
  /// 评论区、私信里的头像就是这么「抽搐」一下的。给了宽高就按宽高撑住。
  Widget _placeholder(Color color, {Widget? child}) {
    final box = ColoredBox(color: color, child: child);
    if (width == null && height == null) return box;
    return SizedBox(width: width, height: height, child: box);
  }
}

/// 圆形头像，带一个同色占位。
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.url, this.size = 40, this.onTap});

  final String url;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final image = RemoteImage(
      url: url,
      width: size,
      height: size,
      radius: size / 2,
      placeholderColor: context.colorScheme.surfaceContainerHighest,
    );
    if (onTap == null) return image;
    return GestureDetector(onTap: onTap, child: image);
  }
}
