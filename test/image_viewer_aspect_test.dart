import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/image_aspect_cache.dart';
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
    tmp = Directory.systemTemp.createTempSync('hobo_viewer_aspect_test_');
    settings = Settings(prefs);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
    ImageAspectCache.clear();
  });

  tearDown(() {
    ImageAspectCache.clear();
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('ImageAspectCache 按文件名归一化，忽略无效尺寸', () {
    ImageAspectCache.remember(
      'https://wx1.sinaimg.cn/orj360/pic-abc.jpg',
      800,
      1000,
    );
    expect(
      ImageAspectCache.aspectOf('https://wx2.sinaimg.cn/large/pic-abc.jpg'),
      0.8,
    );
    expect(
      ImageAspectCache.aspectOf('https://wx1.sinaimg.cn/mw690/pic-abc.jpg'),
      0.8,
    );
    expect(
      ImageAspectCache.aspectOf('https://wx1.sinaimg.cn/mw690/pic-abc.jpg?x=1'),
      isNull,
      reason: '带 query 的微博图链接不能和无 query 的混用比例',
    );

    ImageAspectCache.remember('https://example.com/a/photo.jpg', 400, 800);
    expect(ImageAspectCache.aspectOf('https://example.com/a/photo.jpg'), 0.5);
    expect(
      ImageAspectCache.aspectOf('https://example.com/b/photo.jpg'),
      isNull,
      reason: '非微博站点同文件名不同路径不能串',
    );
    ImageAspectCache.remember('https://example.com/img?id=1', 4, 3);
    expect(
      ImageAspectCache.aspectOf('https://example.com/img?id=2'),
      isNull,
      reason: '非微博站点 query 必须参与区分',
    );

    ImageAspectCache.remember('', 1, 1);
    ImageAspectCache.remember('https://wx1.sinaimg.cn/large/bad.jpg', 0, 10);
    expect(
      ImageAspectCache.aspectOf('https://wx1.sinaimg.cn/large/bad.jpg'),
      isNull,
    );
  });

  Widget wrapStatus(Status status) {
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
        home: Builder(
          builder: (context) => SingleChildScrollView(
            child: StatusCard(
              status: status,
              showActions: false,
              onImage: (pics, index) =>
                  openImages(context, pics: pics, index: index),
            ),
          ),
        ),
      ),
    );
  }

  Status unknownSizeStatus() {
    return const Status(
      id: '777',
      mid: '777',
      textHtml: '缺宽高的图',
      createdAt: '',
      source: '',
      media: [
        StatusMedia.pic(
          Pic(
            thumb: 'https://wx1.sinaimg.cn/orj360/unknown-aspect.jpg',
            large: 'https://wx1.sinaimg.cn/large/unknown-aspect.jpg',
          ),
        ),
      ],
    );
  }

  testWidgets('接口缺宽高时用已缓存比例约束 Hero，不退化成全屏矩形', (tester) async {
    tester.view.physicalSize = const Size(450, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    ImageAspectCache.remember(
      'https://wx1.sinaimg.cn/orj360/unknown-aspect.jpg',
      800,
      1000,
    );

    await tester.pumpWidget(wrapStatus(unknownSizeStatus()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byType(Hero).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_ImageHeroShuttle',
      ),
      findsOneWidget,
    );
    final ratios = tester.widgetList<AspectRatio>(
      find.descendant(
        of: find.byType(ImageViewerPage),
        matching: find.byType(AspectRatio),
      ),
    );
    expect(
      ratios.any((widget) => (widget.aspectRatio - 0.8).abs() < 0.001),
      isTrue,
      reason: '缺宽高时应使用缩略图比例 0.8 约束目标 Hero',
    );

    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ImageViewerPage), findsOneWidget);
  });

  testWidgets('首帧拿不到比例时跳过 Hero，走缩放渐显兜底', (tester) async {
    tester.view.physicalSize = const Size(450, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrapStatus(unknownSizeStatus()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byType(Hero).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_ImageHeroShuttle',
      ),
      findsNothing,
    );
    expect(find.byType(ImageViewerPage), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ImageViewerPage),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget.runtimeType.toString() == '_ProgressiveViewerImage',
        ),
      ),
      findsOneWidget,
      reason: 'Hero 禁用时内容应直接可见，而不是被 Hero 占位隐藏',
    );

    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ImageViewerPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  Status mixedSizeStatus() {
    return const Status(
      id: '888',
      mid: '888',
      textHtml: '混合比例',
      createdAt: '',
      source: '',
      media: [
        StatusMedia.pic(
          Pic(
            thumb: 'https://wx1.sinaimg.cn/orj360/known-aspect.jpg',
            large: 'https://wx1.sinaimg.cn/large/known-aspect.jpg',
          ),
        ),
        StatusMedia.pic(
          Pic(
            thumb: 'https://wx1.sinaimg.cn/orj360/unknown-page.jpg',
            large: 'https://wx1.sinaimg.cn/large/unknown-page.jpg',
          ),
        ),
      ],
    );
  }

  testWidgets('翻到缺比例页后返回时仍走缩放渐显兜底', (tester) async {
    tester.view.physicalSize = const Size(450, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    ImageAspectCache.remember(
      'https://wx1.sinaimg.cn/orj360/known-aspect.jpg',
      800,
      1000,
    );

    await tester.pumpWidget(wrapStatus(mixedSizeStatus()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byType(Hero).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ImageViewerPage), findsOneWidget);

    final page = tester.widget<PageView>(find.byType(PageView));
    page.controller!.jumpTo(450);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('2 / 2'), findsOneWidget);

    Navigator.of(tester.element(find.byType(ImageViewerPage))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_ImageHeroShuttle',
      ),
      findsNothing,
    );
    final opacities = tester.widgetList<Opacity>(
      find.ancestor(of: find.byType(PageView), matching: find.byType(Opacity)),
    );
    expect(
      opacities.any((widget) => widget.opacity > 0 && widget.opacity < 0.999),
      isTrue,
      reason: '第二页缺比例、没有 Hero 飞行时，返回应套缩放渐显兜底',
    );
    await tester.pump(const Duration(milliseconds: 300));
  });
}
