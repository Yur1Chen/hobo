import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/api.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/nearby_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/common.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeNearbyRepo extends Repo {
  _FakeNearbyRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  final List<({String lat, String lon, String? maxId})> calls = [];

  @override
  Future<FeedPage> nearby(
    String lat,
    String lon, {
    String? maxId,
    bool force = false,
  }) async {
    calls.add((lat: lat, lon: lon, maxId: maxId));
    return FeedPage(
      [
        Status(
          id: '90001',
          mid: '90001',
          textHtml: '同城测试微博 $lat,$lon',
          createdAt: '刚刚',
          source: '微博',
          user: const User(id: '100', name: '同城博主'),
        ),
      ],
      'p=2|cursor_1',
    );
  }
}

void main() {
  group('同城接口与首屏修复', () {
    test('Api.url 保留 base 中已有的查询参数并与新参数合并', () {
      final built = Api.url(
        'https://m.weibo.cn/api/feed/trendtop?containerid=102803_2222',
        {'lat': '31.2304', 'lon': '121.4737'},
      );
      final uri = Uri.parse(built);
      expect(uri.queryParameters['containerid'], '102803_2222');
      expect(uri.queryParameters['lat'], '31.2304');
      expect(uri.queryParameters['lon'], '121.4737');

      final overridden = Api.url(
        'https://m.weibo.cn/api/feed/trendtop?containerid=old',
        {'containerid': 'new'},
      );
      expect(Uri.parse(overridden).queryParameters['containerid'], 'new');
    });

    test('Repo.parseNearbyCursor 正确拆解同城分页游标与页码', () {
      expect(Repo.parseNearbyCursor(null), (page: 1, rawMaxId: null));
      expect(
        Repo.parseNearbyCursor('p=2|2_-_m_-_121.47_31.23'),
        (page: 2, rawMaxId: '2_-_m_-_121.47_31.23'),
      );
      expect(
        Repo.parseNearbyCursor('legacy_cursor'),
        (page: 2, rawMaxId: 'legacy_cursor'),
      );
    });

    testWidgets('NearbyPage 首次打开即触发渲染并展示同城内容，不卡在加载态', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final setup = await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('hobo_nearby_');
        final store = await Store.open(dir);
        final prefs = await SharedPreferences.getInstance();
        return (dir: dir, store: store, prefs: prefs);
      });
      final dir = setup!.dir;
      final store = setup.store;
      final settings = Settings(setup.prefs);
      final tags = FollowTags(store);
      final repo = _FakeNearbyRepo(
        store: store,
        settings: settings,
        followTags: tags,
      );
      addTearDown(() {
        repo.dispose();
        if (dir.existsSync()) {
          try {
            dir.deleteSync(recursive: true);
          } on Object {
            // 忽略 Windows 文件句柄延迟释放。
          }
        }
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<Store>.value(value: store),
            ChangeNotifierProvider<Settings>.value(value: settings),
            ChangeNotifierProvider<FollowTags>.value(value: tags),
            ChangeNotifierProvider<Repo>.value(value: repo),
          ],
          child: PrismApp(
            theme: hoboTheme(
              brightness: Brightness.light,
              accentArgb: 0xFF007AFF,
            ),
            localizationsDelegates: HoboUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            builder: (context, child) => AdaptiveLayoutScope(
              layout: AdaptiveLayout.phone,
              child: ViewScope(
                size: const Size(412, 915),
                isMobile: true,
                child: child ?? const SizedBox.shrink(),
              ),
            ),
            home: const NearbyPage(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(repo.calls, hasLength(1));
      expect(repo.calls.single.lat, '31.2304');
      expect(repo.calls.single.lon, '121.4737');
      expect(find.byType(HoboLoading), findsNothing);
      expect(find.textContaining('同城测试微博'), findsOneWidget);
    });
  });
}
