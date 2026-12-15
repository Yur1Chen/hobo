import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:hobo/ui/widgets/weibo_text.dart';
import 'package:prism_ui/prism_ui.dart';

Widget _host(Widget child) {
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
    home: child,
  );
}

Status _quoted(String textHtml) => Status(
  id: '9001',
  mid: '9001',
  textHtml: textHtml,
  createdAt: '',
  source: '',
  user: const User(id: '2', name: '原博主'),
);

WeiboText _quoteText(WidgetTester tester) {
  return tester.widget<WeiboText>(
    find.descendant(
      of: find.byType(RetweetBlock),
      matching: find.byType(WeiboText),
    ),
  );
}

const _longFullHtml =
    '上周，我们收回了此前因操作失误而误发至部分玩家账户中的使命召唤点数，这是一段很长的引用正文。\n\n'
    '此次错误完全由我们造成，我们很快意识到此前对此事的处理方式并不妥当，并且还需要补充更多说明。\n\n'
    '为弥补此次失误，我们将向所有受影响的玩家返还此前误发并回收的奖励使命召唤点数，并额外赠送十次免费通行证越级，以补偿此次事件给大家带来的不便。\n\n'
    '请重新启动游戏，即可查看更新后的使命召唤点数。感谢各位特遣队员的支持与理解！';

const _longPreviewHtml =
    '上周，我们收回了此前因操作失误而误发至部分玩家账户中的使命召唤点数，这是一段被接口截断的预览正文。\n\n'
    '此次错误完全由我们造成，我们很快意识到此前对此事的处理方式并不妥当，并且还需要补充更多说明。\n\n'
    '为弥补此次失误，我们将向所有受影响的玩家返还此前误发并回收的奖励使命召唤点数 ...'
    '<a href="/status/9001">全文</a>';

void main() {
  testWidgets('引用正文超出限制时出现展开全文，点击原地展开并可收起', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: RetweetBlock(
              status: _quoted(_longFullHtml),
              onOpen: () => opened = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('展开全文'), findsOneWidget);
    expect(_quoteText(tester).maxLines, 6);

    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();

    expect(opened, isFalse);
    expect(find.text('展开全文'), findsNothing);
    expect(find.text('收起'), findsOneWidget);
    expect(_quoteText(tester).maxLines, 400);

    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.text('展开全文'), findsOneWidget);
    expect(_quoteText(tester).maxLines, 6);
  });

  testWidgets('截断预览即使不溢出也显示展开全文', (tester) async {
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: RetweetBlock(
              status: _quoted('短预览...<a href="/status/9001">全文</a>'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('展开全文'), findsOneWidget);
  });

  testWidgets('短引用不显示展开全文', (tester) async {
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: RetweetBlock(status: _quoted('一句简短的转发原文。')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('展开全文'), findsNothing);
  });

  testWidgets('截断预览点击展开会回源全文并原地替换', (tester) async {
    var loadedId = '';
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: RetweetBlock(
              status: _quoted(_longPreviewHtml),
              loadFullText: (id) async {
                loadedId = id;
                return _longFullHtml;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('展开全文'), findsOneWidget);
    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();

    expect(loadedId, '9001');
    expect(find.text('收起'), findsOneWidget);
    expect(_quoteText(tester).html, _longFullHtml);
  });

  testWidgets('回源失败时退回打开原博详情', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: RetweetBlock(
              status: _quoted(_longPreviewHtml),
              onOpen: () => opened = true,
              loadFullText: (id) async => throw StateError('network'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();

    expect(opened, isTrue);
    expect(find.text('展开全文'), findsOneWidget);
  });

  testWidgets('详情页引用块直接展示完整正文且不出现展开全文', (tester) async {
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: RetweetBlock(
              status: _quoted(_longFullHtml),
              detail: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('展开全文'), findsNothing);
    expect(_quoteText(tester).maxLines, 400);
    expect(_quoteText(tester).html, _longFullHtml);
  });

  testWidgets('详情页遇到截断预览时自动回源完整正文', (tester) async {
    var loadedId = '';
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: RetweetBlock(
              status: _quoted(_longPreviewHtml),
              detail: true,
              loadFullText: (id) async {
                loadedId = id;
                return _longFullHtml;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(loadedId, '9001');
    expect(find.text('展开全文'), findsNothing);
    expect(find.text('正在展开全文…'), findsNothing);
    expect(_quoteText(tester).html, _longFullHtml);
  });

  testWidgets('详情页截断引用块在全文就位前不铺配图且无 AnimatedSize，就位后同帧出现', (
    tester,
  ) async {
    final completer = Completer<String?>();
    const quotedWithPic = Status(
      id: '9002',
      mid: '9002',
      textHtml: _longPreviewHtml,
      createdAt: '',
      source: '',
      user: User(id: 'u1', name: '原博主'),
      media: [StatusMedia.pic(Pic(thumb: '', large: '', width: 800, height: 600))],
    );
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: RetweetBlock(
              status: quotedWithPic,
              detail: true,
              loadFullText: (_) => completer.future,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(AnimatedSize), findsNothing);
    expect(find.text('正在展开全文…'), findsOneWidget);
    expect(find.byType(StatusMediaView), findsNothing);

    completer.complete(_longFullHtml);
    await tester.pumpAndSettle();

    expect(find.text('正在展开全文…'), findsNothing);
    expect(_quoteText(tester).html, _longFullHtml);
    expect(find.byType(StatusMediaView), findsOneWidget);
  });
}
