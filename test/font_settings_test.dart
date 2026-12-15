import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/font_scale.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/font_settings_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/common.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _size = Size(412, 915);

Widget _host(Settings settings, Widget child) {
  return ChangeNotifierProvider<Settings>.value(
    value: settings,
    child: Consumer<Settings>(
      builder: (context, s, _) => MediaQuery(
        data: const MediaQueryData(
          size: _size,
          padding: EdgeInsets.only(top: 44, bottom: 24),
          viewPadding: EdgeInsets.only(top: 44, bottom: 24),
        ),
        child: PrismApp(
          theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
          textScale: s.fontScale,
          minTextScale: fontScaleMin,
          maxTextScale: fontScaleMax,
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: _size,
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: child,
        ),
      ),
    ),
  );
}

Future<Settings> _settings([Map<String, Object> seed = const {}]) async {
  SharedPreferences.setMockInitialValues(seed);
  return Settings(await SharedPreferences.getInstance());
}

void main() {
  group('FontTuning 数据层与设置持久化', () {
    test('stepFontTuning 步进对齐 5% 并夹住范围', () {
      expect(stepFontTuning(1.0, 1), 1.05);
      expect(stepFontTuning(1.0, -1), 0.95);
      expect(stepFontTuning(1.03, 0), 1.05);
      expect(stepFontTuning(2.0, 0), maxFontTuning);
      expect(stepFontTuning(0.1, 0), minFontTuning);
      expect(stepFontTuning(double.nan, 0), 1.0);
    });

    test('编解码往返，缺失分类自动补齐，非法值安全回退', () {
      final encoded = encodeFontTuning({
        FontCategory.body: const FontTuning(
          scale: 1.15,
          weight: FontWeightChoice.bold,
        ),
      });
      final decoded = decodeFontTuning(encoded);
      expect(decoded[FontCategory.body]!.scale, 1.15);
      expect(decoded[FontCategory.body]!.weight, FontWeightChoice.bold);
      expect(decoded[FontCategory.comment]!.isNeutral, isTrue);
      expect(decoded.length, FontCategory.values.length);

      expect(decodeFontTuning('not json'), defaultFontTuning);
      expect(decodeFontTuning(null), defaultFontTuning);
      expect(
        decodeFontTuning('{"comment":{"scale":9,"weight":"nope"}}')[
                FontCategory.comment]!
            .scale,
        maxFontTuning,
      );
      expect(
        decodeFontTuning('{"comment":{"scale":9,"weight":"nope"}}')[
                FontCategory.comment]!
            .weight,
        FontWeightChoice.inherit,
      );
    });

    test('isDefaultFontTuning 只在所有分类全默认时返回 true', () {
      expect(isDefaultFontTuning(defaultFontTuning), isTrue);
      expect(
        isDefaultFontTuning(
          normalizeFontTuning({
            FontCategory.comment: const FontTuning(scale: 1.1),
          }),
        ),
        isFalse,
      );
    });

    test('shiftFontWeight 按档位偏移并夹紧到 w100..w900', () {
      expect(shiftFontWeight(FontWeight.w400, 0), FontWeight.w400);
      expect(shiftFontWeight(FontWeight.w400, -1), FontWeight.w300);
      expect(shiftFontWeight(FontWeight.w400, 1), FontWeight.w500);
      expect(shiftFontWeight(FontWeight.w400, 2), FontWeight.w600);
      expect(shiftFontWeight(FontWeight.w400, 3), FontWeight.w700);
      expect(shiftFontWeight(FontWeight.w600, 2), FontWeight.w800);
      expect(shiftFontWeight(FontWeight.w700, 5), FontWeight.w900);
      expect(shiftFontWeight(FontWeight.w200, -5), FontWeight.w100);
    });

    test('Settings 持久化全局字号与分类微调，并支持一键重置', () async {
      final settings = await _settings({'font_scale': 1.8});
      expect(settings.fontScale, fontScaleMax);
      expect(isDefaultFontTuning(settings.fontTuning), isTrue);

      settings.applyFontScale(0.95);
      settings.adjustFontTuning(FontCategory.comment, scaleSteps: 2);
      settings.adjustFontTuning(
        FontCategory.author,
        weight: FontWeightChoice.bold,
      );

      expect(settings.fontScale, 0.95);
      expect(settings.tuningOf(FontCategory.comment).scale, 1.1);
      expect(
        settings.tuningOf(FontCategory.author).weight,
        FontWeightChoice.bold,
      );
      expect(settings.tuningOf(FontCategory.body).isNeutral, isTrue);

      final reloaded = Settings(await SharedPreferences.getInstance());
      expect(reloaded.fontScale, 0.95);
      expect(reloaded.tuningOf(FontCategory.comment).scale, 1.1);
      expect(
        reloaded.tuningOf(FontCategory.author).weight,
        FontWeightChoice.bold,
      );

      settings.resetTypography();
      expect(settings.fontScale, 1.0);
      expect(isDefaultFontTuning(settings.fontTuning), isTrue);
      expect(
        (await SharedPreferences.getInstance()).getString('font_tuning'),
        isNull,
      );
    });

    test('formatCount 超过一万按万计数、超过一亿按亿计数', () {
      expect(formatCount(0), '0');
      expect(formatCount(736), '736');
      expect(formatCount(9999), '9999');
      expect(formatCount(10000), '1万');
      expect(formatCount(148347), '14.8万');
      expect(formatCount(1599000), '159.9万');
      expect(formatCount(1600000), '160万');
      expect(formatCount(10000000), '1000万');
      expect(formatCount(125000000), '1.3亿');
    });
  });

  group('FontSettingsPage 分类调节与实时预览', () {
    testWidgets('五类预览独立响应，调正文不影响评论，全部重置归零', (tester) async {
      tester.view.physicalSize = _size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = await _settings();
      await tester.pumpWidget(_host(settings, const FontSettingsPage()));
      await tester.pumpAndSettle();

      expect(find.text('预览'), findsOneWidget);
      expect(find.text('整体字号'), findsOneWidget);
      expect(find.byKey(const ValueKey('font-scale-slider')), findsOneWidget);
      expect(find.text('全部重置'), findsNothing);

      // 预览卡包含博主名 / 正文 / 转发 / 评论 / 楼中楼五类文本。
      expect(find.text('Longquawl'), findsOneWidget);
      expect(
        find.textContaining('深思，快告诉我们答案！', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('我需要七百五十万年来计算这个终极问题的答案。'), findsOneWidget);
      expect(find.text('你们不会喜欢这个答案的。'), findsOneWidget);
      expect(
        find.textContaining('42', findRichText: true),
        findsOneWidget,
      );

      final commentBefore = tester
          .widget<Text>(find.text('你们不会喜欢这个答案的。'))
          .style!
          .fontSize!;
      final retweetBefore = tester
          .widget<Text>(find.text('我需要七百五十万年来计算这个终极问题的答案。'))
          .style!
          .fontSize!;

      // 滚出「评论」分类卡片并点 + 一档（105%）。
      await tester.scrollUntilVisible(
        find.text('评论区一级评论内容'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final commentCard = find.ancestor(
        of: find.text('评论区一级评论内容'),
        matching: find.byType(HoboCard),
      );
      await tester.tap(
        find.descendant(of: commentCard, matching: find.text('+')),
      );
      await tester.pumpAndSettle();

      expect(settings.tuningOf(FontCategory.comment).scale, 1.05);
      expect(find.text('全部重置'), findsOneWidget);

      // 滚回顶部检查预览：只有评论放大，转发保持不变。
      await tester.scrollUntilVisible(
        find.text('你们不会喜欢这个答案的。'),
        -220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final commentAfter = tester
          .widget<Text>(find.text('你们不会喜欢这个答案的。'))
          .style!
          .fontSize!;
      final retweetAfter = tester
          .widget<Text>(find.text('我需要七百五十万年来计算这个终极问题的答案。'))
          .style!
          .fontSize!;
      expect(commentAfter, closeTo(commentBefore * 1.05, 0.01));
      expect(retweetAfter, closeTo(retweetBefore, 0.01));

      // 调博主名字重为「特粗」与全局缩放 1.2，再点「全部重置」。
      settings.adjustFontTuning(
        FontCategory.author,
        weight: FontWeightChoice.bold,
      );
      settings.applyFontScale(1.2);
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(find.text('Longquawl')).style!.fontWeight,
        FontWeight.w700,
      );
      expect(find.text('重置 100%'), findsOneWidget);

      await tester.tap(find.text('全部重置'));
      await tester.pumpAndSettle();

      expect(settings.fontScale, 1.0);
      expect(isDefaultFontTuning(settings.fontTuning), isTrue);
      expect(
        tester.widget<Text>(find.text('Longquawl')).style!.fontWeight,
        FontWeight.w600,
      );
      expect(find.text('全部重置'), findsNothing);
    });

    testWidgets('StatusCard 实时响应正文与转发分类字号和字重', (tester) async {
      final settings = await _settings();
      const status = Status(
        id: 's1',
        mid: 's1',
        textHtml: '主微博正文样例',
        createdAt: '2026-11-29 10:00:00',
        source: 'Hobo',
        user: User(id: 'u1', name: '博主甲'),
        retweeted: Status(
          id: 's2',
          mid: 's2',
          textHtml: '原微博转发样例',
          createdAt: '2026-11-29 09:00:00',
          source: 'Hobo',
          user: User(id: 'u2', name: '原博作者'),
        ),
      );

      await tester.pumpWidget(_host(settings, const StatusCard(status: status)));
      await tester.pump();

      TextStyle styleOf(String text) => tester
          .widget<RichText>(find.textContaining(text, findRichText: true))
          .text
          .style!;

      expect(styleOf('主微博正文样例').fontSize, closeTo(15.0, 0.01));
      expect(styleOf('原微博转发样例').fontSize, closeTo(14.0, 0.01));

      settings.adjustFontTuning(FontCategory.body, scaleSteps: 2);
      settings.adjustFontTuning(
        FontCategory.retweet,
        scaleSteps: -2,
        weight: FontWeightChoice.semibold,
      );
      await tester.pump();

      expect(styleOf('主微博正文样例').fontSize, closeTo(15.0 * 1.1, 0.01));
      expect(styleOf('原微博转发样例').fontSize, closeTo(14.0 * 0.9, 0.01));
      expect(styleOf('原微博转发样例').fontWeight, FontWeight.w600);
    });
  });
}
