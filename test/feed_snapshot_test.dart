import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/feed_list.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Status _status(String id, String text) => Status(
  id: id,
  mid: id,
  textHtml: text,
  createdAt: '2026-12-14 10:00:00',
  source: '',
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
    tmp = Directory.systemTemp.createTempSync('hobo_feed_marker_');
    settings = Settings(prefs);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
  });

  tearDown(() {
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('Store 保存并恢复信息流快照：列表、锚点、游标一起回来', () async {
    final dir = await Directory.systemTemp.createTemp('hobo_feed_snapshot_');
    try {
      final store = await Store.open(dir);
      final first = _status('s1', '第一条');
      final second = Status(
        id: 's2',
        mid: 's2',
        textHtml: '第二条',
        createdAt: '2026-12-14 09:00:00',
        source: '',
        user: const User(id: 'u1', name: 'alice'),
        media: [
          StatusMedia.pic(
            const Pic(
              thumb: 'https://wx1.sinaimg.cn/orj360/p.jpg',
              large: 'https://wx1.sinaimg.cn/large/p.jpg',
            ),
          ),
        ],
      );
      store.saveFeedSnapshot(
        '42',
        'follow',
        FeedSnapshot(
          items: [first, second],
          anchorId: 's2',
          index: 1,
          offset: 123,
          cursor: 'c99',
          page: 3,
          atEnd: true,
        ),
      );
      store.saveFeedSnapshot(
        '43',
        'follow',
        FeedSnapshot(items: [first], anchorId: 's1', index: 0, offset: 0),
      );

      final read = store.feedSnapshot('42', 'follow');
      expect(read, isNotNull);
      expect(read!.items.map((s) => s.id).toList(), ['s1', 's2']);
      expect(read.anchorId, 's2');
      expect(read.index, 1);
      expect(read.offset, 123);
      expect(read.cursor, 'c99');
      expect(read.page, 3);
      expect(read.atEnd, isTrue);
      expect(read.items[1].user?.name, 'alice');
      expect(read.items[1].media.single.pic?.large, contains('/large/p.jpg'));

      // 另一账号的格子不被覆盖，没存过的账号为空。
      expect(store.feedSnapshot('43', 'follow')!.items.single.id, 's1');
      expect(store.feedSnapshot('guest', 'follow'), isNull);

      store.clearFeedSnapshots();
      expect(store.feedSnapshot('42', 'follow'), isNull);
      expect(store.feedSnapshot('43', 'follow'), isNull);
    } finally {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });

  test('Store 超过 10 条快照异步编码落盘，urgent 写入优先保留最新状态', () async {
    final dir = await Directory.systemTemp.createTemp('hobo_feed_snapshot_async_');
    try {
      final store = await Store.open(dir);
      final items = [
        for (var i = 0; i < 11; i++) _status('s$i', '第 $i 条'),
      ];
      store.saveFeedSnapshot(
        '42',
        'follow',
        FeedSnapshot(items: items, anchorId: 's0', index: 0, offset: 0),
      );
      store.saveFeedSnapshot(
        '42',
        'follow',
        FeedSnapshot(items: items, anchorId: 's10', index: 10, offset: 20),
        urgent: true,
      );

      FeedSnapshot? read;
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final reopened = await Store.open(dir);
        read = reopened.feedSnapshot('42', 'follow');
        if (read?.anchorId == 's10') break;
      }
      expect(read, isNotNull);
      expect(read!.anchorId, 's10');
      expect(read.items.length, 11);
    } finally {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });

  test('clearFeedSnapshots 同时删除正式快照与残留的 .tmp 文件', () async {
    final dir = await Directory.systemTemp.createTemp('hobo_feed_snapshot_clear_');
    try {
      final store = await Store.open(dir);
      store.saveFeedSnapshot(
        '42',
        'follow',
        FeedSnapshot(
          items: [_status('s1', '第一条')],
          anchorId: 's1',
          index: 0,
          offset: 0,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
      final tmp = File('${dir.path}${Platform.pathSeparator}feed_snapshots.json.tmp');
      await tmp.writeAsString('old-account-snapshot');

      store.clearFeedSnapshots();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(File('${dir.path}${Platform.pathSeparator}feed_snapshots.json').existsSync(), isFalse);
      expect(tmp.existsSync(), isFalse);
      expect(store.feedSnapshot('42', 'follow'), isNull);
    } finally {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });

  test('FeedController 恢复快照后不自动联网，续页沿用上次游标', () async {
    var calls = 0;
    String? seenCursor;
    final controller = FeedController((cursor, {required force}) async {
      calls++;
      seenCursor = cursor;
      return const FeedPage([], null);
    });
    controller.restore(
      [_status('s1', '第一条'), _status('s2', '第二条')],
      cursor: 'c1',
      page: 2,
      atEnd: false,
    );

    await controller.ensureLoaded();
    expect(calls, 0);
    expect(controller.started, isTrue);
    expect(controller.items.map((s) => s.id).toList(), ['s1', 's2']);
    expect(controller.cursor, 'c1');
    expect(controller.page, 2);

    await controller.loadMore();
    expect(calls, 1);
    expect(seenCursor, 'c1');
    controller.dispose();
  });

  testWidgets('锚点微博上方显示「上次刷到这里」，去掉标记就消失', (tester) async {
    final controller = FeedController(
      (cursor, {required force}) async => const FeedPage([], null),
    );
    controller.restore([_status('s1', '第一条'), _status('s2', '第二条')]);

    Widget host(String? marker) {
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
          home: SizedBox(
            height: 700,
            child: StatusList(
              controller: controller,
              lastReadBeforeId: marker,
              padding: const EdgeInsets.all(16),
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(host('s2'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('上次刷到这里'), findsOneWidget);
    final markerTop = tester.getTopLeft(find.text('上次刷到这里')).dy;
    final secondCardTop = tester.getTopLeft(find.byType(StatusCard).at(1)).dy;
    expect(markerTop, lessThan(secondCardTop), reason: '分隔条在锚点微博上方');
    expect(
      tester.getTopLeft(find.byType(StatusCard).at(0)).dy,
      lessThan(markerTop),
      reason: '第一条微博不带分隔条',
    );

    await tester.pumpWidget(host(null));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('上次刷到这里'), findsNothing);

    controller.dispose();
  });
}
