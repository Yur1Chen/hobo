/// 发现页点热搜要能退回来。
///
/// 发现页是底栏的一级页面，自己没有路由可退。以前点热搜是**原地**把发现页切成
/// 搜索结果，于是系统返回键没有路由可弹，直接把 App 退掉；现在点热搜另起一页，
/// 返回先回发现页。
library;

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/search_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRepo extends Repo {
  _FakeRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  @override
  Future<List<HotItem>> hot({
    HotBoard board = HotBoard.realtime,
    bool force = false,
  }) async => const [
    HotItem(title: '测试热搜一号', rank: 1),
    HotItem(title: '测试热搜二号', rank: 2),
  ];

  @override
  Future<List<String>> suggest(String keyword) async => const [];

  @override
  Future<List<User>> warmFollowedUsers({bool force = false}) async => const [];

  @override
  Future<FeedPage> search(
    String query, {
    int page = 1,
    bool force = true,
    SearchSort sort = SearchSort.comprehensive,
  }) async => const FeedPage([], null);

  @override
  Future<List<TopicItem>> searchTopics(
    String query, {
    int page = 1,
    bool force = false,
  }) async => const [];
}

void main() {
  late Directory dir;
  late Store store;
  late Settings settings;
  late FollowTags tags;
  late _FakeRepo repo;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hobo_search_back_');
    store = await Store.open(dir);
    SharedPreferences.setMockInitialValues({});
    settings = Settings(await SharedPreferences.getInstance());
    tags = FollowTags(store);
    repo = _FakeRepo(store: store, settings: settings, followTags: tags);
  });

  tearDown(() {
    repo.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Widget host(Widget child) => MultiProvider(
    providers: [
      Provider<Store>.value(value: store),
      ChangeNotifierProvider<Settings>.value(value: settings),
      ChangeNotifierProvider<FollowTags>.value(value: tags),
      ChangeNotifierProvider<Repo>.value(value: repo),
      ChangeNotifierProvider<ChromeController>(create: (_) => ChromeController()),
    ],
    child: MediaQuery(
      data: const MediaQueryData(
        size: Size(412, 915),
        padding: EdgeInsets.only(top: 44, bottom: 24),
        viewPadding: EdgeInsets.only(top: 44, bottom: 24),
      ),
      child: PrismApp(
        theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
        localizationsDelegates: HoboUiLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, inner) => ViewScope(
          size: const Size(412, 915),
          isMobile: true,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: child,
      ),
    ),
  );

  testWidgets('点热搜另起一页，系统返回回得掉发现页', (tester) async {
    await tester.pumpWidget(host(const SearchPage(showBack: false)));
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('测试热搜一号'));
    await tester.pumpAndSettle();

    // 发现页还在栈里（被搜索页盖住，默认 finder 会跳过 offstage），搜索页压在它上面。
    expect(find.byType(SearchPage, skipOffstage: false), findsNWidgets(2));

    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(handled, isTrue, reason: '系统返回应该被搜索页吃掉，而不是交给系统退出 App');
    expect(find.byType(SearchPage), findsOneWidget);
    expect(find.text('1. 测试热搜一号'), findsOneWidget);
  });

  testWidgets('结果页清空输入直接回到发现页，不再叠第二张发现页', (tester) async {
    await tester.pumpWidget(host(const SearchPage(showBack: false)));
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('测试热搜一号'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchPage, skipOffstage: false), findsNWidgets(2));
    expect(find.byTooltip('清空搜索'), findsNothing);

    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();

    expect(find.byType(SearchPage, skipOffstage: false), findsOneWidget);
    expect(find.text('1. 测试热搜一号'), findsOneWidget);
  });

  testWidgets('带返回键的搜索页胶囊相对整页左右对称', (tester) async {
    await tester.pumpWidget(host(const SearchPage(initialQuery: '测试')));
    await tester.pumpAndSettle();

    final pageWidth = tester.getSize(find.byType(SearchPage)).width;
    final field = tester.getRect(find.byType(SearchField));
    expect(field.center.dx, closeTo(pageWidth / 2, 0.5));
    expect(field.left, closeTo(pageWidth - field.right, 0.5));
  });

  testWidgets('发现页有输入时才显示真正的清空按钮', (tester) async {
    await tester.pumpWidget(host(const SearchPage(showBack: false)));
    await tester.pumpAndSettle();
    expect(find.byTooltip('清空搜索'), findsNothing);

    await tester.enterText(find.byType(TextField), '测试');
    await tester.pump();
    expect(find.byTooltip('清空搜索'), findsOneWidget);

    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.byType(SearchPage), findsOneWidget);
    expect(find.text('1. 测试热搜一号'), findsOneWidget);
  });

  testWidgets('搜索结果页清空输入后加载热搜，不会卡在转圈', (tester) async {
    await tester.pumpWidget(host(const SearchPage(initialQuery: '测试')));
    await tester.pumpAndSettle();

    expect(find.byTooltip('清空搜索'), findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('1. 测试热搜一号'), findsOneWidget);
    expect(find.byType(ActivityIndicator), findsNothing);
  });
}
