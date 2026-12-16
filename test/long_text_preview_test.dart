import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/html_text.dart';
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

const _original = Status(
  id: '7001',
  mid: '7001',
  textHtml: '原博正文',
  createdAt: '',
  source: '',
  user: User(id: 'u0', name: '原博主'),
);

String _segmentsText(List<WeiboSegment> segments) => segments
    .map(
      (segment) => switch (segment) {
        WeiboTextSegment(:final text) => text,
        WeiboLinkSegment(:final text) => text,
        WeiboEmojiSegment(:final alt) => alt,
      },
    )
    .join();

void main() {
  test('stripFullTextHint 兼容全文/展开/展开全文变体并清理尾部省略号', () {
    expect(isTruncatedWeiboHtml('普通正文以全文结尾'), isFalse);
    expect(isTruncatedWeiboHtml('截断预览...<a href="/status/1">展开全文</a>'), isTrue);
    expect(isTruncatedWeiboHtml('截断预览...<a href="/status/1">展开</a>'), isTrue);
    expect(isTruncatedWeiboHtml('截断预览...<span class="expand">展开</span>'), isTrue);
    expect(
      stripFullTextHint('截断预览 ​ ...<span class="expand">展开</span>'),
      '截断预览',
    );
    expect(
      isTruncatedWeiboHtml(
        '<p>截断预览...<span class="expand"><span>展开</span></span></p>',
      ),
      isTrue,
    );
    expect(
      stripFullTextHint('截断预览...<span class="expand"><span>展开</span></span>'),
      '截断预览',
    );
    expect(
      isTruncatedWeiboHtml(
        '<span class="body">截断预览...<span class="expand">展开</span></span>',
      ),
      isTrue,
    );
    expect(
      stripHtml(
        stripFullTextHint(
          '<span class="body">截断预览...<span class="expand">展开</span></span>',
        ),
      ),
      '截断预览',
    );
    // 合法提示后跟空元素/图标仍算尾部标记；后面还有可见文字则不算末尾提示。
    expect(
      isTruncatedWeiboHtml(
        '截断预览...<a href="/status/1">全文</a><span class="icon"></span>',
      ),
      isTrue,
    );
    expect(
      stripFullTextHint(
        '截断预览...<a href="/status/1">全文</a><span class="icon"></span>',
      ),
      '截断预览',
    );
    expect(
      isTruncatedWeiboHtml(
        '截断预览...<a href="/status/1">全文</a><span class="icon">图标</span>',
      ),
      isFalse,
    );
    // 零宽字符无论在提示后还是提示文字里都不能让截断识别失效。
    expect(
      isTruncatedWeiboHtml('截断预览...<span class="expand">展开</span>\u200B'),
      isTrue,
    );
    expect(
      stripFullTextHint('截断预览...<span class="expand">展开</span>\u200B'),
      '截断预览',
    );
    expect(
      isTruncatedWeiboHtml('截断预览...<span class="expand">展\u200B开</span>'),
      isTrue,
    );
    expect(
      isTruncatedWeiboHtml(
        '截断预览...<span class="expand">展&#8203;开</span>&#8203;',
      ),
      isTrue,
    );
    expect(stripFullTextHint('截断预览...<a href="/status/1">展开</a>'), '截断预览');
    expect(stripFullTextHint('截断预览...<a href="/status/1">全文</a>'), '截断预览');
    expect(stripFullTextHint('截断预览…<a href="/status/1">查看全文</a>  \n'), '截断预览');
    expect(stripFullTextHint('没有截断的正文'), '没有截断的正文');
    // 锚点内嵌标签/实体、换行与外层包裹标签都要能识别并清洗。
    expect(
      isTruncatedWeiboHtml(
        '<p>截断预览...<a href="/status/1"><span>全</span>文</a></p>',
      ),
      isTrue,
    );
    expect(
      stripFullTextHint(
        '<p>截断预览...<a href="/status/1"><span>全</span>文</a></p>',
      ),
      '<p>截断预览',
    );
    expect(
      isTruncatedWeiboHtml('截断预览…<a href="/status/1">全文&nbsp;</a><br/>'),
      isTrue,
    );
    expect(stripFullTextHint('截断预览…<a href="/status/1">全\n文</a>'), '截断预览');
    expect(
      stripFullTextHint('截断预览...<br><a href="/status/1">全文</a>'),
      '截断预览',
    );
    expect(
      stripFullTextHint('截断预览...&nbsp;<a href="/status/1">全文</a>'),
      '截断预览',
    );
    expect(
      stripFullTextHint('截断预览...</p><p><a href="/status/1">全文</a></p>'),
      '截断预览',
    );
    expect(
      stripFullTextHint('截断预览&hellip;<a href="/status/1">查看全文</a>'),
      '截断预览',
    );
    // 中间出现的全文链接、后面还有正文的，不算截断。
    expect(isTruncatedWeiboHtml('看<a href="/status/1">全文</a>后面的正文'), isFalse);
  });

  test('Status 解析并持久化 isLongText，plainText 不带尾部全文提示', () {
    final status = Status.from({
      'id': '1',
      'mid': '1',
      'text': '预览...<a href="/status/1">全文</a>',
      'isLongText': true,
      'retweeted_status': {
        'id': '2',
        'mid': '2',
        'text': '原博...<a href="/status/2">全文</a>',
        'isLongText': true,
      },
    });
    expect(status, isNotNull);
    expect(status!.isLongText, isTrue);
    expect(status.retweeted?.isLongText, isTrue);
    expect(status.plainText, '预览');
    expect(status.retweeted?.plainText, '原博');
    final json = status.toJson();
    expect(json['isLongText'], isTrue);
    final roundTrip = Status.from(json);
    expect(roundTrip?.isLongText, isTrue);
    expect(roundTrip?.copyWith(attitudes: 3).isLongText, isTrue);

    final spanPreview = Status.from({
      'id': '3',
      'mid': '3',
      'text': '预览...<span class="expand">展开</span>',
    });
    expect(spanPreview!.plainText, '预览');
  });

  testWidgets('普通正文接口截断预览显示底部查看全文并跳当前详情', (tester) async {
    var opened = false;
    const status = Status(
      id: '5001',
      mid: '5001',
      textHtml: '正文预览内容...<a href="/status/5001">全文</a>',
      createdAt: '',
      source: '',
      user: User(id: 'u1', name: '作者'),
    );
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusCard(
              status: status,
              showActions: false,
              onOpen: () => opened = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final texts = tester.widgetList<WeiboText>(find.byType(WeiboText)).toList();
    expect(texts.single.html, '正文预览内容…');
    expect(texts.single.maxLines, 8);
    expect(
      find.descendant(
        of: find.byType(WeiboText),
        matching: find.textContaining('查看全文', findRichText: true),
      ),
      findsNothing,
    );
    expect(find.text('查看全文'), findsOneWidget);
    await tester.tap(find.text('查看全文'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets('尾部 span.expand 提示与布局溢出统一为卡片下方查看全文', (tester) async {
    var opened = false;
    const status = Status(
      id: '5005',
      mid: '5005',
      textHtml: '正文预览内容 ​ ...<span class="expand">展开</span>',
      createdAt: '',
      source: '',
      user: User(id: 'u1', name: '作者'),
    );
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusCard(
              status: status,
              showActions: false,
              onOpen: () => opened = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final text = tester.widget<WeiboText>(find.byType(WeiboText));
    expect(text.html, '正文预览内容…');
    expect(text.maxLines, 8);
    expect(find.textContaining('展开', findRichText: true), findsNothing);
    expect(find.text('查看全文'), findsOneWidget);
    await tester.tap(find.text('查看全文'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets('普通正文非接口截断但超过 8 行时显示兜底查看全文', (tester) async {
    var opened = false;
    final longText = List.filled(20, '这是一段不会被接口截断但会超过八行限制的正文内容').join();
    final status = Status(
      id: '5002',
      mid: '5002',
      textHtml: longText,
      createdAt: '',
      source: '',
      user: const User(id: 'u1', name: '作者'),
    );
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusCard(
              status: status,
              showActions: false,
              onOpen: () => opened = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('查看全文'), findsOneWidget);
    await tester.tap(find.text('查看全文'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets('接口截断预览清洗后为空仍保留查看全文入口', (tester) async {
    var opened = false;
    const status = Status(
      id: '5004',
      mid: '5004',
      textHtml: '<a href="/status/5004">全文</a>',
      createdAt: '',
      source: '',
      user: User(id: 'u1', name: '作者'),
    );
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusCard(
              status: status,
              showActions: false,
              onOpen: () => opened = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(WeiboText), findsNothing);
    expect(
      find.descendant(
        of: find.byType(WeiboText),
        matching: find.textContaining('查看全文', findRichText: true),
      ),
      findsNothing,
    );
    expect(find.text('查看全文'), findsOneWidget);
    await tester.tap(find.text('查看全文'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets('详情态截断预览保留省略号但不显示查看全文入口', (tester) async {
    const status = Status(
      id: '5006',
      mid: '5006',
      textHtml: '正文预览内容...<a href="/status/5006">全文</a>',
      createdAt: '',
      source: '',
      user: User(id: 'u1', name: '作者'),
    );
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusCard(
              status: status,
              detail: true,
              showActions: false,
              onOpen: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final text = tester.widget<WeiboText>(find.byType(WeiboText));
    expect(text.html, '正文预览内容…');
    expect(text.maxLines, 400);
    expect(find.text('查看全文'), findsNothing);
  });

  testWidgets('快照模式不显示查看全文入口', (tester) async {
    const status = Status(
      id: '5003',
      mid: '5003',
      textHtml: '正文预览内容...<a href="/status/5003">全文</a>',
      createdAt: '',
      source: '',
      user: User(id: 'u1', name: '作者'),
    );
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusCard(
              status: status,
              showActions: false,
              snapshot: true,
              onOpen: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('查看全文'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(WeiboText),
        matching: find.textContaining('查看全文', findRichText: true),
      ),
      findsNothing,
    );
    final text = tester.widget<WeiboText>(find.byType(WeiboText));
    expect(text.html, '正文预览内容…');
    expect(text.maxLines, 8);
  });

  testWidgets('详情页转发链完整展示不再按 6 行截断且不显示入口', (tester) async {
    final longA = '甲层很长的一段转发评论内容，用来验证详情页里不会被截成六行，' * 4;
    final longB = '乙层很长的一段转发评论内容，用来验证详情页里不会被截成六行，' * 4;
    final status = Status(
      id: '6001',
      mid: '6001',
      textHtml:
          '转发理由//<a href="/n/甲">@甲</a>:$longA'
          '//<a href="/n/乙">@乙</a>:$longB',
      createdAt: '',
      source: '',
      user: const User(id: 'u1', name: '转发者'),
      retweeted: _original,
    );
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusCard(
              status: status,
              detail: true,
              showActions: false,
              onOpen: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('收起中间转发'), findsNothing);
    expect(find.text('查看全文'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(WeiboText),
        matching: find.textContaining('查看全文', findRichText: true),
      ),
      findsNothing,
    );
    final segmentTexts = tester
        .widgetList<WeiboText>(find.byType(WeiboText))
        .where((text) => text.segments != null)
        .toList();
    expect(segmentTexts, isNotEmpty);
    expect(segmentTexts.every((text) => text.maxLines == 400), isTrue);
  });

  testWidgets('信息流转发链接口截断预览只给一个查看全文并跳当前详情', (tester) async {
    var opened = false;
    const status = Status(
      id: '6002',
      mid: '6002',
      textHtml:
          '转发理由//<a href="/n/甲">@甲</a>:第一层的内容...'
          '<a href="/status/6002">全文</a>',
      createdAt: '',
      source: '',
      user: User(id: 'u1', name: '转发者'),
      retweeted: _original,
    );
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusCard(
              status: status,
              showActions: false,
              onOpen: () => opened = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final segmentTexts = tester
        .widgetList<WeiboText>(find.byType(WeiboText))
        .where((text) => text.segments != null)
        .map((text) => _segmentsText(text.segments!))
        .toList();
    expect(segmentTexts, ['转发理由', '第一层的内容…']);
    expect(segmentTexts.where((text) => text.endsWith('…')).length, 1);
    expect(
      find.descendant(
        of: find.byType(WeiboText),
        matching: find.textContaining('查看全文', findRichText: true),
      ),
      findsNothing,
    );
    expect(find.text('查看全文'), findsOneWidget);
    await tester.tap(find.text('查看全文'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets('纯转发短 hop 截断预览仍有省略号与唯一查看全文入口', (tester) async {
    var opened = false;
    const status = Status(
      id: '6007',
      mid: '6007',
      textHtml:
          '转发微博//<a href="/n/甲">@甲</a>:短内容...'
          '<a href="/status/6007">全文</a>',
      createdAt: '',
      source: '',
      user: User(id: 'u1', name: '转发者'),
      retweeted: _original,
    );
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusCard(
              status: status,
              showActions: false,
              onOpen: () => opened = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('转发微博', findRichText: true), findsNothing);
    final segmentTexts = tester
        .widgetList<WeiboText>(find.byType(WeiboText))
        .where((text) => text.segments != null)
        .map((text) => _segmentsText(text.segments!))
        .toList();
    expect(segmentTexts, ['短内容…']);
    expect(find.text('查看全文'), findsOneWidget);
    await tester.tap(find.text('查看全文'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets('带原博但无中间 hop 的截断预览省略号落在 lead 末尾', (tester) async {
    var opened = false;
    const status = Status(
      id: '6008',
      mid: '6008',
      textHtml:
          '转发理由...'
          '<a href="/status/6008">全文</a>',
      createdAt: '',
      source: '',
      user: User(id: 'u1', name: '转发者'),
      retweeted: _original,
    );
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusCard(
              status: status,
              showActions: false,
              onOpen: () => opened = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final segmentTexts = tester
        .widgetList<WeiboText>(find.byType(WeiboText))
        .where((text) => text.segments != null)
        .map((text) => _segmentsText(text.segments!))
        .toList();
    expect(segmentTexts, ['转发理由…']);
    expect(find.text('查看全文'), findsOneWidget);
    await tester.tap(find.text('查看全文'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets('完整转发链 lead 与 hop 同时溢出时只显示一个查看全文', (tester) async {
    var opened = false;
    final longLead = '当前博主很长的一段转发语，用来验证 lead 会超过八行限制，' * 8;
    final longHop = '中间转发层很长的一段评论，用来验证 hop 会超过六行限制，' * 8;
    final status = Status(
      id: '6003',
      mid: '6003',
      textHtml: '$longLead//<a href="/n/甲">@甲</a>:$longHop',
      createdAt: '',
      source: '',
      user: const User(id: 'u1', name: '转发者'),
      retweeted: _original,
    );
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusCard(
              status: status,
              showActions: false,
              onOpen: () => opened = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('查看全文'), findsOneWidget);
    await tester.tap(find.text('查看全文'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets('转发微博截断预览清洗后当前正文为空/纯转发噪音时仍保留查看全文', (tester) async {
    var opened = false;
    const status = Status(
      id: '6004',
      mid: '6004',
      textHtml: '转发微博...<a href="/status/6004">全文</a>',
      createdAt: '',
      source: '',
      user: User(id: 'u1', name: '转发者'),
      retweeted: _original,
    );
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusCard(
              status: status,
              showActions: false,
              onOpen: () => opened = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('查看全文'), findsOneWidget);
    await tester.tap(find.text('查看全文'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets('转发链截断预览重建时复用省略号 segments 列表', (tester) async {
    const status = Status(
      id: '6009',
      mid: '6009',
      textHtml:
          '转发理由//<a href="/n/甲">@甲</a>:短内容...'
          '<a href="/status/6009">全文</a>',
      createdAt: '',
      source: '',
      user: User(id: 'u1', name: '转发者'),
      retweeted: _original,
    );
    Widget build() => _host(
      Center(
        child: SizedBox(
          width: 360,
          child: StatusCard(
            status: status,
            showActions: false,
            onOpen: () {},
          ),
        ),
      ),
    );
    List<List<WeiboSegment>> capture() => tester
        .widgetList<WeiboText>(find.byType(WeiboText))
        .where((text) => text.segments != null)
        .map((text) => text.segments!)
        .toList();

    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    final first = capture();
    expect(first.length, 2);

    await tester.pumpWidget(build());
    await tester.pump();
    final second = capture();
    expect(second.length, first.length);
    for (var i = 0; i < first.length; i++) {
      expect(identical(first[i], second[i]), isTrue);
    }
  });

  testWidgets('转发链展开后 hop 溢出显示入口，收起后入口消失', (tester) async {
    final longHop = '第二层很长的一段转发评论，用来验证展开后溢出并出现查看全文，' * 8;
    final status = Status(
      id: '6005',
      mid: '6005',
      textHtml: '转发理由//<a href="/n/甲">@甲</a>:短评论//<a href="/n/乙">@乙</a>:$longHop',
      createdAt: '',
      source: '',
      user: const User(id: 'u1', name: '转发者'),
      retweeted: _original,
    );
    await tester.pumpWidget(
      _host(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusCard(
              status: status,
              showActions: false,
              onOpen: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('查看全文'), findsNothing);

    await tester.tap(find.text('展开其余 1 层转发'));
    await tester.pumpAndSettle();
    expect(find.text('查看全文'), findsOneWidget);

    await tester.tap(find.text('收起中间转发'));
    await tester.pumpAndSettle();
    expect(find.text('查看全文'), findsNothing);
  });

  testWidgets('WeiboText segments 变化后重新上报溢出状态', (tester) async {
    final reports = <bool>[];
    Widget build(List<WeiboSegment> segments) => _host(
      Center(
        child: SizedBox(
          width: 120,
          child: WeiboText.segments(
            segments: segments,
            maxLines: 2,
            onOverflowChanged: reports.add,
          ),
        ),
      ),
    );
    await tester.pumpWidget(build(const [WeiboTextSegment('短文本')]));
    await tester.pumpAndSettle();
    expect(reports, [false]);
    reports.clear();
    await tester.pumpWidget(
      build([WeiboTextSegment('这是一段很长很长的文本内容，会超过两行显示限制' * 3)]),
    );
    await tester.pumpAndSettle();
    expect(reports, isNotEmpty);
    expect(reports.last, isTrue);
  });
}
