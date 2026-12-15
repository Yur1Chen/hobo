import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/routes.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/card_share.dart';
import 'package:hobo/ui/widgets/feed_list.dart';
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
    tmp = Directory.systemTemp.createTempSync('hobo_card_share_test_');
    settings = Settings(prefs);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('hobo/share'), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('hobo/media'), null);
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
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
        theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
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

  group('卡片截图倍率保护', () {
    test('computeCardCapturePixelRatio 正常卡片保留至多 3.0，超长卡片自动降档', () {
      expect(computeCardCapturePixelRatio(600, 2.5), closeTo(2.5, 1e-6));
      expect(computeCardCapturePixelRatio(600, 4.0), closeTo(3.0, 1e-6));
      expect(computeCardCapturePixelRatio(600, 0), closeTo(2.0, 1e-6));
      // 逻辑高 3000px、DPR 3.0 → 9000px > 4096px，应降到 4096 / 3000 ≈ 1.3653。
      expect(
        computeCardCapturePixelRatio(3000, 3.0),
        closeTo(4096 / 3000, 1e-6),
      );
      // 极长详情卡片可按比例缩放到 1.0 以下（最低 0.25）以保护 GPU 纹理上限。
      expect(
        computeCardCapturePixelRatio(10000, 3.0),
        closeTo(4096 / 10000, 1e-6),
      );
      expect(computeCardCapturePixelRatio(30000, 3.0), closeTo(0.25, 1e-6));
    });
  });

  group('信息流卡片右下角收藏与更多菜单', () {
    testWidgets('StatusList 渲染右下角收藏与更多按钮，点击收藏联动状态，点击更多弹出居中菜单并含卡片分享项', (
      tester,
    ) async {
      const status = Status(
        id: '88001',
        mid: '88001',
        textHtml: '测试一条带右下角收藏与更多菜单的微博',
        createdAt: '',
        source: '',
        user: User(id: 'u1', name: '测试博主'),
      );
      final controller = FeedController((_, {required force}) async {
        return const FeedPage([status], null, hasMore: false);
      });
      controller.restore([status], atEnd: true);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        wrapHost(
          StatusList(
            controller: controller,
            onLongPressStatus: (s) => showStatusActions(
              tester.element(find.byType(StatusList)),
              s,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 右下角存在收藏与更多按钮。
      expect(find.bySemanticsLabel('收藏'), findsOneWidget);
      expect(find.bySemanticsLabel('更多'), findsOneWidget);

      // 点击收藏：Repo 收藏状态变为 true，按钮语义更新为「取消收藏」。
      await tester.tap(find.bySemanticsLabel('收藏'));
      await tester.pumpAndSettle();
      expect(repo.isFavorited('88001'), isTrue);
      expect(find.bySemanticsLabel('取消收藏'), findsOneWidget);

      // 点击更多：弹出居中浮动菜单，包含卡片复制/分享/保存选项。
      await tester.tap(find.bySemanticsLabel('更多'));
      await tester.pumpAndSettle();
      expect(find.text('更多操作'), findsOneWidget);
      expect(find.text('复制卡片图片'), findsOneWidget);
      expect(find.text('分享卡片图片'), findsOneWidget);
      expect(find.text('保存卡片到相册'), findsOneWidget);
      expect(find.text('复制正文'), findsOneWidget);
      expect(find.text('复制链接'), findsOneWidget);
    });

    testWidgets('renderStatusCardPng 离屏渲染纯净卡片输出有效 PNG 字节', (tester) async {
      const status = Status(
        id: '88002',
        mid: '88002',
        textHtml: '测试离屏渲染卡片为 PNG 图片',
        createdAt: '',
        source: '',
        user: User(id: 'u2', name: '截图测试用户'),
        retweeted: Status(
          id: '88003',
          mid: '88003',
          textHtml: '被转发的原博内容',
          createdAt: '',
          source: '',
          user: User(id: 'u3', name: '原博主'),
        ),
      );

      late BuildContext hostContext;
      await tester.pumpWidget(
        wrapHost(
          Builder(
            builder: (context) {
              hostContext = context;
              return const StatusCard(status: status);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      Uint8List? png;
      await tester.runAsync(() async {
        final future = renderStatusCardPng(hostContext, status);
        // 推进几帧以完成离屏 OverlayEntry 布局与绘制回调。
        for (var i = 0; i < 6; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 16));
          tester.binding.scheduleFrame();
          await tester.pump();
        }
        png = await future;
      });

      expect(png, isNotNull);
      expect(png!.length, greaterThan(8));
      // PNG 文件魔数：89 50 4E 47 0D 0A 1A 0A
      expect(png!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
    });
  });
}
