import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/api.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory dir;
  late Store store;
  late Settings settings;
  late Repo repo;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hobo_cookie_guard_');
    store = await Store.open(dir);
    SharedPreferences.setMockInitialValues({});
    settings = Settings(await SharedPreferences.getInstance());
    store.saveVisitorCookie('SUB=visitor_mock; SUBP=visitor_mock_p');
    repo = Repo(
      store: store,
      settings: settings,
      followTags: FollowTags(store),
    );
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
    store.saveAccount(accountA);
    await repo.switchAccount(accountA);
  });

  tearDown(() async {
    repo.dispose();
    await store.flushWrites();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('其他账号 cookie 的响应 Set-Cookie 不会污染当前账号与账号表', () async {
    final before = store.accounts().firstWhere((a) => a.uid == '1001');
    Api.cookieSink!(
      Uri.parse('https://m.weibo.cn/api/config'),
      ['SUB=subB; Path=/; Domain=.weibo.cn'],
      'SUB=subB; SUBP=subBp',
    );
    await store.flushWrites();
    expect(repo.session?.uid, '1001');
    expect(repo.session?.cookies['.weibo.cn'], contains('SUB=subA'));
    expect(repo.session?.cookies['.weibo.cn'], isNot(contains('subB')));
    final after = store.accounts().firstWhere((a) => a.uid == '1001');
    expect(after.cookies['.weibo.cn'], before.cookies['.weibo.cn']);
    expect(after.cookie, before.cookie);
  });

  test('当前账号 cookie 的响应会正常续期并回写账号表', () async {
    Api.cookieSink!(
      Uri.parse('https://m.weibo.cn/api/config'),
      ['ALF=alfA; Path=/; Domain=.weibo.cn'],
      'SUB=subA; SUBP=subpA',
    );
    await store.flushWrites();
    expect(repo.session?.cookies['.weibo.cn'], contains('ALF=alfA'));
    final after = store.accounts().firstWhere((a) => a.uid == '1001');
    expect(after.cookies['.weibo.cn'], contains('ALF=alfA'));
  });

  test('SUB 已被删的续期 cookie 不会回写账号表', () async {
    final before = store.accounts().firstWhere((a) => a.uid == '1001');
    store.updateCookies({'.weibo.cn': 'SUBP=only'});
    await store.flushWrites();
    final after = store.accounts().firstWhere((a) => a.uid == '1001');
    expect(after.cookies['.weibo.cn'], before.cookies['.weibo.cn']);
    expect(after.cookie, before.cookie);
  });
}
