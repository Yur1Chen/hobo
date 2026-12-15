import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/image_viewer_page.dart';
import 'package:hobo/ui/routes.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late Repo repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('hobo_viewer_test_');
    settings = Settings(prefs);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
  });

  tearDown(() {
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('同一张图在主贴与转发块里分配互不冲突的 Hero tag', () {
    const pic = Pic(
      thumb: 'https://wx1.sinaimg.cn/orj360/same.jpg',
      large: 'https://wx1.sinaimg.cn/large/same.jpg',
    );
    final a = pic.withHeroTag('s:100#0:${picHeroTag(pic)}');
    final b = pic.withHeroTag('rt:100:200#0:${picHeroTag(pic)}');
    expect(picHeroTag(a), isNot(equals(picHeroTag(b))));
    expect(picHeroTag(pic), 'hobo-pic:https://wx1.sinaimg.cn/orj360/same.jpg');
  });

  Widget wrapHost(Widget home) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        Provider.value(value: store),
        ChangeNotifierProvider.value(value: tags),
        ChangeNotifierProvider.value(value: repo),
      ],
      child: PrismApp(
        theme: hoboTheme(brightness: Brightness.dark, accentArgb: 0),
        localizationsDelegates: HoboUiLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, inner) => ViewScope(
          size: MediaQuery.sizeOf(context),
          isMobile: true,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: SingleChildScrollView(child: home),
      ),
    );
  }

  Status buildQuotedStatus() {
    const mainPic = Pic(thumb: '', large: '', width: 800, height: 600);
    const retweetPic = Pic(thumb: '', large: '', width: 800, height: 600);
    return Status(
      id: '500',
      mid: '500',
      textHtml: '主贴正文',
      createdAt: '',
      source: '',
      media: const [StatusMedia.pic(mainPic)],
      retweeted: const Status(
        id: '600',
        mid: '600',
        textHtml: '原博正文',
        createdAt: '',
        source: '',
        media: [StatusMedia.pic(retweetPic)],
      ),
    );
  }

  testWidgets('列表态与详情态的 Hero tag 互不相交，详情页点图仍可衔接看图页', (tester) async {
    final status = buildQuotedStatus();

    await tester.pumpWidget(
      wrapHost(
        StatusCard(status: status, detail: false, showActions: false),
      ),
    );
    await tester.pumpAndSettle();
    final listTags = tester
        .widgetList<Hero>(find.byType(Hero))
        .map((hero) => hero.tag)
        .toSet();
    expect(listTags.length, 2, reason: '主贴与转发原博各应有一张图的 Hero');

    await tester.pumpWidget(
      wrapHost(
        StatusCard(status: status, detail: true, showActions: false),
      ),
    );
    await tester.pumpAndSettle();
    final detailTags = tester
        .widgetList<Hero>(find.byType(Hero))
        .map((hero) => hero.tag)
        .toSet();
    expect(detailTags.length, 2, reason: '主贴与转发原博各应有一张图的 Hero');
    expect(listTags.intersection(detailTags), isEmpty);

    List<Pic>? tappedPics;
    await tester.pumpWidget(
      wrapHost(
        StatusCard(
          status: status,
          detail: true,
          showActions: false,
          onImage: (pics, index) => tappedPics = pics,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final renderedDetailTags = tester
        .widgetList<Hero>(find.byType(Hero))
        .map((hero) => hero.tag)
        .toSet();
    await tester.tap(find.byType(Hero).first);
    await tester.pumpAndSettle();

    expect(tappedPics, isNotNull);
    expect(tappedPics, isNotEmpty);
    for (final pic in tappedPics!) {
      expect(renderedDetailTags, contains(picHeroTag(pic)));
    }
  });

  testWidgets('独立转发块在列表态与详情态的 Hero tag 互不相交', (tester) async {
    const quoted = Status(
      id: '600',
      mid: '600',
      textHtml: '原博正文',
      createdAt: '',
      source: '',
      media: [
        StatusMedia.pic(Pic(thumb: '', large: '', width: 800, height: 600)),
      ],
    );

    await tester.pumpWidget(
      wrapHost(RetweetBlock(status: quoted, detail: false)),
    );
    await tester.pumpAndSettle();
    final listTags = tester
        .widgetList<Hero>(find.byType(Hero))
        .map((hero) => hero.tag)
        .toSet();
    expect(listTags, isNotEmpty);

    await tester.pumpWidget(
      wrapHost(RetweetBlock(status: quoted, detail: true)),
    );
    await tester.pumpAndSettle();
    final detailTags = tester
        .widgetList<Hero>(find.byType(Hero))
        .map((hero) => hero.tag)
        .toSet();
    expect(detailTags, isNotEmpty);
    expect(listTags.intersection(detailTags), isEmpty);
  });

  testWidgets('看图页走半透明路由展开，支持垂直下拉关闭与短拉回弹', (tester) async {
    const pics = [
      Pic(thumb: '', large: '', width: 800, height: 600, heroTag: 'test-pic-0'),
    ];
    final route = ImageViewerRoute(pics: pics, initialIndex: 0);
    expect(route.opaque, isFalse);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          Provider.value(value: store),
          ChangeNotifierProvider.value(value: tags),
          ChangeNotifierProvider.value(value: repo),
        ],
        child: PrismApp(
          theme: hoboTheme(brightness: Brightness.dark, accentArgb: 0),
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: Builder(
            builder: (context) => Center(
              child: GestureDetector(
                onTap: () => openImages(context, pics: pics),
                child: const Text('打开看图'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 打开看图页
    await tester.tap(find.text('打开看图'));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsOneWidget);
    expect(find.text('1 / 1'), findsOneWidget);

    // 短距离下拉应回弹，不关闭看图页
    await tester.drag(find.byType(ImageViewerPage), const Offset(0, 40));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsOneWidget);

    // 超过阈值下拉直接收起关闭
    await tester.drag(find.byType(ImageViewerPage), const Offset(0, 220));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsNothing);
    expect(find.text('打开看图'), findsOneWidget);
  });
}
