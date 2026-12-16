import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/media_saver.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../nav.dart';
import '../pages/image_viewer_page.dart';
import 'common.dart';

/// 卡片上长按缩略图：看原图 / 存到相册（支持单张、实况与一键保存所有图片）。
///
/// 单放在这里而不是 `routes.dart`，是因为信息流、评论、卡片都要用，
/// 而 `routes.dart` 已经反向依赖了这些 widget。
Future<void> showImageActions(
  BuildContext context, {
  required List<Pic> pics,
  required int index,
}) async {
  if (pics.isEmpty) return;
  final safe = index.clamp(0, pics.length - 1);
  final pic = pics[safe];
  final url = pic.large.isNotEmpty ? pic.large : pic.thumb;
  if (url.isEmpty) return;
  final title = pics.length > 1
      ? '${pic.isLive ? '实况图' : '图片'} ${safe + 1}/${pics.length}'
      : (pic.isLive ? '实况图' : '图片');
  await showHoboActionSheet(
    context,
    title: title,
    actions: [
      ('查看原图', () => openImageViewer(context, pics, safe)),
      if (pic.isLive) ...[
        ('保存实况图', () => saveLivePhotoToGallery(context, pic)),
        ('仅保存静图', () => saveImageToGallery(context, url)),
        ('保存实况视频', () => saveLiveVideoToGallery(context, pic.live)),
      ] else
        ('保存图片', () => saveImageToGallery(context, url)),
      if (pics.length > 1)
        (
          '一键保存所有图片（${pics.length} 张）',
          () => unawaited(saveAllImagesToGallery(context, pics)),
        ),
    ],
  );
}

/// 打开看图页（和头条的 `openImages` 同一个页面，绕过 routes 的反向依赖）。
void openImageViewer(BuildContext context, List<Pic> pics, int index) {
  if (pics.isEmpty) return;
  pushPage(
    context,
    ImageViewerPage(
      pics: pics,
      initialIndex: index.clamp(0, pics.length - 1),
    ),
  );
}

/// 根据批量保存结果生成最终轻提示文案与级别。
(String message, BannerLevel level) formatBatchSaveSummary(
  BatchSaveResult result,
) {
  if (result.total == 0) {
    return ('没有可保存的图片', BannerLevel.warning);
  }
  if (result.allSucceeded) {
    final suffix = result.liveSaved > 0 ? '（含 ${result.liveSaved} 张实况）' : '';
    return ('已保存 ${result.saved} 张图片到相册$suffix', BannerLevel.success);
  }
  if (result.saved > 0) {
    return (
      '已保存 ${result.saved}/${result.total} 张图片，${result.failed} 张失败',
      BannerLevel.warning,
    );
  }
  final detail = result.lastError?.trim() ?? '';
  return (
    detail.isEmpty ? '保存失败' : '保存失败：$detail',
    BannerLevel.error,
  );
}

/// 批量保存一组图片到系统相册：
/// - 提前捕获全局 [BannerHostState]，即使用户中途返回上一页，完成后仍能收到结果提示；
/// - 外部触发（未传 [onProgress]）只在开始与结束各弹一条横幅，避免进度横幅排队刷屏。
Future<BatchSaveResult?> saveAllImagesToGallery(
  BuildContext context,
  List<Pic> pics, {
  Map<int, File> cachedVideos = const {},
  void Function(int current, int total)? onProgress,
}) async {
  final validCount = pics
      .where((p) => p.large.trim().isNotEmpty || p.thumb.trim().isNotEmpty)
      .length;
  if (validCount == 0) {
    showHoboToast(context, '没有可保存的图片', level: BannerLevel.warning);
    return null;
  }
  if (MediaSaver.isBatchSaving) {
    showHoboToast(context, '正在批量保存图片，请稍候…');
    return null;
  }
  final repo = context.read<Repo>();
  final banner = BannerHost.maybeOf(context);
  if (onProgress == null) {
    final startText = validCount == 1
        ? '正在保存图片…'
        : '正在保存 $validCount 张图片…';
    banner?.show(startText);
  }
  try {
    final result = await MediaSaver.saveAllPics(
      pics,
      cookie: repo.cookie(),
      cachedVideos: cachedVideos,
      onProgress: onProgress,
    );
    final (message, level) = formatBatchSaveSummary(result);
    if (banner != null && banner.mounted) {
      banner.show(message, level: level);
    } else if (context.mounted) {
      showHoboToast(context, message, level: level);
    }
    return result;
  } on Object catch (e) {
    final message = '保存失败：$e';
    if (banner != null && banner.mounted) {
      banner.show(message, level: BannerLevel.error);
    } else if (context.mounted) {
      showHoboToast(context, message, level: BannerLevel.error);
    }
    return null;
  }
}

/// 下载原图并写进系统相册。
Future<void> saveImageToGallery(BuildContext context, String url) async {
  if (url.isEmpty) return;
  final repo = context.read<Repo>();
  final messenger = context;
  showHoboToast(context, '正在保存…');
  try {
    await MediaSaver.saveImage(url, cookie: repo.cookie());
    if (messenger.mounted) showHoboToast(messenger, '已保存到相册');
  } on Object catch (e) {
    if (messenger.mounted) {
      showHoboToast(messenger, '保存失败：$e', level: BannerLevel.error);
    }
  }
}

/// 下载静图与实况短视频，封装为 Android Motion Photo 写入系统相册。
Future<void> saveLivePhotoToGallery(BuildContext context, Pic pic) async {
  final imageUrl = pic.large.isNotEmpty ? pic.large : pic.thumb;
  if (imageUrl.isEmpty || !pic.isLive) return;
  final repo = context.read<Repo>();
  final messenger = context;
  showHoboToast(context, '正在保存实况图…');
  try {
    await MediaSaver.saveLivePhoto(
      imageUrl: imageUrl,
      liveUrl: pic.live,
      cookie: repo.cookie(),
    );
    if (messenger.mounted) showHoboToast(messenger, '已保存实况图到相册');
  } on Object catch (e) {
    if (messenger.mounted) {
      showHoboToast(messenger, '保存实况图失败：$e', level: BannerLevel.error);
    }
  }
}

/// 仅将实况短视频转封装为 MP4 并写入系统相册。
Future<void> saveLiveVideoToGallery(
  BuildContext context,
  String liveUrl,
) async {
  if (liveUrl.isEmpty) return;
  final repo = context.read<Repo>();
  final messenger = context;
  showHoboToast(context, '正在保存实况视频…');
  try {
    await MediaSaver.saveLiveVideo(liveUrl, cookie: repo.cookie());
    if (messenger.mounted) showHoboToast(messenger, '已保存实况视频到相册');
  } on Object catch (e) {
    if (messenger.mounted) {
      showHoboToast(messenger, '保存实况视频失败：$e', level: BannerLevel.error);
    }
  }
}


