import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/settings_scaffold.dart';

/// 互动：点赞确认与底栏「我」的行为。
class InteractionSettingsPage extends StatelessWidget {
  const InteractionSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    return SettingsCategoryPage(
      title: '互动',
      children: [
        HoboSection(
          title: '操作与底栏',
          children: [
            HoboRow(
              title: '点赞前确认',
              subtitle: '点爱心后先问一句，避免手滑',
              leading: const GlyphIcon(HoboGlyphs.like, size: 20),
              trailing: Switch(
                value: settings.confirmLike,
                onChanged: settings.applyConfirmLike,
              ),
            ),
            HoboRow(
              title: '底栏「我」显示头像',
              leading: const GlyphIcon(HoboGlyphs.person, size: 20),
              trailing: Switch(
                value: settings.profileTabAvatar,
                onChanged: settings.applyProfileTabAvatar,
              ),
            ),
            HoboRow(
              title: '长按「我」快捷切号',
              leading: const GlyphIcon(HoboGlyphs.people, size: 20),
              trailing: Switch(
                value: settings.quickSwitchAccount,
                onChanged: settings.applyQuickSwitchAccount,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
