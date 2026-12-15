import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/widgets/chrome_reveal.dart';

void main() {
  testWidgets('HoboChromeReveal 跟手位移、松手吸附与 Offstage', (tester) async {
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

    chrome.dragReveal(30); // 进度 0.5：顶栏只滑走一半
    await tester.pump();
    final half = tester
        .widget<FractionalTranslation>(find.byType(FractionalTranslation))
        .translation;
    expect(half.dx, 0);
    expect(half.dy, closeTo(-0.5, 1e-9));

    chrome.releaseReveal(); // 正好一半不算超过 → 吸附到隐藏
    await tester.pumpAndSettle();
    expect(tester.widget<Offstage>(find.byType(Offstage)).offstage, isTrue);

    chrome.showChrome(); // 显式复位 → 吸附回完全显示
    await tester.pumpAndSettle();
    expect(tester.widget<Offstage>(find.byType(Offstage)).offstage, isFalse);
    final shown = tester
        .widget<FractionalTranslation>(find.byType(FractionalTranslation))
        .translation;
    expect(shown, Offset.zero);
  });
}
