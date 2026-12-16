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
import 'package:hobo/ui/widgets/remote_image.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 矩阵存的是 T·S：平移在 [12]/[13]，缩放看 x 轴长度。
double _scale(Matrix4 matrix) => matrix.storage[0];

double _translationX(Matrix4 matrix) => matrix.storage[12];

double _translationY(Matrix4 matrix) => matrix.storage[13];

/// 1000×5000 的长截图。
const _longPic = Pic(
  thumb: '',
  large: '',
  width: 1000,
  height: 5000,
  heroTag: 'long-pic',
);

void main() {
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late Repo repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('hobo_long_image_test_');
    settings = Settings(prefs);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
  });

  tearDown(() {
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Widget host(Widget home) {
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
        home: home,
      ),
    );
  }

  /// 起一个 PrismApp，点一下按钮进看图页。
  Future<void> openViewer(WidgetTester tester, List<Pic> pics) async {
    await tester.pumpWidget(
      host(
        Builder(
          builder: (context) => Center(
            child: GestureDetector(
              onTap: () => openImages(context, pics: pics),
              child: const Text('打开图片'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开图片'));
    await tester.pumpAndSettle();
  }

  InteractiveViewer viewerOf(WidgetTester tester) =>
      tester.widget<InteractiveViewer>(find.byType(InteractiveViewer).first);

  group('LongImageFit', () {
    test('竖长图才算长图，9:16 竖图不算', () {
      expect(LongImageFit.isLong(1080 / 6000), isTrue);
      expect(LongImageFit.isLong(1080 / 2160), isTrue);
      expect(LongImageFit.isLong(1080 / 1920), isFalse);
      expect(LongImageFit.isLong(4 / 3), isFalse);
      expect(LongImageFit.isLong(0), isFalse);
    });

    test('按 contain 排版的尺寸：长图按高度塞满', () {
      const viewport = Size(400, 800);
      final fitted = LongImageFit.fittedSize(1000 / 5000, viewport);
      expect(fitted.width, closeTo(160, 0.001));
      expect(fitted.height, closeTo(800, 0.001));
    });

    test('可读缩放 = 把宽度铺满，并给出顶部对齐矩阵', () {
      const viewport = Size(400, 800);
      const aspect = 1000 / 5000;
      final fitted = LongImageFit.fittedSize(aspect, viewport);
      final scale = LongImageFit.readableScale(aspect, viewport);
      expect(scale, closeTo(400 / fitted.width, 0.001));

      final matrix = LongImageFit.topAligned(
        aspect: aspect,
        viewport: viewport,
        scale: scale,
      );
      expect(_scale(matrix), closeTo(scale, 0.001));
      // 图片在画布里居中摆放，放大后它的左上角正好落在视口左上角。
      final left = (viewport.width - fitted.width) / 2;
      final top = (viewport.height - fitted.height) / 2;
      expect(left * _scale(matrix) + _translationX(matrix), closeTo(0, 0.001));
      expect(top * _scale(matrix) + _translationY(matrix), closeTo(0, 0.001));
    });

    test('放大后平移夹在图片自己的边界里', () {
      const viewport = Size(400, 800);
      const content = 800.0;
      const scale = 2.5;
      // 纵向：图片 2000 高，从顶部滚到底最多 1200。
      expect(
        LongImageFit.clampAxis(
          value: -5000,
          viewport: viewport.height,
          content: content,
          scale: scale,
        ),
        closeTo(800 - 2000, 0.001),
      );
      expect(
        LongImageFit.clampAxis(
          value: 200,
          viewport: viewport.height,
          content: content,
          scale: scale,
        ),
        0,
      );
      // 横向：内容正好铺满，只能居中。
      expect(
        LongImageFit.clampAxis(
          value: 30,
          viewport: viewport.width,
          content: 160,
          scale: scale,
        ),
        closeTo(400 * (1 - scale) / 2, 0.001),
      );
    });

    test('Pic.isLong 与 LongImageFit.isLong 保持一致', () {
      const cases = [
        (1000, 5000, true),
        (1000, 2000, true),
        (1080, 1920, false),
        (0, 0, false),
      ];
      for (final (w, h, expected) in cases) {
        final pic = Pic(thumb: '', large: '', width: w, height: h);
        expect(pic.isLong, expected, reason: '$w×$h');
        expect(
          pic.isLong,
          w > 0 && h > 0 && LongImageFit.isLong(w / h),
          reason: '$w×$h 应与 LongImageFit.isLong 一致',
        );
      }
    });

    test('clampHeroRect 把超屏长图矩形裁剪进视口', () {
      const viewport = Size(400, 800);
      expect(
        LongImageFit.clampHeroRect(
          const Rect.fromLTWH(0, 0, 400, 2000),
          viewport,
        ),
        const Rect.fromLTWH(0, 0, 400, 800),
      );
      expect(
        LongImageFit.clampHeroRect(
          const Rect.fromLTWH(0, -600, 400, 2000),
          viewport,
        ),
        const Rect.fromLTWH(0, 0, 400, 800),
      );
      expect(
        LongImageFit.clampHeroRect(
          const Rect.fromLTWH(0, 100, 400, 300),
          viewport,
        ),
        const Rect.fromLTWH(0, 100, 400, 300),
      );
    });

    test('visibleAlignmentY 跟随长图当前滚动位置', () {
      const viewport = Size(400, 800);
      expect(
        LongImageFit.visibleAlignmentY(
          const Rect.fromLTWH(0, 0, 400, 2000),
          viewport,
        ),
        closeTo(-1.0, 0.001),
      );
      expect(
        LongImageFit.visibleAlignmentY(
          const Rect.fromLTWH(0, -600, 400, 2000),
          viewport,
        ),
        closeTo(0.0, 0.001),
      );
      expect(
        LongImageFit.visibleAlignmentY(
          const Rect.fromLTWH(0, -1200, 400, 2000),
          viewport,
        ),
        closeTo(1.0, 0.001),
      );
    });
  });

  testWidgets('长图打开即放大到可读比例，上下拖动按权重平移', (tester) async {
    await openViewer(tester, const [
      _longPic,
      Pic(thumb: '', large: '', width: 1000, height: 750, heroTag: 'square'),
    ]);

    final viewer = viewerOf(tester);
    final matrix = viewer.transformationController!.value;
    // 测试画布 800×600：长图 contain 后是 120×600，铺满宽度要放大到 6.67 倍。
    const aspect = 1000 / 5000;
    final readable = LongImageFit.readableScale(aspect, const Size(800, 600));
    expect(readable, closeTo(800 / 120, 0.001));
    expect(_scale(matrix), closeTo(readable, 0.01));
    expect(_translationY(matrix), closeTo(0, 0.01));
    expect(viewer.maxScale, greaterThanOrEqualTo(readable));

    // 按宽度铺满这一档横向没有余量，左右翻页仍然可用。
    final page = tester.widget<PageView>(find.byType(PageView).first);
    expect(page.physics, isA<BouncingScrollPhysics>());

    // 上下拖动：手指 -100，图片按 1.6 的权重走 -160。
    await tester.dragFrom(const Offset(400, 300), const Offset(0, -100));
    await tester.pumpAndSettle();
    final panned = viewerOf(tester).transformationController!.value;
    expect(_translationY(panned), closeTo(-160, 1));
    expect(_scale(panned), closeTo(readable, 0.01));

    // 长图这一档仍要能横滑翻到下一张（首段位移超过 36 也不能被缩放识别器抢走）。
    final g = await tester.startGesture(const Offset(760, 300));
    await g.moveBy(const Offset(-300, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g.moveBy(const Offset(-300, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g.moveBy(const Offset(-140, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g.up();
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
  });

  testWidgets('长图放大后甩一下会多滑一段，且停在图片边界内', (tester) async {
    await openViewer(tester, const [_longPic]);

    // 手动喂时间戳：默认的 moveBy 事件时间戳恒为 0，算不出松手速度。
    var stamp = Duration.zero;
    final gesture = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 5; i++) {
      stamp += const Duration(milliseconds: 16);
      await gesture.moveBy(const Offset(0, -20), timeStamp: stamp);
      await tester.pump(const Duration(milliseconds: 16));
    }
    stamp += const Duration(milliseconds: 8);
    await gesture.up(timeStamp: stamp);
    await tester.pumpAndSettle();

    final matrix = viewerOf(tester).transformationController!.value;
    // 只按权重是 -160，甩一下要明显更远。
    expect(_translationY(matrix), lessThan(-300));
    // 但不会越过图片底部：视口 600、图片放大后 4000 高，最远 -3400。
    expect(_translationY(matrix), greaterThan(-3400));
  });

  testWidgets('普通图打开不自动放大，横滑照常翻页', (tester) async {
    await openViewer(tester, const [
      Pic(thumb: '', large: '', width: 1000, height: 750, heroTag: 'normal'),
    ]);

    final viewer = viewerOf(tester);
    expect(
      viewer.transformationController!.value.getMaxScaleOnAxis(),
      closeTo(1, 0.001),
    );
    expect(viewer.maxScale, LongImageFit.defaultMaxScale);
  });

  testWidgets('卡片长图缩略图顶对齐，普通图居中', (tester) async {
    const singleLong = Pic(
      thumb: '',
      large: '',
      width: 1000,
      height: 5000,
      heroTag: 'single-long',
    );
    const singleNormal = Pic(
      thumb: '',
      large: '',
      width: 1000,
      height: 750,
      heroTag: 'single-normal',
    );

    await tester.pumpWidget(
      host(
        const Center(
          child: SizedBox(
            width: 360,
            child: PicGrid(pics: [singleLong]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    var images = tester
        .widgetList<RemoteImage>(find.byType(RemoteImage))
        .toList();
    expect(images, hasLength(1));
    expect(images.single.alignment, Alignment.topCenter);

    await tester.pumpWidget(
      host(
        const Center(
          child: SizedBox(
            width: 360,
            child: PicGrid(pics: [singleNormal]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    images = tester.widgetList<RemoteImage>(find.byType(RemoteImage)).toList();
    expect(images, hasLength(1));
    expect(images.single.alignment, Alignment.center);

    await tester.pumpWidget(
      host(
        const Center(
          child: SizedBox(
            width: 360,
            child: PicGrid(pics: [singleLong, singleNormal]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    images = tester.widgetList<RemoteImage>(find.byType(RemoteImage)).toList();
    expect(images, hasLength(2));
    expect(images[0].alignment, Alignment.topCenter);
    expect(images[1].alignment, Alignment.center);
  });

  testWidgets('长图从卡片缩略图展开时 Hero 目标夹在视口内，落位顶对齐', (tester) async {
    const longPic = Pic(
      thumb: '',
      large: '',
      width: 1000,
      height: 5000,
      heroTag: 'long-pic-flight',
    );
    await tester.pumpWidget(
      host(
        Builder(
          builder: (context) => Center(
            child: SizedBox(
              width: 360,
              child: PicGrid(
                pics: const [longPic],
                onOpen: (pics, index) =>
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
    expect(find.byType(ImageViewerPage), findsOneWidget);

    final viewerHero = tester.widget<Hero>(
      find
          .descendant(
            of: find.byType(ImageViewerPage),
            matching: find.byWidgetPredicate(
              (widget) => widget is Hero && widget.tag == picHeroTag(longPic),
            ),
          )
          .first,
    );
    const viewport = Size(800, 600);
    final tween = viewerHero.createRectTween!(
      const Rect.fromLTWH(260, 100, 120, 160),
      const Rect.fromLTWH(0, 0, 800, 4000),
    );
    expect(tween.end!.height, lessThanOrEqualTo(viewport.height));
    expect(tween.end, const Rect.fromLTWH(0, 0, 800, 600));

    final viewer = viewerOf(tester);
    final matrix = viewer.transformationController!.value;
    final readable = LongImageFit.readableScale(1000 / 5000, viewport);
    expect(_scale(matrix), closeTo(readable, 0.01));
    expect(_translationY(matrix), closeTo(0, 0.01));
  });
}
