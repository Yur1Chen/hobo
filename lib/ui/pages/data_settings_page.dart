import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:provider/provider.dart';

import '../../data/api.dart';
import '../../data/image_disk_cache.dart';
import '../../data/store.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/settings_scaffold.dart';

/// 数据：清除缓存与浏览历史。
class DataSettingsPage extends StatelessWidget {
  const DataSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsCategoryPage(
      title: '数据',
      children: [
        HoboSection(
          title: '缓存与历史',
          children: [
            HoboRow(
              title: '清除接口缓存',
              subtitle: '只清网络缓存，不动登录态',
              leading: const GlyphIcon(HoboGlyphs.delete, size: 20),
              onPressed: () {
                Api.cache?.clear();
                ImageDiskCache.clear();
                PaintingBinding.instance.imageCache.clear();
                showHoboToast(context, '缓存已清除');
              },
            ),
            HoboRow(
              title: '清除浏览历史',
              leading: const GlyphIcon(HoboGlyphs.delete, size: 20),
              danger: true,
              onPressed: () async {
                final ok = await showHoboConfirm(
                  context,
                  title: '清除浏览历史？',
                  message: '收藏与草稿不受影响',
                  destructive: true,
                );
                if (ok == true && context.mounted) {
                  context.read<Store>().clearHistory();
                  showHoboToast(context, '已清除');
                }
              },
            ),
          ],
        ),
      ],
    );
  }
}
