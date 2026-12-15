import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/widgets/chrome_reveal.dart';

void main() {
  testWidgets('HoboChromeReveal 跟手位移、松手吸附、防误触与 Offstage', (tester) async {
    final chrome = ChromeController();
    addTearDown(chrome.dispose);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(400, 800)),
          child: Align(
            alignment: Alignment.topCenter,
            child: HoboChromeReveal(
              chrome: chrome,
              hiddenOffset: const Offset(0, -1),
              child: const SizedBox(width: 400, height: 56),
            ),
          ),
        ),
      ),
    );
    expect(tester.widget<Offstage>(find.byType(Offstage)).offstage, isFalse);
    expect(
      tester.widget<IgnorePointer>(find.byType(IgnorePointer)).ignoring,
      isFalse,
    );

    chrome.dragReveal(44); // 进度 0.5：顶栏只滑走一半
    await tester.pump();
    final half = tester
        .widget<FractionalTranslation>(find.byType(FractionalTranslation))
        .translation;
    expect(half.dx, 0);
    expect(half.dy, closeTo(-0.5, 1e-9));

    chrome.dragReveal(10); // 进度 < 0.5：收起过半后屏蔽点击防误触
    await tester.pump();
    expect(
      tester.widget<IgnorePointer>(find.byType(IgnorePointer)).ignoring,
      isTrue,
    );

    chrome.releaseReveal(); // 下滑方向 → 吸附到隐藏
    await tester.pumpAndSettle();
    expect(tester.widget<Offstage>(find.byType(Offstage)).offstage, isTrue);

    chrome.showChrome(); // 显式复位 → 吸附回完全显示
    await tester.pumpAndSettle();
    expect(tester.widget<Offstage>(find.byType(Offstage)).offstage, isFalse);
    expect(
      tester.widget<IgnorePointer>(find.byType(IgnorePointer)).ignoring,
      isFalse,
    );
    final shown = tester
        .widget<FractionalTranslation>(find.byType(FractionalTranslation))
        .translation;
    expect(shown, Offset.zero);
  });

  testWidgets('吸附动画中途挂载的新 HoboChromeReveal 会接管到目标', (tester) async {
    final chrome = ChromeController();
    addTearDown(chrome.dispose);

    Widget host({required bool withSecond}) {
      Widget reveal(Key key) => HoboChromeReveal(
        key: key,
        chrome: chrome,
        hiddenOffset: const Offset(0, -1),
        child: const SizedBox(width: 400, height: 56),
      );
      return Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(400, 800)),
          child: Stack(
            children: [
              reveal(const ValueKey('first')),
              if (withSecond) reveal(const ValueKey('second')),
            ],
          ),
        ),
      );
    }

    await tester.pumpWidget(host(withSecond: false));
    chrome.dragReveal(44); // 进度 0.5
    await tester.pump();
    chrome.releaseReveal(); // 下滑方向 → 吸附到隐藏
    await tester.pump(const Duration(milliseconds: 40));
    await tester.pumpWidget(host(withSecond: true));
    await tester.pumpAndSettle();

    final offstages = tester.widgetList<Offstage>(find.byType(Offstage));
    expect(offstages.length, 2);
    expect(offstages.every((widget) => widget.offstage), isTrue);
  });

  testWidgets('静音期间由另一个实例完成吸附，恢复 TickerMode 后直接对齐不重播', (
    tester,
  ) async {
    final chrome = ChromeController();
    addTearDown(chrome.dispose);

    Widget host({required bool muted}) {
      Widget reveal(Key key) => HoboChromeReveal(
        key: key,
        chrome: chrome,
        hiddenOffset: const Offset(0, -1),
        child: const SizedBox(width: 400, height: 56),
      );
      return Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(400, 800)),
          child: Stack(
            children: [
              TickerMode(
                enabled: !muted,
                child: reveal(const ValueKey('muted-hdr')),
              ),
              reveal(const ValueKey('always-on-dock')),
            ],
          ),
        ),
      );
    }

    await tester.pumpWidget(host(muted: true));
    chrome.dragReveal(44); // 0.5
    await tester.pump();
    chrome.releaseReveal(); // 下滑方向 → 吸附到隐藏
    await tester.pumpAndSettle();

    // 未静音实例把控制器进度推到 0；静音实例的视觉进度仍停在旧值。
    final before = tester
        .widgetList<Offstage>(find.byType(Offstage))
        .map((w) => w.offstage)
        .toList();
    expect(before.where((e) => e).length, 1);

    await tester.pumpWidget(host(muted: false));
    await tester.pump();

    final after = tester.widgetList<Offstage>(find.byType(Offstage));
    expect(after.every((w) => w.offstage), isTrue);
  });
}
