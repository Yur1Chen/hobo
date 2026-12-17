import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/api.dart';
import '../../data/media_saver.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import 'common.dart';

/// 保存一条微博里的视频：单段就是「保存视频」，多段就是「一键保存全部视频」。
///
/// 与批量存图同一套收尾方式：提前拿到全局 [BannerHostState]，
/// 用户中途返回上一页也能收到结果；多段时横幅里带「第 n/N 个」。
Future<void> saveAllVideosToGallery(
  BuildContext context,
  List<VideoInfo> videos,
) async {
  final targets = [
    for (final video in videos)
      if (video.url.trim().isNotEmpty) video,
  ];
  if (targets.isEmpty) {
    showHoboToast(context, '没有可保存的视频', level: BannerLevel.warning);
    return;
  }
  final repo = context.read<Repo>();
  final banner = BannerHost.maybeOf(context);
  final total = targets.length;
  var saved = 0;
  final failures = <Object>[];
  final refreshedByStatus = <String, Status?>{};

  Future<VideoInfo?> refreshVideo(VideoInfo video) async {
    final sid = video.statusId.trim();
    if (sid.isEmpty) return null;
    if (!refreshedByStatus.containsKey(sid)) {
      refreshedByStatus[sid] = await repo.refreshStatusForVideo(
        sid,
        preferDesktop: video.qualities.length > 2,
      );
    }
    final freshStatus = refreshedByStatus[sid];
    return freshStatus?.videoAt(video.index) ??
        freshStatus?.retweeted?.videoAt(video.index) ??
        freshStatus?.video ??
        freshStatus?.retweeted?.video;
  }

  for (var i = 0; i < total; i++) {
    if (banner != null && banner.mounted) {
      banner.show(
        total > 1 ? '正在保存第 ${i + 1}/$total 个视频…' : '正在保存视频…',
      );
    }
    var video = targets[i];
    var url = normalizeMediaUrl(video.url);
    var alreadyRefreshed = false;
    if (isMediaUrlExpired(url) && video.statusId.isNotEmpty) {
      final fresh = await refreshVideo(video);
      alreadyRefreshed = true;
      if (fresh != null && fresh.url.isNotEmpty) {
        video = fresh;
        url = normalizeMediaUrl(fresh.url);
      }
    }
    try {
      await MediaSaver.saveVideo(url, cookie: repo.cookie());
      saved++;
    } on Object catch (e) {
      final retryable =
          e is ApiException ||
          (e is ApiHttpException &&
              (e.code == 403 || e.code == 404 || e.code == 410));
      if (retryable && !alreadyRefreshed && video.statusId.isNotEmpty) {
        final fresh = await refreshVideo(video);
        if (fresh != null && fresh.url.isNotEmpty) {
          try {
            await MediaSaver.saveVideo(
              normalizeMediaUrl(fresh.url),
              cookie: repo.cookie(),
            );
            saved++;
            continue;
          } on Object catch (retryErr) {
            failures.add(retryErr);
            continue;
          }
        }
      }
      failures.add(e);
    }
  }

  final message = switch ((saved, failures.isEmpty)) {
    (_, true) when total > 1 => '已保存 $saved 个视频到相册',
    (_, true) => '已保存视频到相册',
    (0, false) => '保存失败：${failures.first}',
    _ => '已保存 $saved/$total 个视频，失败 ${failures.length} 个',
  };
  final level = failures.isEmpty
      ? BannerLevel.info
      : (saved == 0 ? BannerLevel.error : BannerLevel.warning);

  if (banner != null && banner.mounted) {
    banner.show(message, level: level);
  } else if (context.mounted) {
    showHoboToast(context, message, level: level);
  }
}
