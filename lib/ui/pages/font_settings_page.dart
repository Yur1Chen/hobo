import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/font_scale.dart';
import '../../data/settings.dart';
import '../font_tuning.dart';
import '../widgets/app_icon.dart';
import '../widgets/capsule.dart';
import '../widgets/common.dart';

/// 字体与字号：整体缩放 + 博主名 / 正文 / 转发 / 评论 / 楼中楼 分类微调，附实时预览。
///
/// 与 TiebaFrosted 保持同一套调节方案：顶部示例微博与评论对话实时反映五类文字变化，
/// 下方先调全局缩放，再按分类微调字号（85%–135%，5% 一档）与字重（默认/常规/中等/加粗/特粗）。
class FontSettingsPage extends StatelessWidget {
  const FontSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final scheme = context.colorScheme;
    final scalePercent = (settings.fontScale * 100).round();
    final untouched =
        isDefaultFontTuning(settings.fontTuning) &&
        (settings.fontScale - 1.0).abs() < 0.001;

    return HoboPage(
      title: '字体与字号',
      leading: const HoboBackButton(),
      actions: [
        if (!untouched)
          HoboBarAction(
            label: '全部重置',
            onPressed: () {
              HapticFeedback.selectionClick();
              settings.resetTypography();
            },
          ),
      ],
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          pageTopInset(context),
          16,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          const _SectionTitle('预览'),
          _FontPreview(iconShape: settings.iconShape),
          const _SectionTitle('整体字号'),
          HoboCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '全局缩放',
                      style: AppTextStyle.subheadline.of(context).copyWith(
                        color: scheme.onSurface,
                      ),
                    ),
                    const Spacer(),
                    if (scalePercent != 100) ...[
                      PressSurface(
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          settings.applyFontScale(1.0);
                        },
                        shape: AppShape.full,
                        fill: scheme.primary.withValues(alpha: 0.12),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          child: Text(
                            '重置 100%',
                            style: AppTextStyle.caption2.of(context).copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Text(
                      '$scalePercent%',
                      style: AppTextStyle.footnote
                          .of(context, emphasized: true)
                          .toTabular
                          .copyWith(color: scheme.primary),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Slider(
                  key: const ValueKey('font-scale-slider'),
                  value: settings.fontScale.clamp(fontScaleMin, fontScaleMax),
                  min: fontScaleMin,
                  max: fontScaleMax,
                  divisions: fontScaleDivisions,
                  label: '$scalePercent%',
                  onChanged: (value) {
                    final next = normalizeFontScale(value);
                    if ((next - settings.fontScale).abs() >= 0.001) {
                      HapticFeedback.selectionClick();
                    }
                    settings.applyFontScale(next);
                  },
                ),
              ],
            ),
          ),
          const _SectionTitle('分类微调'),
          for (final category in FontCategory.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _CategoryCard(category: category),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
            child: Text(
              '分类字号与全局缩放相乘生效；字重选「默认」时沿用各处原有设计。',
              style: AppTextStyle.caption1.of(context).copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
      child: Text(
        title,
        style: AppTextStyle.footnote
            .of(context, emphasized: true)
            .copyWith(color: context.colorScheme.onSurfaceVariant),
      ),
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({required this.category});

  final FontCategory category;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final scheme = context.colorScheme;
    final tuning = settings.tuningOf(category);
    return HoboCard(
      padding: const EdgeInsets.all(14),
      child: SurfaceScope(
        level: SurfaceLevel.card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        category.label,
                        style: AppTextStyle.body
                            .of(context, emphasized: true)
                            .copyWith(color: scheme.onSurface),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        category.hint,
                        style: AppTextStyle.caption1.of(context).copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _ScaleStepper(
                  label: category.label,
                  value: tuning.scale,
                  onStep: (steps) => settings.adjustFontTuning(
                    category,
                    scaleSteps: steps,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            HoboCapsule<FontWeightChoice>(
              value: tuning.weight,
              onChanged: (choice) =>
                  settings.adjustFontTuning(category, weight: choice),
              segments: const [
                (FontWeightChoice.inherit, '默认'),
                (FontWeightChoice.regular, '常规'),
                (FontWeightChoice.medium, '中等'),
                (FontWeightChoice.semibold, '加粗'),
                (FontWeightChoice.bold, '特粗'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ScaleStepper extends StatelessWidget {
  const _ScaleStepper({
    required this.label,
    required this.value,
    required this.onStep,
  });

  final String label;
  final double value;
  final ValueChanged<int> onStep;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isDefault = (value - 1.0).abs() < 0.001;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _StepButton(
          label: '−',
          semanticsLabel: '减小$label字号',
          onPressed: value > minFontTuning + 0.001 ? () => onStep(-1) : null,
        ),
        SizedBox(
          width: 52,
          child: Text(
            '${(value * 100).round()}%',
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote
                .of(context, emphasized: true)
                .toTabular
                .copyWith(
                  color: isDefault ? scheme.onSurfaceVariant : scheme.primary,
                ),
          ),
        ),
        _StepButton(
          label: '+',
          semanticsLabel: '增大$label字号',
          onPressed: value < maxFontTuning - 0.001 ? () => onStep(1) : null,
        ),
      ],
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.label,
    required this.semanticsLabel,
    required this.onPressed,
  });

  final String label;
  final String semanticsLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticsLabel,
      child: PressSurface(
        onPressed: onPressed == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onPressed!();
              },
        shape: AppShape.full,
        fill: context.raisedSurfaceLevel.colorOf(scheme),
        child: SizedBox.square(
          dimension: 30,
          child: Center(
            child: Text(
              label,
              style: AppTextStyle.headline.of(context).copyWith(
                color: enabled ? scheme.onSurface : scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 排版预览：用示例微博与评论对话把五类文字同时摆出来，改哪一类立刻能看到。
class _FontPreview extends StatelessWidget {
  const _FontPreview({required this.iconShape});

  final AppIconShape iconShape;

  static const _author = 'Longquawl';
  static const _body = '深思，快告诉我们答案！生命、宇宙以及一切的伟大问题到底是什么？';
  static const _retweetAuthor = '@深思';
  static const _retweetBody = '我需要七百五十万年来计算这个终极问题的答案。';
  static const _commentAuthor = '深思';
  static const _commentBody = '你们不会喜欢这个答案的。';

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final authorStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.author,
      emphasized: true,
      fontSize: 15,
      color: scheme.onSurface,
    );
    final bodyStyle = context.tuneText(
      AppTextStyle.body,
      FontCategory.body,
      fontSize: 16,
      height: 1.42,
      color: scheme.onSurface,
    );
    final retweetAuthorStyle = context.tuneText(
      AppTextStyle.caption1,
      FontCategory.author,
      fontSize: 12,
      color: scheme.primary,
    );
    final retweetStyle = context.tuneText(
      AppTextStyle.body,
      FontCategory.retweet,
      fontSize: 14,
      height: 1.4,
      color: scheme.onSurfaceVariant,
    );
    final commentStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.comment,
      fontSize: 15,
      height: 1.45,
      color: scheme.onSurface,
    );
    final metaStyle = AppTextStyle.caption1.of(context).copyWith(
      fontSize: 12,
      color: scheme.onSurfaceVariant,
    );

    return HoboCard(
      padding: const EdgeInsets.all(14),
      child: SurfaceScope(
        level: SurfaceLevel.card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                HoboAppIcon(size: 36, shape: iconShape),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: authorStyle,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '刚刚 · 10:24 · Mambo 客户端',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: metaStyle,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text.rich(
              TextSpan(
                style: bodyStyle,
                children: [
                  const TextSpan(text: _body),
                  TextSpan(
                    text: ' #银河系漫游指南#',
                    style: TextStyle(color: scheme.primary),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: ShapeDecoration(
                color: scheme.surfaceContainerHigh.withValues(alpha: 0.6),
                shape: AppShape.all(AppCorner.md),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_retweetAuthor, style: retweetAuthorStyle),
                  const SizedBox(height: 4),
                  Text(_retweetBody, style: retweetStyle),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              height: 0.5,
              color: scheme.outlineVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text('1楼', style: metaStyle),
                const SizedBox(width: 6),
                Text(_commentAuthor, style: authorStyle),
              ],
            ),
            const SizedBox(height: 6),
            Text(_commentBody, style: commentStyle),
            const SizedBox(height: 10),
            Builder(
              builder: (innerContext) {
                final blockLevel = innerContext.surfaceLevel.next;
                return SurfaceScope(
                  level: blockLevel,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: ShapeDecoration(
                      color: blockLevel.colorOf(scheme),
                      shape: AppShape.all(AppCorner.md),
                    ),
                    child: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _PreviewSubLine(
                          name: 'Longquawl',
                          text: '我们必须知道！现在！',
                        ),
                        SizedBox(height: 6),
                        _PreviewSubLine(
                          name: '深思',
                          text: '好吧，那个伟大问题的答案...42。',
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewSubLine extends StatelessWidget {
  const _PreviewSubLine({required this.name, required this.text});

  final String name;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final subStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.subcomment,
      fontSize: 14,
      height: 1.42,
      color: scheme.onSurface,
    );
    final nameStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.author,
      emphasized: true,
      fontSize: 14,
      height: 1.42,
      color: scheme.primary,
    );
    return Text.rich(
      TextSpan(
        style: subStyle,
        children: [
          TextSpan(text: name, style: nameStyle),
          const TextSpan(text: '：'),
          TextSpan(text: text),
        ],
      ),
    );
  }
}
