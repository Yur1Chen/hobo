// Issue #18 回归测试：
// 1. 多账号保存/恢复完整多域 Cookie（含 .weibo.com），且续期同步写回账号表；
// 2. switchAccount / logout / enterLocalMode 保持会话、localMode 与 WebView Cookie 一致；
// 3. 添加账号页取消返回时不改写 localMode、不丢失原账号态。
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/pages/login_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory dir;
  late Store store;
  late Settings settings;
  late Repo repo;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hobo_multi_acc_');
    store = await Store.open(dir);
    SharedPreferences.setMockInitialValues({});
    settings = Settings(await SharedPreferences.getInstance());
    store.saveVisitorCookie('SUB=visitor_mock; SUBP=visitor_mock_p');
    repo = Repo(
      store: store,
      settings: settings,
      followTags: FollowTags(store),
    );
  });

  tearDown(() async {
    repo.dispose();
    await store.flushWrites();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('多账号 A -> B -> A 切换完整保留 .weibo.cn 与 .weibo.com 多域 Cookie', () async {
    const accountA = Account(
      uid: '1001',
      name: '账号A',
      avatar: '',
      cookie: 'SUB=subA; SUBP=subpA',
      cookies: {
        '.weibo.cn': 'SUB=subA\nSUBP=subpA',
        '.weibo.com': 'SUB=subA_pc\nXSRF-TOKEN=xsrfA',
      },
    );
    const accountB = Account(
      uid: '2002',
      name: '账号B',
      avatar: '',
      cookie: 'SUB=subB; SUBP=subpB',
      cookies: {
        '.weibo.cn': 'SUB=subB\nSUBP=subpB',
        '.weibo.com': 'SUB=subB_pc\nXSRF-TOKEN=xsrfB',
      },
    );

    store.saveAccount(accountA);
    store.saveAccount(accountB);
    await store.flushWrites();

    // 重新打开 Store 验证磁盘序列化保留完整域名表。
    final reopened = await Store.open(dir);
    final loaded = reopened.accounts();
    expect(loaded.length, 2);
    final loadedA = loaded.firstWhere((a) => a.uid == '1001');
    expect(loadedA.cookies.keys, containsAll(['.weibo.cn', '.weibo.com']));

    await repo.switchAccount(accountB);
    expect(repo.session?.uid, '2002');
    expect(repo.session?.cookies['.weibo.com'], contains('XSRF-TOKEN=xsrfB'));

    await repo.switchAccount(loadedA);
    expect(repo.session?.uid, '1001');
    expect(repo.session?.cookies.keys, containsAll(['.weibo.cn', '.weibo.com']));
    expect(repo.session?.cookies['.weibo.com'], contains('XSRF-TOKEN=xsrfA'));
  });

  test('Cookie 续期（updateCookies）会同步更新 accounts.json 中对应账号的域名表', () async {
    const accountA = Account(
      uid: '1001',
      name: '账号A',
      avatar: '',
      cookie: 'SUB=oldSub',
      cookies: {'.weibo.cn': 'SUB=oldSub'},
    );
    store.saveAccount(accountA);
    await repo.switchAccount(accountA);

    store.updateCookies({
      '.weibo.cn': 'SUB=newSub',
      '.weibo.com': 'XSRF-TOKEN=freshToken',
    });

    final updated = store.accounts().firstWhere((a) => a.uid == '1001');
    expect(updated.cookie, contains('SUB=newSub'));
    expect(updated.cookies['.weibo.com'], 'XSRF-TOKEN=freshToken');
  });

  test('已登录时主动进入纯本地浏览：清除当前会话且保留已保存账号列表', () async {
    const accountA = Account(
      uid: '1001',
      name: '账号A',
      avatar: '',
      cookie: 'SUB=subA',
      cookies: {'.weibo.cn': 'SUB=subA'},
    );
    store.saveAccount(accountA);
    await repo.switchAccount(accountA);
    expect(repo.hasSession(), isTrue);
    expect(settings.localMode, isFalse);

    await repo.enterLocalMode();
    expect(repo.hasSession(), isFalse);
    expect(repo.session, isNull);
    expect(settings.localMode, isTrue);
    // 已保存账号仍留在账号表里，随时可以一键切回。
    expect(store.accounts().map((a) => a.uid), ['1001']);
  });

  testWidgets('添加账号取消返回后，保持原账号登录态且不错误开启纯本地模式', (tester) async {
    const accountA = Account(
      uid: '1001',
      name: '账号A',
      avatar: '',
      cookie: 'SUB=subA',
      cookies: {'.weibo.cn': 'SUB=subA', '.weibo.com': 'XSRF-TOKEN=xsrfA'},
    );
    await tester.runAsync(() async {
      store.saveAccount(accountA);
      await repo.switchAccount(accountA);
      await store.flushWrites();
    });
    expect(repo.hasSession(), isTrue);
    expect(settings.localMode, isFalse);

    late BuildContext hostContext;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<Settings>.value(value: settings),
          ChangeNotifierProvider<Repo>.value(value: repo),
          Provider<Store>.value(value: store),
        ],
        child: PrismApp(
          theme: hoboTheme(brightness: Brightness.light, accentArgb: 0xFF007AFF),
          builder: (context, child) => AdaptiveLayoutScope(
            layout: AdaptiveLayout.phone,
            child: ViewScope(
              size: const Size(412, 915),
              isMobile: true,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
          home: Builder(
            builder: (context) {
              hostContext = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pump();

    Navigator.of(hostContext).push<bool>(
      PageRouteBuilder<bool>(
        pageBuilder: (_, _, _) => LoginPage(
          addAccount: true,
          webSlotBuilder: (_) => const SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 添加账号页不显示「不登录，纯本地浏览」。
    expect(find.text('不登录，纯本地浏览'), findsNothing);

    // 点击左上角返回取消添加。
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();

    expect(settings.localMode, isFalse);
    expect(repo.hasSession(), isTrue);
    expect(repo.session?.uid, '1001');
  });
}
