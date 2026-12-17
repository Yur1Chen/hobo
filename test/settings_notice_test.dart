import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/notice_center.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/notice_center_page.dart';
import 'package:hobo/ui/pages/notification_settings_page.dart';
import 'package:hobo/ui/pages/settings_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/common.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late Repo repo;
  late NoticeCenter center;
  late ChromeController chrome;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('hobo_settings_notice_test_');
    settings = Settings(prefs);
    settings.applyNotifyInterval(NotifyInterval.off);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
    repo.session = Session(
      cookie: 'SUB=token',
      uid: '42',
      savedAt: DateTime.now().millisecondsSinceEpoch,
    );
    center = NoticeCenter(
      repo: repo,
      settings: settings,
      store: store,
      commentLoader: ({required force}) async => NoticeBatch<Comment>([
        Comment(
          id: '1',
          textHtml: '好看',
          createdAt: '1000',
          user: User(id: 'u1', name: '小明'),
        ),
      ]),
      likeLoader: ({required force}) async => const NoticeBatch<LikeNotice>([]),
    );
    chrome = ChromeController();
  });

  tearDown(() {
    center.dispose();
    chrome.dispose();
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  testWidgets('设置首页的通知入口带未读数，通知页有四个开关与通知中心入口', (tester) async {
    // 先拉一次，拿到 1 条评论未读，入口那行才有「条未读」。
    await center.refresh(announce: false);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          Provider.value(value: store),
          ChangeNotifierProvider.value(value: tags),
          ChangeNotifierProvider.value(value: repo),
          ChangeNotifierProvider.value(value: center),
          ChangeNotifierProvider.value(value: chrome),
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
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 首页只露出分类入口，通知分类行上带未读数。
    expect(find.text('1 条未读'), findsOneWidget);
    final homeEntry = tester.widget<HoboRow>(
      find.ancestor(of: find.text('通知'), matching: find.byType(HoboRow)).first,
    );
    expect(homeEntry.onPressed, isNotNull);
    homeEntry.onPressed!();
    await tester.pumpAndSettle();
    expect(find.byType(NotificationSettingsPage), findsOneWidget);

    // 滚到这一组的最后一行，整组就都落在屏幕中间了（贴着顶栏会点不到）。
    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('自动检查'),
      240,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    for (final label in ['通知中心', '评论通知', '点赞通知', '新通知横幅']) {
      expect(find.text(label), findsWidgets, reason: '缺少「$label」');
    }
    expect(find.textContaining('条未读'), findsOneWidget);

    // 入口那一行挂在浮动顶栏下面，直接触发它的回调，验证入口接的是通知中心。
    final entry = tester.widget<HoboRow>(
      find
          .ancestor(of: find.text('通知中心'), matching: find.byType(HoboRow))
          .first,
    );
    expect(entry.onPressed, isNotNull);
    entry.onPressed!();
    await tester.pumpAndSettle();
    expect(find.byType(NoticeCenterPage), findsOneWidget);
  });
}
