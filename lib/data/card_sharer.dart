import 'package:flutter/services.dart';

/// 原生卡片图片剪贴板复制与系统分享通道（`hobo/share`）。
class CardSharer {
  CardSharer._();

  static const _channel = MethodChannel('hobo/share');

  /// 将 PNG/JPEG 图片字节写入系统剪贴板（Android 通过 FileProvider content:// URI）。
  static Future<bool> copyImage(
    Uint8List bytes, {
    String? fileName,
  }) async {
    if (bytes.isEmpty) return false;
    final ok = await _channel.invokeMethod<bool>('copyImage', {
      'bytes': bytes,
      if (fileName != null && fileName.isNotEmpty) 'fileName': fileName,
    });
    return ok ?? false;
  }

  /// 将原始 RGBA8888 像素交由原生端硬件加速编码为高画质 JPEG 并写入系统剪贴板。
  static Future<bool> copyRgbaImage(
    Uint8List rgba, {
    required int width,
    required int height,
    String? fileName,
    int quality = 95,
  }) async {
    if (rgba.isEmpty || width <= 0 || height <= 0) return false;
    final ok = await _channel.invokeMethod<bool>('copyRgbaImage', {
      'rgba': rgba,
      'width': width,
      'height': height,
      'quality': quality,
      if (fileName != null && fileName.isNotEmpty) 'fileName': fileName,
    });
    return ok ?? false;
  }

  /// 通过 Android 系统分享面板分享卡片图片。
  static Future<bool> shareImage(
    Uint8List bytes, {
    String? fileName,
    String? text,
  }) async {
    if (bytes.isEmpty) return false;
    final ok = await _channel.invokeMethod<bool>('shareImage', {
      'bytes': bytes,
      if (fileName != null && fileName.isNotEmpty) 'fileName': fileName,
      if (text != null && text.isNotEmpty) 'text': text,
    });
    return ok ?? false;
  }

  /// 将原始 RGBA8888 像素交由原生端硬件加速编码为高画质 JPEG 并唤起系统分享面板。
  static Future<bool> shareRgbaImage(
    Uint8List rgba, {
    required int width,
    required int height,
    String? fileName,
    String? text,
    int quality = 95,
  }) async {
    if (rgba.isEmpty || width <= 0 || height <= 0) return false;
    final ok = await _channel.invokeMethod<bool>('shareRgbaImage', {
      'rgba': rgba,
      'width': width,
      'height': height,
      'quality': quality,
      if (fileName != null && fileName.isNotEmpty) 'fileName': fileName,
      if (text != null && text.isNotEmpty) 'text': text,
    });
    return ok ?? false;
  }
}
