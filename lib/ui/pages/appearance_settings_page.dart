import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/app_icon.dart';
import '../../data/font_scale.dart';
import '../../data/settings.dart';
import '../routes.dart';
import '../widgets/app_icon.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/settings_scaffold.dart';

/// 外观：主题与颜色、字体与质感、应用图标。
class AppearanceSettingsPage extends StatefulWidget {
  const AppearanceSettingsPage({super.key});

  @override
  State<AppearanceSettingsPage> createState() => _AppearanceSettingsPageState();
}

class _AppearanceSettingsPageState extends State<AppearanceSettingsPage> {
  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    return SettingsCategoryPage(
      title: '外观',
      children: [
        HoboSection(
          title: '主题与颜色',
          children: [
            HoboRow(
              title: '深色模式',
              subtitle: switch (settings.darkMode) {
                1 => '浅色',
                2 => '深色',
                _ => '跟随系统',
              },
              leading: const GlyphIcon(HoboGlyphs.moon, size: 20),
              showChevron: true,
              onPressed: () => _pickDarkMode(settings),
            ),
            HoboRow(
              title: '强调色',
              subtitle: _accentLabel(settings.accentColor),
              leading: const GlyphIcon(HoboGlyphs.palette, size: 20),
              showChevron: true,
              onPressed: () => _pickAccent(settings),
            ),
            HoboRow(
              title: '卡片跟随壁纸取色',
              subtitle: '用壁纸色调给页面和卡片上色（Android 12+）',
              leading: const GlyphIcon(HoboGlyphs.palette, size: 20),
              trailing: Switch(
                value: settings.monetCards,
                onChanged: settings.applyMonetCards,
              ),
            ),
          ],
        ),
        HoboSection(
          title: '字体与质感',
          children: [
            HoboRow(
              title: '字体与字号',
              subtitle: _fontSummary(settings),
              leading: const GlyphIcon(HoboGlyphs.textSize, size: 20),
              showChevron: true,
              onPressed: () => openFontSettings(context),
            ),
            HoboRow(
              title: '模糊效果',
              subtitle: '顶栏与玻璃面的实时模糊',
              leading: const GlyphIcon(Glyphs.eye, size: 20),
              trailing: Switch(
                value: settings.blurEffects,
                onChanged: settings.applyBlurEffects,
              ),
            ),
            HoboRow(
              title: '底栏液态玻璃样式',
              subtitle: dockGlassSummary(
                blurEffects: settings.blurEffects,
                style: settings.dockGlassStyle,
                frost: settings.dockFrostAmount,
                refraction: settings.dockRefractionAmount,
              ),
              leading: const GlyphIcon(Glyphs.eye, size: 20),
              showChevron: true,
              onPressed: () => openDockGlassSettings(context),
            ),
          ],
        ),
        HoboSection(
          title: '应用图标',
          children: [
            HoboRow(
              title: '应用图标',
              subtitle: settings.iconShape.label,
              leading: HoboAppIcon(size: 22, shape: settings.iconShape),
              showChevron: true,
              onPressed: () => _pickIconShape(settings),
            ),
          ],
        ),
      ],
    );
  }

  String _fontSummary(Settings settings) {
    String pct(FontCategory category) =>
        '${(settings.tuningOf(category).scale * 100).round()}%';
    final scalePct = (settings.fontScale * 100).round();
    if (scalePct != 100) {
      return '全局 $scalePct% · 正文 ${pct(FontCategory.body)} · '
          '评论 ${pct(FontCategory.comment)} · 楼中楼 ${pct(FontCategory.subcomment)}';
    }
    return '正文 ${pct(FontCategory.body)} · '
        '转发 ${pct(FontCategory.retweet)} · '
        '评论 ${pct(FontCategory.comment)} · '
        '楼中楼 ${pct(FontCategory.subcomment)}';
  }

  String _accentLabel(int argb) {
    if (argb == 0) return '跟随壁纸（Monet）';
    if (argb == accentHueCycle) return 'Jeb_ · 色相缓慢循环';
    for (final preset in accentPresets) {
      if (preset.argb != 0 &&
          preset.argb != accentHueCycle &&
          (preset.argb | 0xFF000000) == argb) {
        return preset.label;
      }
    }
    final hex = (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
    return '自定义 #${hex.toUpperCase()}';
  }

  Future<void> _pickDarkMode(Settings settings) async {
    await showHoboActionSheet(
      context,
      title: '深色模式',
      actions: [
        ('跟随系统', () => settings.applyDarkMode(0)),
        ('浅色', () => settings.applyDarkMode(1)),
        ('深色', () => settings.applyDarkMode(2)),
      ],
    );
  }

  Future<void> _pickAccent(Settings settings) async {
    final picked = await showFloatingDialog<int>(
      context: context,
      child: _AccentDialog(current: settings.accentColor),
    );
    if (picked != null) settings.applyAccentColor(picked);
  }

  Future<void> _pickIconShape(Settings settings) async {
    final picked = await showHoboChoices<AppIconShape>(
      context,
      title: '应用图标',
      choices: [
        for (final shape in AppIconShape.values)
          HoboChoice(
            value: shape,
            label: shape.label,
            subtitle: shape.hint,
            leading: HoboAppIcon(size: 30, shape: shape),
            selected: shape == settings.iconShape,
          ),
      ],
    );
    if (picked == null) return;
    settings.applyIconShape(picked);
    final applied = await AppIcon.apply(picked);
    if (!mounted) return;
    if (applied == null) {
      showHoboToast(context, '已记住选择，但这台设备不支持改桌面图标', level: BannerLevel.warning);
    } else {
      showHoboToast(context, '已切换为${applied.label}，回桌面看看');
    }
  }
}

/// 强调色选择：预设 + 自定义十六进制。
class _AccentDialog extends StatefulWidget {
  const _AccentDialog({required this.current});

  final int current;

  @override
  State<_AccentDialog> createState() => _AccentDialogState();
}

class _AccentDialogState extends State<_AccentDialog> {
  late final TextEditingController _hex = TextEditingController(
    text: widget.current == 0 || widget.current == accentHueCycle
        ? ''
        : (widget.current & 0xFFFFFF).toRadixString(16).padLeft(6, '0'),
  );

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _applyCustom() {
    final clean = _hex.text.trim().replaceFirst('#', '');
    if (RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(clean)) {
      Navigator.of(context).pop(int.parse(clean, radix: 16) | 0xFF000000);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: '强调色',
      showRim: false,
      hasFields: true,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(onPressed: _applyCustom, child: const Text('应用')),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final preset in accentPresets)
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(preset.argb),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: ShapeDecoration(
                          color: preset.argb == accentHueCycle
                              ? const Color(0xFFFF8200)
                              : preset.argb == 0
                              ? const Color(0xFF0A84FF)
                              : Color(preset.argb),
                          shape: AppShape.full,
                        ),
                        child: widget.current == preset.argb
                            ? const Center(
                                child: GlyphIcon(
                                  HoboGlyphs.check,
                                  size: 18,
                                  color: Color(0xFFFFFFFF),
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        preset.label,
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(
                              fontSize: 10,
                              color: context.colorScheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _hex,
            decoration: const InputDecoration(hintText: '自定义 #RRGGBB'),
            onSubmitted: (_) => _applyCustom(),
          ),
        ],
      ),
    );
  }
}
