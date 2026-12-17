import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/card_sharer.dart';
import '../../data/media_saver.dart';
import '../../data/models.dart';
import 'common.dart';
import 'status_card.dart';

/// 根据卡片逻辑高度与设备像素比计算安全的截图倍率，防止超长卡片超出 GPU 纹理上限或 OOM。
double computeCardCapturePixelRatio(
  double logicalHeight,
  double devicePixelRatio, {
  double maxPixelRatio = 3.0,
  double maxOutputPixels = 4096.0,
  double minPixelRatio = 0.25,
}) {
  final raw = (devicePixelRatio.isFinite && devicePixelRatio > 0)
      ? devicePixelRatio
      : 2.0;
  final baseRatio = raw.clamp(1.0, maxPixelRatio).toDouble();
  if (logicalHeight > 0 &&
      logicalHeight.isFinite &&
      logicalHeight * baseRatio > maxOutputPixels) {
    return (maxOutputPixels / logicalHeight)
        .clamp(minPixelRatio, baseRatio)
        .toDouble();
  }
  return baseRatio;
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

Future<void> _precacheImagesInBoundary(GlobalKey boundaryKey) async {
  final root = boundaryKey.currentContext;
  if (root == null) return;
  final pending = <Future<void>>[];

  void collect(Element element) {
    final widget = element.widget;
    if (widget is Image) {
      pending.add(
        precacheImage(widget.image, element, onError: (_, _) {}),
      );
    }
    element.visitChildElements(collect);
  }

  root.visitChildElements(collect);
  if (pending.isEmpty) return;
  try {
    await Future.wait(pending).timeout(
      const Duration(seconds: 4),
      onTimeout: () => const <void>[],
    );
  } on Object {
    // 单张图片预加载失败不应阻断整张卡片截图，交给 Image 的 errorBuilder 占位。
  }
}

/// 将微博卡片按当前主题与字号离屏渲染为纯净 PNG 字节（无底部操作栏、无落款水印）。
///
/// - [detail] 为 false 时与信息流一致（保留 8 行折叠与折叠转发链）；
/// - [detail] 为 true 时展示完整正文（用于详情页分享）。
Future<Uint8List> renderStatusCardPng(
  BuildContext context,
  Status status, {
  bool detail = false,
  double? cardWidth,
}) async {
  final overlay = Overlay.of(context, rootOverlay: true);
  final mq = MediaQuery.of(context);
  final dpr = mq.devicePixelRatio;
  final scheme = context.colorScheme;
  final canvasBg = SurfaceLevel.page.colorOf(scheme);
  final resolvedCardWidth =
      (cardWidth != null && cardWidth.isFinite && cardWidth > 0)
      ? cardWidth
      : (mq.size.width - 24).clamp(280.0, 420.0).toDouble();
  const canvasPadding = 14.0;
  final canvasWidth = resolvedCardWidth + canvasPadding * 2;
  final boundaryKey = GlobalKey();

  final entry = OverlayEntry(
    builder: (overlayContext) {
      return Positioned(
        left: -10000,
        top: 0,
        width: canvasWidth,
        child: IgnorePointer(
          child: MediaQuery(
            data: mq,
            child: HeroMode(
              enabled: false,
              child: SurfaceScope(
                level: SurfaceLevel.page,
                child: RepaintBoundary(
                  key: boundaryKey,
                  child: ColoredBox(
                    color: canvasBg,
                    child: Padding(
                      padding: const EdgeInsets.all(canvasPadding),
                      child: StatusCard(
                        status: status,
                        showActions: false,
                        detail: detail,
                        frameless: false,
                        snapshot: true,
                      ),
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

  overlay.insert(entry);
  try {
    await _nextFrame();
    await _precacheImagesInBoundary(boundaryKey);
    await _nextFrame();

    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null || !boundary.hasSize) {
      throw StateError('卡片渲染失败');
    }
    for (var i = 0; i < 3 && boundary.debugNeedsPaint; i++) {
      await _nextFrame();
    }

    final ratio = computeCardCapturePixelRatio(boundary.size.height, dpr);
    final ui.Image image = await boundary.toImage(pixelRatio: ratio);
    try {
      if (image.width <= 0 || image.height <= 0) {
        throw StateError('卡片渲染尺寸无效');
      }
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) throw StateError('卡片渲染失败');
      return byteData.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    entry.remove();
    entry.dispose();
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
  required bool detail,
  required String actionErrorPrefix,
  required Future<void> Function(
    Uint8List bytes,
    String fileName,
    BannerHostState? banner,
  )
  onRendered,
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
    loadingTimer = Timer(const Duration(milliseconds: 220), () {
      _showCardBanner(banner, '正在生成卡片…');
    });
    final Uint8List bytes;
    try {
      bytes = await renderStatusCardPng(context, status, detail: detail);
    } on Object catch (e) {
      _showCardBanner(
        banner,
        '生成卡片失败：${_friendlyError(e)}',
        level: BannerLevel.error,
      );
      return;
    }
    final fileName =
        'mambo_card_${status.id.isNotEmpty ? status.id : DateTime.now().millisecondsSinceEpoch}.png';
    try {
      await onRendered(bytes, fileName, banner);
    } on Object catch (e) {
      _showCardBanner(
        banner,
        '$actionErrorPrefix：${_friendlyError(e)}',
        level: BannerLevel.error,
      );
    }
  } finally {
    loadingTimer?.cancel();
    _cardShareBusy = false;
  }
}

Future<void> copyStatusCardImage(
  BuildContext context,
  Status status, {
  bool detail = false,
}) {
  return _runCardShareAction(
    context,
    status,
    detail: detail,
    actionErrorPrefix: '复制卡片失败',
    onRendered: (bytes, fileName, banner) async {
      final ok = await CardSharer.copyImage(bytes, fileName: fileName);
      if (ok) {
        _showCardBanner(banner, '卡片已复制到剪贴板', level: BannerLevel.success);
      } else {
        _showCardBanner(banner, '复制卡片失败', level: BannerLevel.error);
      }
    },
  );
}

Future<void> shareStatusCardImage(
  BuildContext context,
  Status status, {
  bool detail = false,
}) {
  return _runCardShareAction(
    context,
    status,
    detail: detail,
    actionErrorPrefix: '分享卡片失败',
    onRendered: (bytes, fileName, banner) async {
      final ok = await CardSharer.shareImage(bytes, fileName: fileName);
      if (!ok) {
        _showCardBanner(banner, '唤起分享失败', level: BannerLevel.error);
      }
    },
  );
}

Future<void> saveStatusCardImage(
  BuildContext context,
  Status status, {
  bool detail = false,
}) {
  return _runCardShareAction(
    context,
    status,
    detail: detail,
    actionErrorPrefix: '保存卡片失败',
    onRendered: (bytes, fileName, banner) async {
      await MediaSaver.saveImageBytes(bytes, name: fileName);
      _showCardBanner(banner, '已保存卡片到相册', level: BannerLevel.success);
    },
  );
}
