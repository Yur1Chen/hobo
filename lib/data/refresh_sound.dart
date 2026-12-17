/// 双击底栏「微博」刷新信息流时播放的短音效。
///
/// 非 Android 平台或通道不可用时安静地返回 false，不抛异常。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

abstract final class RefreshSound {
  static const _channel = MethodChannel('hobo/sound');

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  /// 播放刷新音效；成功调度播放返回 true，其余情况返回 false。
  static Future<bool> play() async {
    if (!_supported) return false;
    try {
      final played = await _channel.invokeMethod<bool>('playRefresh');
      return played ?? false;
    } on Object {
      return false;
    }
  }
}
