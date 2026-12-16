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

  Widget wrapViewerPage(Widget page) {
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
        home: page,
      ),
    );
  }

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

  const galleryPics = [
    Pic(thumb: '', large: '', width: 800, height: 600, heroTag: 'g0'),
    Pic(thumb: '', large: '', width: 800, height: 600, heroTag: 'g1'),
    Pic(thumb: '', large: '', width: 800, height: 600, heroTag: 'g2'),
  ];

  Future<void> swipeWithLargeFirstMove(WidgetTester tester) async {
    await tester.pumpWidget(
      wrapViewerPage(const ImageViewerPage(pics: galleryPics)),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);

    final g = await tester.startGesture(const Offset(760, 300));
    // 首段一次移动 300px，超过触摸 panSlop(36)；旧逻辑会让 InteractiveViewer
    // 的 ScaleGestureRecognizer 先赢走手势，PageView 完全无法翻页。
    await g.moveBy(const Offset(-300, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g.moveBy(const Offset(-300, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g.moveBy(const Offset(-140, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g.up();
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);
  }

  testWidgets('多图看图页首段大位移横滑仍能翻页', (tester) async {
    await swipeWithLargeFirstMove(tester);
  });

  testWidgets('未放大时保留双指缩放，放大后交给 InteractiveViewer 平移', (tester) async {
    await tester.pumpWidget(
      wrapViewerPage(const ImageViewerPage(pics: galleryPics)),
    );
    await tester.pumpAndSettle();
    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer).first,
    );
    final controller = viewer.transformationController!;

    final g1 = await tester.startGesture(const Offset(300, 300), pointer: 1);
    final g2 = await tester.startGesture(const Offset(500, 300), pointer: 2);
    // 连续捏合跨过 1.03 的缩放门槛：MediaQuery 切换不能重建 InteractiveViewer，
    // 否则进行中的捏合手势会被打断、停在门槛附近。
    for (var i = 0; i < 6; i++) {
      await g1.moveBy(const Offset(-15, 0));
      await g2.moveBy(const Offset(15, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(controller.value.getMaxScaleOnAxis(), greaterThan(1.5));
    await g1.up();
    await g2.up();
    await tester.pumpAndSettle();

    // 放大后应锁住翻页，单指拖动由 InteractiveViewer 平移图片。
    final before = controller.value.getTranslation();
    await tester.dragFrom(const Offset(400, 300), const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
    final after = controller.value.getTranslation();
    expect((after - before).length, greaterThan(0.5));
  });

  testWidgets('PageView 半偏移时只让当前页 Hero 参与返回动画', (tester) async {
    const status = Status(
      id: '777',
      mid: '777',
      textHtml: '多图微博',
      createdAt: '',
      source: '',
      media: [
        StatusMedia.pic(Pic(thumb: '', large: '', width: 800, height: 600)),
        StatusMedia.pic(Pic(thumb: '', large: '', width: 800, height: 600)),
        StatusMedia.pic(Pic(thumb: '', large: '', width: 800, height: 600)),
      ],
    );
    await tester.pumpWidget(
      wrapHost(
        Builder(
          builder: (context) => Center(
            child: SizedBox(
              width: 360,
              child: StatusCard(
                status: status,
                showActions: false,
                onImage: (pics, index) =>
                    openImages(context, pics: pics, index: index),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Hero).first);
    await tester.pumpAndSettle();

    // 模拟系统边缘返回手势曾被 PageView 识别：页面停在两页之间，两页同时挂载。
    final page = tester.widget<PageView>(find.byType(PageView));
    page.controller!.jumpTo(200);
    await tester.pump();
    final viewer = find.byType(ImageViewerPage);
    expect(
      find.descendant(of: viewer, matching: find.byType(Hero)),
      findsNWidgets(2),
    );
    final enabledModes = tester
        .widgetList<HeroMode>(
          find.descendant(of: viewer, matching: find.byType(HeroMode)),
        )
        .where((mode) => mode.enabled);
    expect(enabledModes, hasLength(1));

    Navigator.of(tester.element(viewer)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(
      find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_ImageHeroShuttle',
      ),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
  });
}
