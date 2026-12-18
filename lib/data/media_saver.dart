/// 保存图片 / 实况图 / 视频到系统相册，并缓存实况短视频供看图页播放。
///
/// 落盘走原生 `hobo/media` 通道写 MediaStore：Android 10+ 不需要任何权限，
/// 更老的系统在第一次保存时申请一次存储权限。Dart 这边只负责把文件下下来。
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'models.dart';

/// 批量保存图片的结果统计。
class BatchSaveResult {
  const BatchSaveResult({
    required this.total,
    required this.saved,
    this.liveSaved = 0,
    this.lastError,
  });

  final int total;
  final int saved;
  final int liveSaved;
  final String? lastError;

  int get failed => total - saved;
  bool get allSucceeded => total > 0 && saved == total;
}

class MediaSaver {
  MediaSaver._();

  static const _channel = MethodChannel('hobo/media');

  static const _imageExts = {'jpg', 'jpeg', 'png', 'gif', 'webp'};
  static const _videoExts = {'mp4', 'm4v', 'mov', 'webm'};

  static final _sinaSizeSegment = RegExp(
    r'^(https?://[^/]*sinaimg\.cn)/(?:large|original|woriginal|bmiddle|small|square|thumbnail|thumb\d+|orj\d+|mw\d+|crop\.[0-9.]+)(/.*)$',
    caseSensitive: false,
  );

  /// 同一毫秒连续保存多张图片时追加自增序号，避免 MediaStore 文件名冲突并保持相册顺序。
  static int _fileSeq = 0;

  /// 防止连续点击触发多轮重叠的批量保存任务。
  static bool _batchSaving = false;

  static bool get isBatchSaving => _batchSaving;

  /// 同一条实况视频并发下载时复用同一个 Future，避免重复落盘。
  static final Map<String, Future<File>> _liveDownloads = {};

  /// 将微博 CDN 缩略图 / 中图地址统一升级为 `/large` 原图地址；非 sinaimg 链接原样返回。
  static String originalImageUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.replaceFirstMapped(
      _sinaSizeSegment,
      (m) => '${m[1]}/large${m[2]}',
    );
  }

  static String _nextStamp() =>
      '${DateTime.now().millisecondsSinceEpoch}_${++_fileSeq}';

  /// 优先下载原图地址，若原图路径不可用则退回原始 URL。
  static Future<(List<int> bytes, String url)> _downloadImageWithFallback(
    String rawUrl, {
    String? cookie,
    String referer = 'https://m.weibo.cn/',
  }) async {
    final fallback = rawUrl.trim();
    final preferred = originalImageUrl(fallback);
    if (preferred.isNotEmpty && preferred != fallback) {
      try {
        final bytes = await Api.downloadBytes(
          preferred,
          cookie: cookie,
          referer: referer,
        );
        if (bytes.isNotEmpty) return (bytes, preferred);
      } on Object {
        // 原图路径不可用时退回原地址。
      }
    }
    final bytes = await Api.downloadBytes(
      fallback,
      cookie: cookie,
      referer: referer,
    );
    return (bytes, fallback);
  }

  /// 下载并保存一张静图，返回相册里的地址。
  static Future<String> saveImage(
    String url, {
    String? cookie,
    String referer = 'https://m.weibo.cn/',
  }) async {
    final (bytes, chosenUrl) = await _downloadImageWithFallback(
      url,
      cookie: cookie,
      referer: referer,
    );
    if (bytes.isEmpty) throw ApiException('图片内容为空');
    final saved = await _channel.invokeMethod<String>('saveImage', {
      'bytes': Uint8List.fromList(bytes),
      'name': _fileName(chosenUrl, _imageExts, 'jpg'),
    });
    return saved ?? '';
  }

  /// 直接将内存中的图片字节（如渲染好的微博卡片 PNG）保存到系统相册。
  static Future<String> saveImageBytes(
    Uint8List bytes, {
    String? name,
  }) async {
    if (bytes.isEmpty) throw ApiException('图片内容为空');
    final raw = name?.trim() ?? '';
    String fileName;
    if (raw.isEmpty) {
      fileName = 'mambo_card_${_nextStamp()}.png';
    } else {
      final ext = p.extension(raw).replaceFirst('.', '').toLowerCase();
      fileName = _imageExts.contains(ext) ? raw : '$raw.png';
    }
    final saved = await _channel.invokeMethod<String>('saveImage', {
      'bytes': bytes,
      'name': fileName,
    });
    return saved ?? '';
  }

  /// 直接将原始 RGBA8888 像素交由原生端硬件加速编码为高画质 JPEG 并保存到系统相册。
  static Future<String> saveRgbaImage(
    Uint8List rgba, {
    required int width,
    required int height,
    String? name,
    int quality = 95,
  }) async {
    if (rgba.isEmpty || width <= 0 || height <= 0) {
      throw ApiException('图片内容为空');
    }
    final raw = name?.trim() ?? '';
    String fileName;
    if (raw.isEmpty) {
      fileName = 'mambo_card_${_nextStamp()}.jpg';
    } else {
      final ext = p.extension(raw).replaceFirst('.', '').toLowerCase();
      fileName = (ext == 'jpg' || ext == 'jpeg') ? raw : '$raw.jpg';
    }
    final saved = await _channel.invokeMethod<String>('saveRgbaImage', {
      'rgba': rgba,
      'width': width,
      'height': height,
      'name': fileName,
      'quality': quality,
    });
    return saved ?? '';
  }

  /// 下载并缓存实况图附带的短视频到本地临时目录，用于看图页即时播放与相册封装。
  ///
  /// 微博实况播放页会 302 跳到签名 mov，个别情况下 `m.weibo.cn` Referer 会被拒或
  /// 返回 HTML 报错页；这里会依次尝试 `m.weibo.cn`、`weibo.com` 以及解包后的直链，
  /// 并校验文件头确实是 ISO BMFF / QuickTime 容器。
  static Future<File> cacheLiveVideo(
    String url, {
    String? cookie,
    bool force = false,
  }) async {
    final target = url.trim();
    if (target.isEmpty) throw ApiException('实况视频地址为空');
    final dir = await _liveCacheDir();
    final hash = sha256.convert(utf8.encode(target)).toString();
    final dest = File(p.join(dir.path, '$hash.mov'));
    if (!force && dest.existsSync() && isValidVideoContainer(dest)) {
      return dest;
    }
    if (force && dest.existsSync()) {
      try {
        dest.deleteSync();
      } on Object {
        // 删除旧缓存失败仍会通过覆盖改名更新。
      }
    }
    final existing = _liveDownloads[target];
    if (existing != null) return existing;

    final future = _downloadLiveVideo(target, dest, cookie: cookie);
    _liveDownloads[target] = future;
    try {
      return await future;
    } finally {
      if (identical(_liveDownloads[target], future)) {
        _liveDownloads.remove(target);
      }
    }
  }

  /// 下载并保存一张实况图（Android Motion Photo：JPEG + XMP + MP4）到系统相册。
  static Future<String> saveLivePhoto({
    required String imageUrl,
    required String liveUrl,
    String? cookie,
    File? cachedVideo,
  }) async {
    if (imageUrl.isEmpty) throw ApiException('图片地址为空');
    if (liveUrl.isEmpty) throw ApiException('实况视频地址为空');
    final results = await Future.wait<Object>([
      _downloadImageWithFallback(imageUrl, cookie: cookie),
      cachedVideo != null &&
              cachedVideo.existsSync() &&
              isValidVideoContainer(cachedVideo)
          ? Future<File>.value(cachedVideo)
          : cacheLiveVideo(liveUrl, cookie: cookie),
    ]);
    final (imageBytes, _) = results[0] as (List<int>, String);
    final videoFile = results[1] as File;
    if (imageBytes.isEmpty) throw ApiException('图片内容为空');
    final saved = await _channel.invokeMethod<String>('saveLivePhoto', {
      'imageBytes': Uint8List.fromList(imageBytes),
      'videoPath': videoFile.path,
      'name': 'MVIMG_${_nextStamp()}.jpg',
    });
    return saved ?? '';
  }

  /// 按顺序一键保存一组图片到系统相册：
  /// - 实况图优先保存为 Motion Photo，若实况短视频下载/封装失败则自动降级保存原图静图；
  /// - 单张失败不中断其余图片，最终汇总成功与失败计数；
  /// - 顺序落盘以保持图集顺序，并避免 Android 9 及以下权限回调并发覆盖。
  static Future<BatchSaveResult> saveAllPics(
    List<Pic> pics, {
    String? cookie,
    Map<int, File> cachedVideos = const {},
    void Function(int current, int total)? onProgress,
    Future<bool> Function(Pic pic, int originalIndex)? saveSingle,
  }) async {
    final valid = <(int index, Pic pic)>[];
    for (var i = 0; i < pics.length; i++) {
      final pic = pics[i];
      if (pic.large.trim().isNotEmpty || pic.thumb.trim().isNotEmpty) {
        valid.add((i, pic));
      }
    }
    if (valid.isEmpty) {
      return const BatchSaveResult(total: 0, saved: 0);
    }
    if (_batchSaving) {
      throw ApiException('正在批量保存图片，请稍候');
    }
    _batchSaving = true;
    var saved = 0;
    var liveSaved = 0;
    String? lastError;
    try {
      for (var i = 0; i < valid.length; i++) {
        final (origIndex, pic) = valid[i];
        onProgress?.call(i + 1, valid.length);
        try {
          if (saveSingle != null) {
            final isLive = await saveSingle(pic, origIndex);
            saved++;
            if (isLive) liveSaved++;
            continue;
          }
          final url = pic.large.trim().isNotEmpty
              ? pic.large.trim()
              : pic.thumb.trim();
          if (pic.isLive) {
            try {
              await saveLivePhoto(
                imageUrl: url,
                liveUrl: pic.live,
                cookie: cookie,
                cachedVideo: cachedVideos[origIndex],
              );
              saved++;
              liveSaved++;
            } on Object {
              // 实况短视频可能因签名过期失败，自动回退保存高清静图，不让整张丢失。
              await saveImage(url, cookie: cookie);
              saved++;
            }
          } else {
            await saveImage(url, cookie: cookie);
            saved++;
          }
        } on Object catch (e) {
          lastError = e.toString();
        }
      }
      return BatchSaveResult(
        total: valid.length,
        saved: saved,
        liveSaved: liveSaved,
        lastError: lastError,
      );
    } finally {
      _batchSaving = false;
    }
  }

  /// 仅保存实况图里的短视频到系统相册（原生侧会自动把 `.mov` 无损转封装为 `.mp4`）。
  static Future<String> saveLiveVideo(
    String liveUrl, {
    String? cookie,
    File? cachedVideo,
  }) async {
    final videoFile = cachedVideo != null &&
            cachedVideo.existsSync() &&
            isValidVideoContainer(cachedVideo)
        ? cachedVideo
        : await cacheLiveVideo(liveUrl, cookie: cookie);
    final saved = await _channel.invokeMethod<String>('saveVideo', {
      'path': videoFile.path,
      'name': 'mambo_live_${DateTime.now().millisecondsSinceEpoch}.mov',
      'mime': 'video/quicktime',
    });
    return saved ?? '';
  }

  /// 下载并保存一段视频，返回相册里的地址。
  static Future<String> saveVideo(
    String url, {
    String? cookie,
    String referer = 'https://m.weibo.cn/',
    String? userAgent,
    void Function(int received, int total)? onProgress,
  }) async {
    final target = normalizeMediaUrl(url);
    if (target.isEmpty) throw ApiException('视频地址为空');
    final dir = await getTemporaryDirectory();
    final file = File(
      p.join(
        dir.path,
        'mambo_${DateTime.now().millisecondsSinceEpoch}.mp4',
      ),
    );
    final altReferer = referer == 'https://weibo.com/'
        ? 'https://m.weibo.cn/'
        : 'https://weibo.com/';
    final primaryUa =
        userAgent ??
        (referer == 'https://weibo.com/' ? Api.desktopUa : Api.webUa);
    final altUa = altReferer == 'https://weibo.com/'
        ? Api.desktopUa
        : Api.webUa;
    final attempts = <(String ref, String ua, String? ck)>[
      (referer, primaryUa, cookie),
      (altReferer, altUa, cookie),
      if (cookie != null && cookie.isNotEmpty) (referer, primaryUa, null),
      if (cookie != null && cookie.isNotEmpty) (altReferer, altUa, null),
    ];
    try {
      var size = 0;
      Object? lastError;
      for (final (ref, ua, ck) in attempts) {
        if (file.existsSync()) file.deleteSync();
        try {
          size = await Api.downloadToFile(
            target,
            file,
            cookie: ck,
            referer: ref,
            userAgent: ua,
            onProgress: onProgress,
          );
          if (size > 0 && isValidVideoContainer(file)) {
            lastError = null;
            break;
          }
          lastError = ApiException(size <= 0 ? '视频内容为空' : '视频文件无效');
        } on ApiHttpException catch (e) {
          lastError = e;
          if (e.code != 403 && e.code != 404) rethrow;
        }
      }
      if (lastError != null) throw lastError;
      if (size <= 0) throw ApiException('视频内容为空');
      final saved = await _channel.invokeMethod<String>('saveVideo', {
        'path': file.path,
        'name': _fileName(target, _videoExts, 'mp4'),
        'mime': 'video/mp4',
      });
      return saved ?? '';
    } finally {
      if (file.existsSync()) file.deleteSync();
    }
  }

  /// 判断已下载文件头是否为有效 MP4 / QuickTime MOV 容器（避免把 200 HTML 报错页当视频）。
  static bool isValidVideoContainer(File file) {
    try {
      if (!file.existsSync() || file.lengthSync() < 16) return false;
      final raf = file.openSync();
      try {
        final header = raf.readSync(12);
        return isValidVideoHeaderBytes(header);
      } finally {
        raf.closeSync();
      }
    } on Object {
      return false;
    }
  }

  /// 校验前 12 字节是否为 ISO BMFF / QuickTime 盒头（`ftyp` / `moov` / `mdat` / `free` / `wide` / `skip`）。
  static bool isValidVideoHeaderBytes(List<int> header) {
    if (header.length < 8) return false;
    final box = String.fromCharCodes(header.sublist(4, 8));
    return box == 'ftyp' ||
        box == 'moov' ||
        box == 'mdat' ||
        box == 'free' ||
        box == 'wide' ||
        box == 'skip';
  }

  /// 从 `video.weibo.com/media/play?livephoto=...` 解出内部原始地址（回退用）。
  static String? unwrapLivePhotoParam(String url) {
    final uri = Uri.tryParse(url);
    final inner = uri?.queryParameters['livephoto']?.trim() ?? '';
    if (inner.isEmpty) return null;
    if (inner.startsWith('//')) return 'https:$inner';
    if (inner.startsWith('http://') || inner.startsWith('https://')) {
      return inner;
    }
    return null;
  }

  static Future<Directory> _liveCacheDir() async {
    final temp = await getTemporaryDirectory();
    final dir = Directory(p.join(temp.path, 'mambo_live'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  static Future<File> _downloadLiveVideo(
    String target,
    File dest, {
    String? cookie,
  }) async {
    final attempts = <(String url, String referer)>[
      (target, 'https://m.weibo.cn/'),
      (target, 'https://weibo.com/'),
    ];
    final inner = unwrapLivePhotoParam(target);
    if (inner != null && inner != target) {
      attempts.add((inner, 'https://weibo.com/'));
      attempts.add((inner, 'https://m.weibo.cn/'));
    }

    Object? lastError;
    for (final (url, referer) in attempts) {
      final part = File('${dest.path}.${DateTime.now().microsecondsSinceEpoch}.part');
      try {
        final size = await Api.downloadToFile(
          url,
          part,
          cookie: cookie,
          referer: referer,
        );
        if (size > 0 && isValidVideoContainer(part)) {
          if (dest.existsSync()) dest.deleteSync();
          try {
            part.renameSync(dest.path);
          } on Object {
            part.copySync(dest.path);
            if (part.existsSync()) part.deleteSync();
          }
          return dest;
        }
        lastError = ApiException('实况视频格式无效');
      } on Object catch (e) {
        lastError = e;
      } finally {
        if (part.existsSync()) {
          try {
            part.deleteSync();
          } on Object {
            // ignore
          }
        }
      }
    }
    throw lastError ?? ApiException('实况视频下载失败');
  }

  static String _fileName(String url, Set<String> allowed, String fallback) {
    final path = Uri.tryParse(url)?.path ?? '';
    final ext = p.extension(path).replaceFirst('.', '').toLowerCase();
    final safe = allowed.contains(ext) ? ext : fallback;
    return 'mambo_${_nextStamp()}.$safe';
  }
}
