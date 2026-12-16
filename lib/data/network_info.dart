import 'package:flutter/services.dart';

/// 当前活动网络的粗略类型：WiFi 默认高档，蜂窝默认低档。
enum NetworkKind { wifi, mobile, unknown }

abstract final class NetworkInfo {
  static const _channel = MethodChannel('hobo/network');

  static Future<NetworkKind> activeKind() async {
    try {
      final kind = await _channel.invokeMethod<String>('activeNetworkKind');
      return switch (kind) {
        'wifi' => NetworkKind.wifi,
        'mobile' => NetworkKind.mobile,
        _ => NetworkKind.unknown,
      };
    } on Object {
      return NetworkKind.unknown;
    }
  }
}
