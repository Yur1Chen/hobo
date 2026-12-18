import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

/// 轻量异步图片磁盘缓存：避免信息流回滑或切栏时把被内存 ImageCache 挤出的图片重新走网络下载。
///
/// 目录未初始化时（例如单测环境）自动退化为直连拉取，由测试环境的 HttpOverrides 正常接管。
abstract final class ImageDiskCache {
  static Directory? _dir;
  static const _maxBytes = 64 * 1024 * 1024;
  static const _trimWriteStep = 20;
  static const _trimInterval = Duration(seconds: 60);

  static int _generation = 0;
  static int _writesSinceTrim = 0;
  static DateTime _lastTrimAt = DateTime.fromMillisecondsSinceEpoch(0);
  static bool _trimming = false;

  static final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..idleTimeout = const Duration(seconds: 30)
    ..maxConnectionsPerHost = 12;

  /// 同一个 URL 的在途网络请求合并，避免九宫格/头像重复发多条相同下载。
  static final Map<String, Future<Uint8List>> _inflight = {};

  static Future<void> init(Directory httpCacheRoot) async {
    final dir = Directory(p.join(httpCacheRoot.path, 'images'));
    await dir.create(recursive: true);
    _dir = dir;
  }

  static void clear() {
    _generation++;
    final dir = _dir;
    if (dir == null) return;
    unawaited(() async {
      try {
        await for (final entity in dir.list()) {
          if (entity is File) {
            try {
              await entity.delete();
            } on Object {
              // 忽略单个文件删失败。
            }
          }
        }
      } on Object {
        // 清理失败不影响主流程。
      }
    }());
  }

  static String _fileName(String url) =>
      sha256.convert(utf8.encode(url)).toString();

  /// 快速同步检查指定 URL 是否已命中本地磁盘缓存（用于卡片导出挑高清图）。
  static bool isCachedSync(String url) {
    final dir = _dir;
    if (dir == null || url.isEmpty) return false;
    try {
      final stat = File(p.join(dir.path, _fileName(url))).statSync();
      return stat.type == FileSystemEntityType.file && stat.size > 0;
    } on Object {
      return false;
    }
  }

  static Future<Uint8List> load(
    String url, {
    Map<String, String>? headers,
    StreamController<ImageChunkEvent>? chunkEvents,
  }) async {
    final dir = _dir;
    File? cacheFile;
    if (dir != null) {
      cacheFile = File(p.join(dir.path, _fileName(url)));
      try {
        if (await cacheFile.exists()) {
          final bytes = await cacheFile.readAsBytes();
          if (bytes.isNotEmpty) return bytes;
        }
      } on Object {
        // 读缓存失败继续走网络。
      }
    }
    final existing = _inflight[url];
    if (existing != null) return existing;
    final future = _fetch(url, headers: headers, chunkEvents: chunkEvents);
    _inflight[url] = future;
    try {
      final bytes = await future;
      if (cacheFile != null && bytes.isNotEmpty) {
        _writeAsync(cacheFile, bytes, _generation);
      }
      return bytes;
    } finally {
      if (identical(_inflight[url], future)) {
        _inflight.remove(url);
      }
    }
  }

  static Future<Uint8List> _fetch(
    String url, {
    Map<String, String>? headers,
    StreamController<ImageChunkEvent>? chunkEvents,
  }) async {
    final uri = Uri.base.resolve(url);
    final request = await _client.getUrl(uri);
    headers?.forEach((name, value) => request.headers.set(name, value));
    final host = uri.host.toLowerCase();
    if ((host == 'sinaimg.cn' || host.endsWith('.sinaimg.cn')) &&
        request.headers.value(HttpHeaders.refererHeader) == null) {
      request.headers.set(HttpHeaders.refererHeader, 'https://m.weibo.cn/');
    }
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<List<int>>(<int>[]);
      throw NetworkImageLoadException(
        statusCode: response.statusCode,
        uri: uri,
      );
    }
    final bytes = await consolidateHttpClientResponseBytes(
      response,
      onBytesReceived: chunkEvents == null
          ? null
          : (cumulative, total) {
              if (!chunkEvents.isClosed) {
                chunkEvents.add(
                  ImageChunkEvent(
                    cumulativeBytesLoaded: cumulative,
                    expectedTotalBytes: total,
                  ),
                );
              }
            },
    );
    if (bytes.isEmpty) {
      throw StateError('NetworkImage is an empty file: $uri');
    }
    return bytes;
  }

  static void _writeAsync(File file, Uint8List bytes, int gen) {
    unawaited(() async {
      try {
        if (gen != _generation) return;
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsBytes(bytes, flush: false);
        if (gen != _generation) {
          if (await tmp.exists()) await tmp.delete();
          return;
        }
        await tmp.rename(file.path);
        _maybeScheduleTrim();
      } on Object {
        // 写缓存失败不影响显示。
      }
    }());
  }

  static void _maybeScheduleTrim() {
    final dir = _dir;
    if (dir == null || _trimming) return;
    _writesSinceTrim++;
    final now = DateTime.now();
    if (_writesSinceTrim < _trimWriteStep &&
        now.difference(_lastTrimAt) < _trimInterval) {
      return;
    }
    _writesSinceTrim = 0;
    _lastTrimAt = now;
    _trimming = true;
    unawaited(_trimAsync(dir));
  }

  static Future<void> _trimAsync(Directory dir) async {
    try {
      final entries = <({File file, int size, DateTime modified})>[];
      var total = 0;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        try {
          final stat = await entity.stat();
          total += stat.size;
          entries.add((file: entity, size: stat.size, modified: stat.modified));
        } on Object {
          // 跳过已删除项。
        }
      }
      if (total <= _maxBytes) return;
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      for (final entry in entries) {
        if (total <= _maxBytes) break;
        total -= entry.size;
        try {
          await entry.file.delete();
        } on Object {
          // 忽略。
        }
      }
    } on Object {
      // 忽略清理异常。
    } finally {
      _trimming = false;
    }
  }
}

/// 带异步磁盘缓存的网络图片提供器，可无缝配合 [ResizeImage] 下采样解码。
@immutable
class HoboNetworkImage extends ImageProvider<HoboNetworkImage> {
  const HoboNetworkImage(this.url, {this.scale = 1.0, this.headers});

  final String url;
  final double scale;
  final Map<String, String>? headers;

  @override
  Future<HoboNetworkImage> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<HoboNetworkImage>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    HoboNetworkImage key,
    ImageDecoderCallback decode,
  ) {
    final chunkEvents = StreamController<ImageChunkEvent>();
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, chunkEvents, decode),
      chunkEvents: chunkEvents.stream,
      scale: key.scale,
      debugLabel: key.url,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<HoboNetworkImage>('Image key', key),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    HoboNetworkImage key,
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
  ) async {
    try {
      final bytes = await ImageDiskCache.load(
        key.url,
        headers: key.headers,
        chunkEvents: chunkEvents,
      );
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      return await decode(buffer);
    } catch (_) {
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(key);
      });
      rethrow;
    } finally {
      unawaited(chunkEvents.close());
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is HoboNetworkImage &&
        other.url == url &&
        other.scale == scale &&
        mapEquals(other.headers, headers);
  }

  @override
  int get hashCode => Object.hash(
    url,
    scale,
    headers == null ? 0 : Object.hashAll(headers!.entries.map((e) => Object.hash(e.key, e.value))),
  );

  @override
  String toString() => '${objectRuntimeType(this, 'HoboNetworkImage')}("$url", scale: $scale)';
}
