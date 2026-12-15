/// 发现页点热搜要能退回来。
///
/// 发现页是底栏的一级页面，自己没有路由可退。以前点热搜是**原地**把发现页切成
/// 搜索结果，于是系统返回键没有路由可弹，直接把 App 退掉；现在点热搜另起一页，
/// 返回先回发现页。
library;

import 'dart:async';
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

  int searchCalls = 0;
  String lastQuery = '';

  @override
  Future<FeedPage> search(
    String query, {
    int page = 1,
    bool force = true,
    SearchSort sort = SearchSort.comprehensive,
  }) async {
    searchCalls++;
    lastQuery = query;
    return const FeedPage([], null);
  }

  final Map<String, Completer<List<TopicItem>>> topicCompleters = {};

  @override
  Future<List<TopicItem>> searchTopics(
    String query, {
    int page = 1,
    bool force = false,
  }) {
    final pending = topicCompleters.remove(query);
    if (pending != null) return pending.future;
    return Future.value(const <TopicItem>[]);
  }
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

  testWidgets('点热搜在发现页内展示结果，系统返回退回搜索落地页', (tester) async {
    final controller = SearchPageController();
    await tester.pumpWidget(
      host(SearchPage(showBack: false, controller: controller)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('测试热搜一号'));
    await tester.pumpAndSettle();

    expect(find.byType(SearchPage, skipOffstage: false), findsOneWidget);
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(controller.handleBack(), isTrue);
    await tester.pumpAndSettle();

    expect(find.byType(SearchPage), findsOneWidget);
    expect(find.byTooltip('返回'), findsNothing);
    expect(find.text('测试热搜一号'), findsAtLeastNWidgets(1));
    expect(controller.handleBack(), isFalse);

    await tester.tap(find.text('测试热搜一号').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('测试热搜一号'), findsAtLeastNWidgets(1));
    expect(find.byTooltip('返回'), findsNothing);
  });

  testWidgets('叉号只清空文本并留在结果页，返回键才退出结果页', (tester) async {
    await tester.pumpWidget(host(const SearchPage(showBack: false)));
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('测试热搜一号'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchPage, skipOffstage: false), findsOneWidget);
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(find.byTooltip('清空搜索'), findsOneWidget);
    expect(find.text('综合'), findsOneWidget);

    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();

    expect(find.byType(SearchPage, skipOffstage: false), findsOneWidget);
    expect(find.byType(SearchPage), findsOneWidget);
    // 叉号后仍停在结果页：标签页和旧结果不动，只清空输入框。
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(find.text('综合'), findsOneWidget);
    expect(find.text('用户'), findsOneWidget);
    expect(find.text('话题'), findsOneWidget);
    expect(find.text('没有找到「测试热搜一号」'), findsOneWidget);
    // 搜索按钮因空文本禁用，输入框保持聚焦。
    expect(find.widgetWithText(TextButton, '搜索'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '搜索'))
          .onPressed,
      isNull,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isTrue,
    );
    expect(find.text('测试热搜一号'), findsNothing);

    // 返回键退出结果页，回到无返回键的发现落地页。
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('返回'), findsNothing);
    expect(find.widgetWithText(TextButton, '搜索'), findsNothing);
    expect(find.text('综合'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isFalse,
    );
    expect(find.text('测试热搜一号'), findsAtLeastNWidgets(1));
  });

  testWidgets('结果页搜索框铺满返回键与搜索按钮之间，不再硬凑居中', (tester) async {
    await tester.pumpWidget(host(const SearchPage(initialQuery: '测试')));
    await tester.pumpAndSettle();

    final pageWidth = tester.getSize(find.byType(SearchPage)).width;
    final field = tester.getRect(find.byType(SearchField));
    final action = tester.getRect(find.widgetWithText(TextButton, '搜索'));

    expect(field.left, lessThan(60));
    expect(field.right, lessThanOrEqualTo(action.left));
    expect(action.right, greaterThan(pageWidth - 56));
    expect(field.width, greaterThan(pageWidth * 0.8));
    expect(field.height, greaterThanOrEqualTo(44));
    expect(action.height, greaterThanOrEqualTo(44));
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
    expect(find.text('测试热搜一号'), findsOneWidget);
  });

  testWidgets('结果页清空输入后留在结果页，不切换页面也不卡在转圈', (tester) async {
    await tester.pumpWidget(host(const SearchPage(initialQuery: '测试')));
    await tester.pumpAndSettle();

    expect(find.byTooltip('清空搜索'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('综合'), findsOneWidget);
    expect(find.text('测试热搜一号'), findsNothing);
    expect(find.byType(ActivityIndicator), findsNothing);
    expect(find.byTooltip('返回'), findsOneWidget);
  });

  testWidgets('发现页输入后出现搜索按钮，点击提交进入结果页', (tester) async {
    await tester.pumpWidget(host(const SearchPage(showBack: false)));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextButton, '搜索'), findsNothing);
    await tester.enterText(find.byType(TextField), '测试');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, '搜索'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, '搜索'));
    await tester.pumpAndSettle();

    expect(find.byType(SearchPage, skipOffstage: false), findsOneWidget);
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(repo.lastQuery, '测试');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '测试',
    );
  });

  testWidgets('结果页清空后可直接输入新关键词并搜索', (tester) async {
    await tester.pumpWidget(host(const SearchPage(showBack: false)));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '旧词');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '搜索'));
    await tester.pumpAndSettle();
    expect(repo.lastQuery, '旧词');
    expect(find.byTooltip('返回'), findsOneWidget);

    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isTrue,
    );

    await tester.enterText(find.byType(TextField), '新词');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '搜索'));
    await tester.pumpAndSettle();
    expect(repo.lastQuery, '新词');
    expect(repo.searchCalls, 2);
    expect(find.byTooltip('返回'), findsOneWidget);
  });

  testWidgets('结果页修改关键词后点搜索会重新发起搜索', (tester) async {
    await tester.pumpWidget(host(const SearchPage(initialQuery: '初词')));
    await tester.pumpAndSettle();
    expect(repo.searchCalls, 1);

    await tester.enterText(find.byType(TextField), '新词');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, '搜索'));
    await tester.pumpAndSettle();

    expect(repo.searchCalls, 2);
    expect(repo.lastQuery, '新词');
  });

  testWidgets('旧关键词话题响应不会串到新搜索的话题页', (tester) async {
    final pendingA = Completer<List<TopicItem>>();
    repo.topicCompleters['A'] = pendingA;
    await tester.pumpWidget(host(const SearchPage(showBack: false)));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'A');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '搜索'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('话题'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(repo.topicCompleters, isEmpty);

    // A 的话题请求仍在途，改搜 B 并切到 B 的话题页。
    await tester.enterText(find.byType(TextField), 'B');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, '搜索'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('话题'));
    await tester.pumpAndSettle();
    expect(find.text('没有找到相关话题'), findsOneWidget);

    // A 的旧响应回来，不能覆盖 B 的话题页。
    pendingA.complete(const [TopicItem(title: '旧话题A')]);
    await tester.pumpAndSettle();
    expect(find.textContaining('旧话题A'), findsNothing);
    expect(find.text('没有找到相关话题'), findsOneWidget);
  });

  testWidgets('发现页多条搜索历史只占单行横滑轨，单榜隐藏冗余胶囊，点全部可展开管理并返回', (tester) async {
    settings.applyHotBoards(const {HotBoard.realtime});
    for (var i = 1; i <= 8; i++) {
      settings.pushSearchHistory('非常长的历史搜索关键词条目编号$i');
    }
    await tester.pumpWidget(host(const SearchPage(showBack: false)));
    await tester.pumpAndSettle();

    // 单行历史轨不挤压首屏，热搜榜与第一条热搜仍在视口上方可见。
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('热搜榜'), findsOneWidget);
    expect(find.text('测试热搜一号'), findsOneWidget);
    // 单榜设置下不渲染孤立的「全部热搜」切换胶囊。
    expect(find.text('全部热搜'), findsNothing);

    final historyTop = tester.getTopLeft(find.text('全部')).dy;
    final hotTop = tester.getTopLeft(find.text('测试热搜一号')).dy;
    expect(hotTop - historyTop, lessThan(140));

    // 切回多榜设置后展示横向榜单切换胶囊。
    settings.applyHotBoards(const {HotBoard.realtime, HotBoard.fun});
    await tester.pumpAndSettle();
    expect(find.text('全部热搜'), findsOneWidget);
    expect(find.text('文娱'), findsOneWidget);

    // 点击「全部」进入完整搜索历史管理视图。
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(find.text('搜索历史'), findsOneWidget);
    expect(find.text('清空全部'), findsOneWidget);
    expect(find.byTooltip('返回'), findsOneWidget);

    // 点击「清空全部」自动退出历史视图回到热搜发现页。
    await tester.tap(find.text('清空全部'));
    await tester.pumpAndSettle();
    expect(settings.searchHistory, isEmpty);
    expect(find.text('全部'), findsNothing);
    expect(find.text('测试热搜一号'), findsOneWidget);
  });
}
