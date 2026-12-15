import 'package:flutter/services.dart';

/// 原生卡片图片剪贴板复制与系统分享通道（`hobo/share`）。
class CardSharer {
  CardSharer._();

  static const _channel = MethodChannel('hobo/share');

  /// 将 PNG 图片字节写入系统剪贴板（Android 通过 FileProvider content:// URI）。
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
}
