/// 看图页实况控制的语义动作与底部控件极端宽度布局。
library;

import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/image_viewer_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _livePic = Pic(
  thumb: '',
  large: '',
  width: 400,
  height: 500,
  live:
      'https://video.weibo.com/media/play?livephoto=https%3A%2F%2Flivephoto.us.sinaimg.cn%2Fa.mov',
);

const _stillPic = Pic(thumb: '', large: '', width: 400, height: 500);

void main() {
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late Repo repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('hobo_viewer_live_test_');
    settings = Settings(prefs);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
  });

  tearDown(() {
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<void> pumpViewer(WidgetTester tester, Widget viewer) async {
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
          home: viewer,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('实况按钮失败态保留可点击的语义动作并能重试', (tester) async {
    final handle = tester.ensureSemantics();
    var loads = 0;
    await pumpViewer(
      tester,
      ImageViewerPage(
        pics: const [_livePic],
        liveVideoLoader: (url, cookie, force) async {
          loads++;
          throw StateError('test live load failure');
        },
      ),
    );
    expect(loads, 1);

    final finder = find.semantics.byLabel('实况加载失败，点击重试');
    expect(finder, findsOneWidget);
    final data = finder.evaluate().single.getSemanticsData();
    expect(data.hasAction(SemanticsAction.tap), isTrue);

    tester.semantics.tap(finder);
    await tester.pumpAndSettle();
    expect(loads, 2, reason: '语义点击应触发重试');
    handle.dispose();
  });

  testWidgets('极端窄宽下实况控制与保存全部同排不溢出', (tester) async {
    tester.view.physicalSize = const Size(280, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await pumpViewer(
      tester,
      ImageViewerPage(
        pics: const [_livePic, _stillPic],
        liveVideoLoader: (url, cookie, force) async {
          throw StateError('test live load failure');
        },
      ),
    );

    expect(tester.takeException(), isNull);
    final live = tester.getRect(find.text('重试'));
    final saveAll = tester.getRect(find.text('保存全部 (2)'));
    expect(saveAll.left, greaterThanOrEqualTo(live.right));
  });
}
