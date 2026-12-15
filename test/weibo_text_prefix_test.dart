import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/html_text.dart';
import 'package:hobo/ui/widgets/weibo_text.dart';

void main() {
  testWidgets('prefixSpans 同长度但内容变化时 WeiboText 会重建 span', (tester) async {
    final segments = List<WeiboSegment>.unmodifiable([
      const WeiboTextSegment('正文'),
    ]);
    Widget host(String name) => Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: const MediaQueryData(size: Size(400, 800)),
        child: Center(
          child: WeiboText.segments(
            segments: segments,
            prefixSpans: [TextSpan(text: '$name ')],
          ),
        ),
      ),
    );

    await tester.pumpWidget(host('甲'));
    Text text() => tester.widget<Text>(find.byType(Text));
    expect(text().textSpan!.toPlainText(), startsWith('甲 '));

    await tester.pumpWidget(host('乙'));
    expect(text().textSpan!.toPlainText(), startsWith('乙 '));
  });
}
