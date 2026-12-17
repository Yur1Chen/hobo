import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/feed_header.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _host(Settings settings, Widget child) {
  return ChangeNotifierProvider<Settings>.value(
    value: settings,
    child: Consumer<Settings>(
      builder: (context, s, _) => PrismApp(
        theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
        liquidGlass: s.blurEffects ? LiquidGlassQuality.standard : null,
        localizationsDelegates: HoboUiLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, inner) => ViewScope(
          size: MediaQuery.sizeOf(context),
          isMobile: true,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: child,
      ),
    ),
  );
}

const _tabs = [
  FeedTabSelection(FeedTabItem.follow),
  FeedTabSelection(FeedTabItem.recommend),
  FeedTabSelection(FeedTabItem.circle),
];

void main() {
  late Settings settings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'blur_effects': false});
    final prefs = await SharedPreferences.getInstance();
    settings = Settings(prefs);
  });

  testWidgets('单行顶栏只保留菜单、栏目下拉、发微博三个按钮', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var menu = 0;
    var compose = 0;
    await tester.pumpWidget(
      _host(
        settings,
        Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 390,
            child: FeedHeader(
              topPadding: 0,
              tabs: _tabs,
              selected: _tabs.first,
              onSelectTab: (_) {},
              onCompose: () => compose++,
              onMenu: () => menu++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('feed-menu-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('feed-tab-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('feed-compose-button')), findsOneWidget);
    expect(find.text('关注'), findsOneWidget);
    expect(find.text('推荐'), findsNothing);
    expect(find.text('搜索'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('feed-menu-button')));
    await tester.tap(find.byKey(const ValueKey('feed-compose-button')));
    expect(menu, 1);
    expect(compose, 1);
  });

  testWidgets('栏目下拉列出全部栏目并回传选中项', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    FeedTabSelection? picked;
    await tester.pumpWidget(
      _host(
        settings,
        Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 390,
            child: FeedHeader(
              topPadding: 0,
              tabs: _tabs,
              selected: _tabs.first,
              onSelectTab: (tab) => picked = tab,
              onCompose: () {},
              onMenu: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('feed-tab-button')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('feed-tab-option-follow')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('feed-tab-option-recommend')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('feed-tab-option-circle')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('feed-tab-option-recommend')));
    await tester.pumpAndSettle();
    expect(picked?.key, 'recommend');
    expect(
      find.byKey(const ValueKey('feed-tab-option-recommend')),
      findsNothing,
    );
  });

  testWidgets('左侧边栏只有超话、浏览历史、收藏、草稿箱、设置五个入口', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    late BuildContext hostContext;
    await tester.pumpWidget(
      _host(
        settings,
        Builder(
          builder: (context) {
            hostContext = context;
            return const SizedBox.expand();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    FeedSidebarAction? result;
    final pending = showFeedSidebar(hostContext).then((value) => result = value);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('feed-sidebar-supertopic')), findsOneWidget);
    expect(find.byKey(const ValueKey('feed-sidebar-history')), findsOneWidget);
    expect(find.byKey(const ValueKey('feed-sidebar-favorites')), findsOneWidget);
    expect(find.byKey(const ValueKey('feed-sidebar-drafts')), findsOneWidget);
    expect(find.byKey(const ValueKey('feed-sidebar-settings')), findsOneWidget);
    expect(find.text('搜索'), findsNothing);

    final favoritesY = tester
        .getTopLeft(find.byKey(const ValueKey('feed-sidebar-favorites')))
        .dy;
    final draftsY = tester
        .getTopLeft(find.byKey(const ValueKey('feed-sidebar-drafts')))
        .dy;
    final settingsY = tester
        .getTopLeft(find.byKey(const ValueKey('feed-sidebar-settings')))
        .dy;
    expect(favoritesY, lessThan(draftsY));
    expect(draftsY, lessThan(settingsY));

    await tester.tap(find.byKey(const ValueKey('feed-sidebar-history')));
    await tester.pumpAndSettle();
    await pending;
    expect(result, FeedSidebarAction.history);

    FeedSidebarAction? draftsResult;
    final draftsPending = showFeedSidebar(
      hostContext,
    ).then((value) => draftsResult = value);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('feed-sidebar-drafts')));
    await tester.pumpAndSettle();
    await draftsPending;
    expect(draftsResult, FeedSidebarAction.drafts);
  });
}
