import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/card_sharer.dart';
import '../../data/media_saver.dart';
import '../../data/models.dart';
import 'common.dart';
import 'remote_image.dart';
import 'status_card.dart';

/// 根据卡片逻辑尺寸与设备像素比计算高清且安全的截图倍率：
/// - 默认保底 3.5x（至多 4.0x），让导出卡片的文字与配图在主流高分屏与社交软件二次压缩后仍保持锐利；
/// - 超长卡片按单边像素上限（默认 8192px）与总像素预算（默认 8MP）自动降档，防止超出 GPU 纹理上限或 OOM。
double computeCardCapturePixelRatio(
  double logicalHeight,
  double devicePixelRatio, {
  double logicalWidth = 380.0,
  double targetPixelRatio = 3.5,
  double maxPixelRatio = 4.0,
  double maxOutputPixels = 8192.0,
  double maxTotalPixels = 8000000.0,
  double minPixelRatio = 0.25,
}) {
  final raw = (devicePixelRatio.isFinite && devicePixelRatio > 0)
      ? devicePixelRatio
      : targetPixelRatio;
  var ratio = (raw < targetPixelRatio ? targetPixelRatio : raw)
      .clamp(1.0, maxPixelRatio)
      .toDouble();
  if (logicalHeight > 0 &&
      logicalHeight.isFinite &&
      logicalHeight * ratio > maxOutputPixels) {
    ratio = (maxOutputPixels / logicalHeight)
        .clamp(minPixelRatio, ratio)
        .toDouble();
  }
  if (logicalWidth > 0 &&
      logicalWidth.isFinite &&
      logicalWidth * ratio > maxOutputPixels) {
    ratio = (maxOutputPixels / logicalWidth)
        .clamp(minPixelRatio, ratio)
        .toDouble();
  }
  if (logicalWidth > 0 &&
      logicalHeight > 0 &&
      logicalWidth.isFinite &&
      logicalHeight.isFinite &&
      logicalWidth * logicalHeight * ratio * ratio > maxTotalPixels) {
    final byArea = math.sqrt(maxTotalPixels / (logicalWidth * logicalHeight));
    ratio = byArea.clamp(minPixelRatio, ratio).toDouble();
  }
  return ratio;
}

Future<void> _nextFrame() {
  final completer = Completer<void>();
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!completer.isCompleted) completer.complete();
  });
  WidgetsBinding.instance.ensureVisualUpdate();
  return completer.future.timeout(
    const Duration(seconds: 3),
    onTimeout: () => throw TimeoutException('等待界面绘制超时'),
  );
}

/// 仅对尚未同步解码完成的图片触发预加载；若全部已在首帧同步命中内存缓存，返回 false 以跳过多余帧等待。
Future<bool> _precacheImagesInBoundary(GlobalKey boundaryKey) async {
  final root = boundaryKey.currentContext;
  if (root == null) return false;
  final pending = <Future<void>>[];

  bool hasLoadedRawImage(Element element) {
    var loaded = false;
    void scan(Element child) {
      if (loaded) return;
      final widget = child.widget;
      if (widget is RawImage && widget.image != null) {
        loaded = true;
        return;
      }
      child.visitChildElements(scan);
    }

    element.visitChildElements(scan);
    return loaded;
  }

  void collect(Element element) {
    final widget = element.widget;
    if (widget is Image) {
      if (!hasLoadedRawImage(element)) {
        pending.add(
          precacheImage(widget.image, element, onError: (_, _) {}),
        );
      }
      return;
    }
    element.visitChildElements(collect);
  }

  root.visitChildElements(collect);
  if (pending.isEmpty) return false;
  try {
    await Future.wait(pending).timeout(
      const Duration(seconds: 4),
      onTimeout: () => const <void>[],
    );
  } on Object {
    // 单张图片预加载失败不应阻断整张卡片截图，交给 Image 的 errorBuilder 占位。
  }
  return true;
}

class _CapturedCard {
  const _CapturedCard({
    required this.image,
    required this.rgba,
    required this.width,
    required this.height,
  });

  final ui.Image image;
  final Uint8List rgba;
  final int width;
  final int height;

  Future<Uint8List> toPng() async {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) throw StateError('卡片渲染失败');
    return byteData.buffer.asUint8List();
  }

  void dispose() => image.dispose();
}

Future<ui.Image> _captureBoundaryImage(
  RenderRepaintBoundary boundary,
  double dpr,
) async {
  final size = boundary.size;
  final ratio = computeCardCapturePixelRatio(
    size.height,
    dpr,
    logicalWidth: size.width,
  );
  try {
    return await boundary.toImage(pixelRatio: ratio);
  } on Object {
    // 个别老旧 GPU 纹理上限为 4096px 时自动降档兜底重试一次。
    final fallbackRatio = computeCardCapturePixelRatio(
      size.height,
      dpr,
      logicalWidth: size.width,
      maxPixelRatio: 3.0,
      maxOutputPixels: 4096.0,
      maxTotalPixels: 4000000.0,
    );
    if (fallbackRatio >= ratio - 1e-4) rethrow;
    return boundary.toImage(pixelRatio: fallbackRatio);
  }
}

Future<_CapturedCard> _captureStatusCard(
  BuildContext context,
  Status status, {
  double? cardWidth,
}) async {
  final overlay = Overlay.of(context, rootOverlay: true);
  final mq = MediaQuery.of(context);
  final dpr = mq.devicePixelRatio;
  final resolvedCardWidth =
      (cardWidth != null && cardWidth.isFinite && cardWidth > 0)
      ? cardWidth
      : mq.size.width.clamp(320.0, 420.0).toDouble();
  final boundaryKey = GlobalKey();
  final ratioNotifier = ValueNotifier<double>(1.0);

  // 统一信息流与详情页导出样式：无灰色外衬底，贴边纯净卡片 + 永久精确时间头 + 右上角矢量标识。
  final entry = OverlayEntry(
    builder: (overlayContext) {
      return ValueListenableBuilder<double>(
        valueListenable: ratioNotifier,
        builder: (_, renderRatio, _) {
          return Positioned(
            left: -10000,
            top: 0,
            width: resolvedCardWidth,
            child: IgnorePointer(
              child: MediaQuery(
                data: mq.copyWith(devicePixelRatio: renderRatio),
                child: HeroMode(
                  enabled: false,
                  child: CardSnapshotScope(
                    pixelRatio: renderRatio,
                    child: SurfaceScope(
                      level: SurfaceLevel.page,
                      child: RepaintBoundary(
                        key: boundaryKey,
                        child: StatusCard(
                          status: status,
                          showActions: false,
                          detail: true,
                          frameless: true,
                          snapshot: true,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );

  overlay.insert(entry);
  try {
    await _nextFrame();
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null || !boundary.hasSize) {
      throw StateError('卡片渲染失败');
    }
    // 首帧只负责测量卡片逻辑尺寸；确认实际截图倍率后再重绘并按该倍率预加载配图，
    // 避免超长卡片仍按 3.5~4x 解码配图而白耗显存。
    final targetRatio = computeCardCapturePixelRatio(
      boundary.size.height,
      dpr,
      logicalWidth: boundary.size.width,
    );
    if ((ratioNotifier.value - targetRatio).abs() > 1e-4) {
      ratioNotifier.value = targetRatio;
      await _nextFrame();
    }
    final loadedAsync = await _precacheImagesInBoundary(boundaryKey);
    if (loadedAsync) {
      await _nextFrame();
    }
    for (var i = 0; i < 3 && boundary.debugNeedsPaint; i++) {
      await _nextFrame();
    }

    final ui.Image image = await _captureBoundaryImage(boundary, dpr);
    try {
      if (image.width <= 0 || image.height <= 0) {
        throw StateError('卡片渲染尺寸无效');
      }
      // 直接读取未压缩 RGBA8888 像素，避开 Dart/Skia 慢速 CPU PNG 压缩；
      // 交由原生层 JPEG 编码，避免在 Dart 侧做 PNG 压缩。
      final rawData = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (rawData == null) throw StateError('卡片渲染失败');
      return _CapturedCard(
        image: image,
        rgba: rawData.buffer.asUint8List(
          rawData.offsetInBytes,
          rawData.lengthInBytes,
        ),
        width: image.width,
        height: image.height,
      );
    } catch (_) {
      image.dispose();
      rethrow;
    }
  } finally {
    entry.remove();
    entry.dispose();
    ratioNotifier.dispose();
  }
}

/// 将微博卡片按当前主题与字号离屏渲染为纯净高清 PNG 字节（无灰色外衬底、无底部操作栏）。
///
/// 导出卡片统一采用完整元数据头部与展开排版，不再区分信息流折叠态。
Future<Uint8List> renderStatusCardPng(
  BuildContext context,
  Status status, {
  double? cardWidth,
}) async {
  final card = await _captureStatusCard(context, status, cardWidth: cardWidth);
  try {
    return await card.toPng();
  } finally {
    card.dispose();
  }
}

bool _cardShareBusy = false;

String _friendlyError(Object error) {
  if (error is PlatformException) {
    final msg = error.message?.trim();
    if (msg != null && msg.isNotEmpty) return msg;
  }
  return error.toString();
}

void _showCardBanner(
  BannerHostState? banner,
  String message, {
  BannerLevel level = BannerLevel.info,
}) {
  if (banner != null && banner.mounted) {
    banner.show(message, level: level);
  }
}

Future<void> _runCardShareAction(
  BuildContext context,
  Status status, {
  required String actionErrorPrefix,
  required Future<void> Function(
    _CapturedCard card,
    String fileStem,
    BannerHostState? banner,
  )
  onCaptured,
}) async {
  if (!context.mounted) return;
  final banner = BannerHost.maybeOf(context);
  if (_cardShareBusy) {
    if (banner != null && banner.mounted) {
      banner.show('正在处理卡片，请稍候…');
    } else if (context.mounted) {
      showHoboToast(context, '正在处理卡片，请稍候…');
    }
    return;
  }
  _cardShareBusy = true;
  Timer? loadingTimer;
  try {
    loadingTimer = Timer(const Duration(milliseconds: 300), () {
      _showCardBanner(banner, '正在生成卡片…');
    });
    final _CapturedCard card;
    try {
      card = await _captureStatusCard(context, status);
    } on Object catch (e) {
      _showCardBanner(
        banner,
        '生成卡片失败：${_friendlyError(e)}',
        level: BannerLevel.error,
      );
      return;
    }
    final fileStem =
        'mambo_card_${status.id.isNotEmpty ? status.id : DateTime.now().millisecondsSinceEpoch}';
    try {
      await onCaptured(card, fileStem, banner);
    } on Object catch (e) {
      _showCardBanner(
        banner,
        '$actionErrorPrefix：${_friendlyError(e)}',
        level: BannerLevel.error,
      );
    } finally {
      card.dispose();
    }
  } finally {
    loadingTimer?.cancel();
    _cardShareBusy = false;
  }
}

Future<void> copyStatusCardImage(BuildContext context, Status status) {
  return _runCardShareAction(
    context,
    status,
    actionErrorPrefix: '复制卡片失败',
    onCaptured: (card, fileStem, banner) async {
      bool ok;
      try {
        ok = await CardSharer.copyRgbaImage(
          card.rgba,
          width: card.width,
          height: card.height,
          fileName: '$fileStem.jpg',
        );
      } on MissingPluginException {
        ok = await CardSharer.copyImage(
          await card.toPng(),
          fileName: '$fileStem.png',
        );
      }
      if (ok) {
        _showCardBanner(banner, '卡片已复制到剪贴板', level: BannerLevel.success);
      } else {
        _showCardBanner(banner, '复制卡片失败', level: BannerLevel.error);
      }
    },
  );
}

Future<void> shareStatusCardImage(BuildContext context, Status status) {
  return _runCardShareAction(
    context,
    status,
    actionErrorPrefix: '分享卡片失败',
    onCaptured: (card, fileStem, banner) async {
      bool ok;
      try {
        ok = await CardSharer.shareRgbaImage(
          card.rgba,
          width: card.width,
          height: card.height,
          fileName: '$fileStem.jpg',
        );
      } on MissingPluginException {
        ok = await CardSharer.shareImage(
          await card.toPng(),
          fileName: '$fileStem.png',
        );
      }
      if (!ok) {
        _showCardBanner(banner, '唤起分享失败', level: BannerLevel.error);
      }
    },
  );
}

Future<void> saveStatusCardImage(BuildContext context, Status status) {
  return _runCardShareAction(
    context,
    status,
    actionErrorPrefix: '保存卡片失败',
    onCaptured: (card, fileStem, banner) async {
      try {
        await MediaSaver.saveRgbaImage(
          card.rgba,
          width: card.width,
          height: card.height,
          name: '$fileStem.jpg',
        );
      } on MissingPluginException {
        await MediaSaver.saveImageBytes(
          await card.toPng(),
          name: '$fileStem.png',
        );
      }
      _showCardBanner(banner, '已保存卡片到相册', level: BannerLevel.success);
    },
  );
}
