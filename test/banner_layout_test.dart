import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:prism_ui/prism_ui.dart';

void main() {
  Widget buildHost({
    required ValueSetter<BuildContext> onContext,
    required VoidCallback onBackTap,
    required VoidCallback onRightTap,
  }) {
    return PrismApp(
      theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
      localizationsDelegates: HoboUiLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      locale: const Locale('zh', 'CN'),
      builder: (context, inner) => ViewScope(
        size: MediaQuery.sizeOf(context),
        isMobile: true,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Builder(
        builder: (context) {
          onContext(context);
          return Stack(
            children: [
              Positioned(
                top: 4,
                left: 8,
                width: 48,
                height: 48,
                child: GestureDetector(
                  key: const ValueKey('top-back-btn'),
                  behavior: HitTestBehavior.opaque,
                  onTap: onBackTap,
                  child: const SizedBox.expand(),
                ),
              ),
              Positioned(
                top: 4,
                right: 8,
                width: 48,
                height: 48,
                child: GestureDetector(
                  key: const ValueKey('top-right-btn'),
                  behavior: HitTestBehavior.opaque,
                  onTap: onRightTap,
                  child: const SizedBox.expand(),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  testWidgets('短提示横幅按内容收缩居中，左右保留充足点击空间且不遮挡返回键与右侧按钮', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    late BuildContext hostContext;
    var backTapped = 0;
    var rightTapped = 0;

    await tester.pumpWidget(
      buildHost(
        onContext: (ctx) => hostContext = ctx,
        onBackTap: () => backTapped++,
        onRightTap: () => rightTapped++,
      ),
    );
    await tester.pumpAndSettle();

    BannerHost.maybeOf(hostContext)!.show('已复制');
    await tester.pump(const Duration(milliseconds: 500));

    final surfaceFinder = find.ancestor(
      of: find.text('已复制'),
      matching: find.byType(Surface),
    );
    expect(surfaceFinder, findsOneWidget);
    final rect = tester.getRect(surfaceFinder);
    expect(rect.width, lessThan(200));
    expect(rect.left, greaterThanOrEqualTo(64));
    expect(rect.right, lessThanOrEqualTo(390 - 64));

    // 横幅显示期间，左上返回键与右上按钮均可直接点击穿透。
    await tester.tap(find.byKey(const ValueKey('top-back-btn')));
    await tester.tap(find.byKey(const ValueKey('top-right-btn')));
    expect(backTapped, 1);
    expect(rightTapped, 1);

    // 推进定时关闭，避免挂起 Timer。
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('长提示横幅同样保留左右 64dp 安全边距，返回键与右侧按钮仍可正常点击', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    late BuildContext hostContext;
    var backTapped = 0;
    var rightTapped = 0;

    await tester.pumpWidget(
      buildHost(
        onContext: (ctx) => hostContext = ctx,
        onBackTap: () => backTapped++,
        onRightTap: () => rightTapped++,
      ),
    );
    await tester.pumpAndSettle();

    const longText = '保存卡片失败：这是一条非常长的错误提示文案，用于验证超长文案自动换行但绝不遮挡左右按钮';
    BannerHost.maybeOf(hostContext)!.show(longText, level: BannerLevel.error);
    await tester.pump(const Duration(milliseconds: 500));

    final surfaceFinder = find.ancestor(
      of: find.text(longText),
      matching: find.byType(Surface),
    );
    expect(surfaceFinder, findsOneWidget);
    final rect = tester.getRect(surfaceFinder);
    expect(rect.left, greaterThanOrEqualTo(64 - 0.1));
    expect(rect.right, lessThanOrEqualTo(390 - 64 + 0.1));

    await tester.tap(find.byKey(const ValueKey('top-back-btn')));
    await tester.tap(find.byKey(const ValueKey('top-right-btn')));
    expect(backTapped, 1);
    expect(rightTapped, 1);

    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
  });
}
