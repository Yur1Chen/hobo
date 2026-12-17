import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'app_dirs.dart';
import 'data/api.dart';
import 'data/app_icon.dart';
import 'data/cache_store.dart';
import 'data/follow_tags.dart';
import 'data/image_disk_cache.dart';
import 'data/repo.dart';
import 'data/settings.dart';
import 'data/store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 保持触控事件直通（不开启 resamplingEnabled）：
  // 120Hz 高刷 + 240Hz/480Hz 触控采样手机（如小米 13 Pro）开启 Flutter 重采样
  // 会引入固定负偏移缓冲（约 1~2 帧延迟），导致跟手发粘、甩动速度偏沉。
  // 适度调高内存图片缓存上限，减少多图微博信息流反复滑动时的纹理驱逐与重复解码。
  PaintingBinding.instance.imageCache
    ..maximumSize = 1500
    ..maximumSizeBytes = 150 << 20;
  final prefs = await SharedPreferences.getInstance();
  final settings = Settings(prefs);
  final dir = await appDataDir();
  final store = await Store.open(dir);
  final followTags = FollowTags(store);
  final repo = Repo(store: store, settings: settings, followTags: followTags);
  final cache = await CacheStore.instance();
  Api.cache = cache;
  await ImageDiskCache.init(cache.directory);
  runApp(
    HoboApp(
      settings: settings,
      repo: repo,
      store: store,
      followTags: followTags,
    ),
  );
  // 冷启动后顺手把网页登录态续一次；纯本地模式则提前领一个访客身份。
  unawaited(repo.refreshSessionIfStale());
  // 桌面图标形状跟设置对齐（换过包、清过数据时两边会不一致；一致时这行什么都不做）。
  unawaited(AppIcon.sync(settings.iconShape));
  if (repo.guest) {
    unawaited(repo.visitorForStartup());
  }
}
