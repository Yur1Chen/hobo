import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/app_version.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/notice_center.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/appearance_settings_page.dart';
import 'package:hobo/ui/pages/browse_settings_page.dart';
import 'package:hobo/ui/pages/data_settings_page.dart';
import 'package:hobo/ui/pages/interaction_settings_page.dart';
import 'package:hobo/ui/pages/library_pages.dart';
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
    tmp = Directory.systemTemp.createTempSync('hobo_settings_hierarchy_test_');
    settings = Settings(prefs);
    settings.applyNotifyInterval(NotifyInterval.off);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
    center = NoticeCenter(
      repo: repo,
      settings: settings,
      store: store,
      commentLoader: ({required force}) async => const NoticeBatch<Comment>([]),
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

  Widget host() {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        Provider.value(value: store),
        ChangeNotifierProvider.value(value: tags),
        ChangeNotifierProvider.value(value: repo),
        ChangeNotifierProvider.value(value: center),
        ChangeNotifierProvider.value(value: chrome),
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
        home: const SettingsPage(),
      ),
    );
  }

  testWidgets('设置首页只展示分类入口，具体设置不在首页展开', (tester) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();

    for (final label in ['外观', '浏览', '互动', '通知', '数据', '关于 Mambo']) {
      expect(find.text(label), findsWidgets, reason: '缺少分类「$label」');
    }
    expect(find.text('版本 ${AppVersion.displayVersion}'), findsOneWidget);
    for (final detail in ['深色模式', '点赞前确认', '评论通知', '清除接口缓存']) {
      expect(find.text(detail), findsNothing, reason: '「$detail」不应再出现在首页');
    }
  });

  testWidgets('六个分类入口分别进入对应页面，返回键回到设置首页', (tester) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();

    Future<void> enter(String title) async {
      final row = tester.widget<HoboRow>(
        find
            .ancestor(of: find.text(title), matching: find.byType(HoboRow))
            .first,
      );
      expect(row.onPressed, isNotNull, reason: '「$title」应该是可进入的分类入口');
      row.onPressed!();
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.tap(find.byType(HoboBackButton));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);
    }

    Future<void> expectLabels(List<String> labels) async {
      for (final label in labels) {
        expect(find.text(label), findsWidgets, reason: '缺少「$label」');
      }
    }

    await enter('外观');
    expect(find.byType(AppearanceSettingsPage), findsOneWidget);
    await expectLabels([
      '主题与颜色',
      '字体与质感',
      '应用图标',
      '深色模式',
      '强调色',
      '卡片跟随壁纸取色',
      '字体与字号',
      '模糊效果',
      '底栏液态玻璃样式',
    ]);
    await back();

    await enter('浏览');
    expect(find.byType(BrowseSettingsPage), findsOneWidget);
    await expectLabels([
      '首页与栏目',
      '图片与视频',
      '微博页栏目',
      '本地关注取数账号',
      '附近城市',
      '热搜榜',
      '看图默认画质',
      '视频倍速',
    ]);
    await back();

    await enter('互动');
    expect(find.byType(InteractionSettingsPage), findsOneWidget);
    await expectLabels(['点赞前确认', '底栏「我」显示头像', '长按「我」快捷切号']);
    await back();

    await enter('通知');
    expect(find.byType(NotificationSettingsPage), findsOneWidget);
    await expectLabels(['通知中心', '提醒方式', '评论通知', '点赞通知', '新通知横幅', '自动检查']);
    await back();

    await enter('数据');
    expect(find.byType(DataSettingsPage), findsOneWidget);
    await expectLabels(['清除接口缓存', '清除浏览历史']);
    await back();

    await enter('关于 Mambo');
    expect(find.byType(AboutPage), findsOneWidget);
    await back();
  });

  testWidgets('互动页开关仍直接作用于设置', (tester) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();

    final row = tester.widget<HoboRow>(
      find.ancestor(of: find.text('互动'), matching: find.byType(HoboRow)).first,
    );
    row.onPressed!();
    await tester.pumpAndSettle();

    final before = settings.confirmLike;
    final toggle = find.descendant(
      of: find.ancestor(of: find.text('点赞前确认'), matching: find.byType(HoboRow)),
      matching: find.byType(Switch),
    );
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(settings.confirmLike, !before);
  });
}
