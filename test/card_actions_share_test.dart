import 'dart:io';
import 'dart:math' as math;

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
    test('computeCardCapturePixelRatio 默认保底 3.5 并封顶 4.0，超长卡片与面积预算自动降档', () {
      // 正常卡片：低 DPR 保底 3.5，高 DPR 沿用到 4.0 封顶。
      expect(computeCardCapturePixelRatio(600, 2.5), closeTo(3.5, 1e-6));
      expect(computeCardCapturePixelRatio(600, 0), closeTo(3.5, 1e-6));
      expect(computeCardCapturePixelRatio(600, 4.0), closeTo(4.0, 1e-6));
      expect(computeCardCapturePixelRatio(600, 5.0), closeTo(4.0, 1e-6));
      // 逻辑高 3000px、DPR 3.0：先被 8192px 单边上限降到 8192 / 3000，
      // 再由 8MP 总像素预算约束到 sqrt(8000000 / (380 * 3000))。
      expect(
        computeCardCapturePixelRatio(3000, 3.0),
        closeTo(math.sqrt(8000000 / (380 * 3000)), 1e-6),
      );
      // 超长详情卡片按 8192px 单边上限缩放。
      expect(
        computeCardCapturePixelRatio(10000, 3.0),
        closeTo(8192 / 10000, 1e-6),
      );
      // 极长卡片最低降到 0.25 倍保护 GPU 纹理上限。
      expect(
        computeCardCapturePixelRatio(40000, 3.0),
        closeTo(0.25, 1e-6),
      );
      // 大尺寸卡片受 8MP 总像素预算约束：sqrt(8000000 / 4000000) = sqrt(2)。
      expect(
        computeCardCapturePixelRatio(2000, 4.0, logicalWidth: 2000),
        closeTo(math.sqrt(2), 1e-6),
      );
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

    testWidgets('导出快照卡片隐藏已编辑标签、露出右上角 Mambo 矢量标识与完整元数据', (
      tester,
    ) async {
      const editedStatus = Status(
        id: '88004',
        mid: '88004',
        textHtml: '测试导出快照卡片隐藏已编辑标签',
        createdAt: '1734516000000',
        source: '微博网页版',
        region: '发布于 北京',
        editCount: 1,
        user: User(id: 'u4', name: '快照博主'),
        retweeted: Status(
          id: '88005',
          mid: '88005',
          textHtml: '被转发的原博同样被编辑过',
          createdAt: '1734512400000',
          source: '微博网页版',
          region: '发布于 北京',
          editCount: 1,
          user: User(id: 'u5', name: '原博主'),
        ),
      );

      await tester.pumpWidget(
        wrapHost(
          const SingleChildScrollView(
            child: StatusCard(
              status: editedStatus,
              showActions: false,
              detail: true,
              frameless: true,
              snapshot: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('已编辑'), findsNothing);
      expect(
        find.byKey(const ValueKey('mambo-card-brand-mark')),
        findsOneWidget,
      );
      expect(find.textContaining('微博网页版'), findsOneWidget);
      expect(find.textContaining('发布于 北京'), findsOneWidget);
    });

    testWidgets('普通详情态仍展示已编辑标签', (tester) async {
      const editedStatus = Status(
        id: '88006',
        mid: '88006',
        textHtml: '测试普通详情态展示已编辑标签',
        createdAt: '1734516000000',
        source: '微博网页版',
        region: '发布于 北京',
        editCount: 1,
        user: User(id: 'u6', name: '详情博主'),
        retweeted: Status(
          id: '88007',
          mid: '88007',
          textHtml: '被转发的原博同样被编辑过',
          createdAt: '1734512400000',
          source: '微博网页版',
          region: '发布于 北京',
          editCount: 1,
          user: User(id: 'u7', name: '原博主'),
        ),
      );

      await tester.pumpWidget(
        wrapHost(
          const SingleChildScrollView(
            child: StatusCard(
              status: editedStatus,
              showActions: false,
              detail: true,
              frameless: true,
              snapshot: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('已编辑'), findsWidgets);
      expect(find.byKey(const ValueKey('mambo-card-brand-mark')), findsNothing);
    });

    testWidgets('复制、分享、保存卡片优先走原生 RGBA 快速通道', (tester) async {
      const status = Status(
        id: '88008',
        mid: '88008',
        textHtml: '测试卡片复制、分享与保存的原生 RGBA 快速通道',
        createdAt: '',
        source: '',
        user: User(id: 'u8', name: '快速通道博主'),
      );

      late BuildContext hostContext;
      await tester.pumpWidget(
        wrapHost(
          Builder(
            builder: (context) {
              hostContext = context;
              return const SingleChildScrollView(
                child: StatusCard(status: status, detail: true),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final shareCalls = <MethodCall>[];
      final mediaCalls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(const MethodChannel('hobo/share'), (
        call,
      ) async {
        shareCalls.add(call);
        if (call.method == 'copyRgbaImage' ||
            call.method == 'shareRgbaImage') {
          return true;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(const MethodChannel('hobo/media'), (
        call,
      ) async {
        mediaCalls.add(call);
        if (call.method == 'saveRgbaImage') return 'content://media/1';
        return null;
      });

      await tester.runAsync(() async {
        await _pumpCardAction(
          tester,
          copyStatusCardImage(hostContext, status),
        );
        await _pumpCardAction(
          tester,
          shareStatusCardImage(hostContext, status),
        );
        await _pumpCardAction(
          tester,
          saveStatusCardImage(hostContext, status),
        );
      });

      final copyCall = shareCalls.firstWhere(
        (call) => call.method == 'copyRgbaImage',
      );
      final copyArgs = copyCall.arguments as Map<Object?, Object?>;
      final copyRgba = copyArgs['rgba']! as Uint8List;
      final copyWidth = copyArgs['width']! as int;
      final copyHeight = copyArgs['height']! as int;
      expect(copyRgba, isNotEmpty);
      expect(copyWidth, greaterThan(0));
      expect(copyHeight, greaterThan(0));
      expect(copyRgba.length, copyWidth * copyHeight * 4);
      expect(copyArgs['quality'], 95);
      expect(copyArgs['fileName'] as String, endsWith('.jpg'));
      expect(copyArgs['fileName'] as String, contains(status.id));

      final shareCall = shareCalls.firstWhere(
        (call) => call.method == 'shareRgbaImage',
      );
      final shareArgs = shareCall.arguments as Map<Object?, Object?>;
      final shareRgba = shareArgs['rgba']! as Uint8List;
      final shareWidth = shareArgs['width']! as int;
      final shareHeight = shareArgs['height']! as int;
      expect(shareRgba, isNotEmpty);
      expect(shareRgba.length, shareWidth * shareHeight * 4);
      expect(shareArgs['quality'], 95);
      expect(shareArgs['fileName'] as String, endsWith('.jpg'));

      final saveCall = mediaCalls.firstWhere(
        (call) => call.method == 'saveRgbaImage',
      );
      final saveArgs = saveCall.arguments as Map<Object?, Object?>;
      final saveRgba = saveArgs['rgba']! as Uint8List;
      final saveWidth = saveArgs['width']! as int;
      final saveHeight = saveArgs['height']! as int;
      expect(saveRgba, isNotEmpty);
      expect(saveRgba.length, saveWidth * saveHeight * 4);
      expect(saveArgs['name'] as String, endsWith('.jpg'));
      expect(saveArgs['name'] as String, contains(status.id));
    });

    testWidgets('RGBA 通道未实现时复制、分享、保存回退为 PNG 字节通道', (tester) async {
      const status = Status(
        id: '88009',
        mid: '88009',
        textHtml: '测试卡片在 RGBA 通道未实现时的 PNG 回退',
        createdAt: '',
        source: '',
        user: User(id: 'u9', name: '回退通道博主'),
      );

      late BuildContext hostContext;
      await tester.pumpWidget(
        wrapHost(
          Builder(
            builder: (context) {
              hostContext = context;
              return const SingleChildScrollView(
                child: StatusCard(status: status, detail: true),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final shareCalls = <MethodCall>[];
      final mediaCalls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(const MethodChannel('hobo/share'), (
        call,
      ) async {
        shareCalls.add(call);
        if (call.method == 'copyRgbaImage' ||
            call.method == 'shareRgbaImage') {
          throw MissingPluginException();
        }
        if (call.method == 'copyImage' || call.method == 'shareImage') {
          return true;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(const MethodChannel('hobo/media'), (
        call,
      ) async {
        mediaCalls.add(call);
        if (call.method == 'saveRgbaImage') {
          throw MissingPluginException();
        }
        if (call.method == 'saveImage') return 'content://media/2';
        return null;
      });

      await tester.runAsync(() async {
        await _pumpCardAction(
          tester,
          copyStatusCardImage(hostContext, status),
        );
        await _pumpCardAction(
          tester,
          shareStatusCardImage(hostContext, status),
        );
        await _pumpCardAction(
          tester,
          saveStatusCardImage(hostContext, status),
        );
      });

      expect(
        shareCalls.where((call) => call.method == 'copyRgbaImage'),
        isNotEmpty,
      );
      final copyCall = shareCalls.firstWhere(
        (call) => call.method == 'copyImage',
      );
      final copyArgs = copyCall.arguments as Map<Object?, Object?>;
      final copyBytes = copyArgs['bytes']! as Uint8List;
      expect(copyBytes.length, greaterThan(8));
      expect(copyBytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      expect(copyArgs['fileName'] as String, endsWith('.png'));

      final shareCall = shareCalls.firstWhere(
        (call) => call.method == 'shareImage',
      );
      final shareArgs = shareCall.arguments as Map<Object?, Object?>;
      final shareBytes = shareArgs['bytes']! as Uint8List;
      expect(shareBytes.length, greaterThan(8));
      expect(shareBytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      expect(shareArgs['fileName'] as String, endsWith('.png'));

      final saveCall = mediaCalls.firstWhere(
        (call) => call.method == 'saveImage',
      );
      final saveArgs = saveCall.arguments as Map<Object?, Object?>;
      final saveBytes = saveArgs['bytes']! as Uint8List;
      expect(saveBytes.length, greaterThan(8));
      expect(saveBytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      expect(saveArgs['name'] as String, endsWith('.png'));
    });

    testWidgets('快照卡片不显示转发链展开按钮与媒体折叠角标', (tester) async {
      const original = Status(
        id: '88010',
        mid: '88010',
        textHtml: '被转发的原博内容',
        createdAt: '',
        source: '',
        user: User(id: 'u10', name: '原博主'),
      );
      final status = Status(
        id: '88011',
        mid: '88011',
        textHtml:
            '转发理由//<a href="/n/甲">@甲</a>:短评论//<a href="/n/乙">@乙</a>:第二层评论',
        createdAt: '',
        source: '',
        user: const User(id: 'u11', name: '转发博主'),
        retweeted: original,
        media: [
          for (var i = 0; i < 10; i++)
            const StatusMedia.pic(Pic(thumb: '', large: '')),
        ],
      );

      await tester.pumpWidget(
        wrapHost(
          SingleChildScrollView(
            child: StatusCard(
              status: status,
              showActions: false,
              detail: false,
              snapshot: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('展开其余'), findsNothing);
      expect(find.text('+1'), findsNothing);

      // 普通列表态保留折叠入口，确认上述隐藏只发生在快照模式。
      await tester.pumpWidget(
        wrapHost(
          SingleChildScrollView(
            child: StatusCard(
              status: status,
              showActions: false,
              detail: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('展开其余'), findsOneWidget);
      expect(find.text('+1'), findsOneWidget);
    });
  });
}

/// 驱动离屏 OverlayEntry 的帧回调直至卡片操作完成，并转抛其异步错误。
Future<void> _pumpCardAction(WidgetTester tester, Future<void> future) async {
  var done = false;
  Object? error;
  StackTrace? stack;
  future.then(
    (_) => done = true,
    onError: (Object e, StackTrace st) {
      done = true;
      error = e;
      stack = st;
    },
  );
  for (var i = 0; i < 40 && !done; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 16));
    tester.binding.scheduleFrame();
    await tester.pump();
  }
  if (!done) {
    fail('卡片离屏操作未在预期帧数内完成');
  }
  if (error != null) {
    Error.throwWithStackTrace(error!, stack ?? StackTrace.current);
  }
}
