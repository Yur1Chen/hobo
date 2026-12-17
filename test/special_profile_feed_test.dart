// Issue #17 回归测试（数据层）：
// 1. 特别关注组合游标与远端 + 本机合并分页；
// 2. 博主主页桌面端 mymblog 解析、移动端 page 兜底翻页与本人推广博保留。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';

Map<String, dynamic> _json(String raw) {
  final decoded = jsonDecode(raw);
  return {for (final e in (decoded as Map).entries) e.key.toString(): e.value};
}

Status _status(String id, {String uid = '1'}) => Status(
  id: id,
  mid: id,
  textHtml: '微博 $id',
  createdAt: '2026-12-15 10:00:00',
  source: 'iPhone',
  user: User(id: uid, name: '博主$uid'),
);

void main() {
  group('博主主页与卡片解析', () {
    test('cardlistInfo 缺少 since_id 但给出 page 时产出 page:N 游标，不提前到底', () {
      final root = _json('''
      {
        "ok": 1,
        "data": {
          "cardlistInfo": {"containerid": "1076035888671022", "total": 1800, "page": 2},
          "cards": [
            {"card_type": 9, "mblog": {"id": "1001", "text": "第一条", "user": {"id": "5888671022", "screen_name": "博主"}}},
            {"card_type": 11, "card_group": [
              {"card_type": 11, "card_group": [
                {"card_type": 9, "mblog": {"id": "1002", "text": "嵌套组里的微博", "user": {"id": "5888671022", "screen_name": "博主"}}}
              ]}
            ]}
          ]
        }
      }
      ''');
      final page = parseCards(root, allowPromotedUid: '5888671022');
      expect(page.items.map((s) => s.id).toList(), ['1001', '1002']);
      expect(page.sinceId, 'page:2');
    });

    test('同一条微博在嵌套卡片里重复出现时按 id 去重', () {
      final root = _json('''
      {
        "ok": 1,
        "data": {
          "cardlistInfo": {"since_id": "999"},
          "cards": [
            {"mblog": {"id": "3001", "text": "正文", "user": {"id": "1", "screen_name": "博主"}}},
            {"card_group": [
              {"mblog": {"id": "3001", "text": "正文", "user": {"id": "1", "screen_name": "博主"}}},
              {"mblog": {"id": "3002", "text": "另一条", "user": {"id": "1", "screen_name": "博主"}}}
            ]}
          ]
        }
      }
      ''');
      final page = parseCards(root);
      expect(page.items.map((s) => s.id).toList(), ['3001', '3002']);
    });

    test('博主自己主页的粉丝头条/商业博不隐藏，第三方广告博照常过滤', () {
      final root = _json('''
      {
        "ok": 1,
        "data": {
          "cardlistInfo": {"since_id": "999"},
          "cards": [
            {"card_type": 9, "mblog": {
              "id": "2001", "text": "博主自己的商业合作", "mark": "1_reallog_mark_ad:1|WeiboAD",
              "user": {"id": "888", "screen_name": "博主A"}
            }},
            {"card_type": 9, "mblog": {
              "id": "2002", "text": "第三方信息流广告", "mark": "1_reallog_mark_ad:1|WeiboAD",
              "user": {"id": "999", "screen_name": "广告主"}
            }}
          ]
        }
      }
      ''');
      final profilePage = parseCards(root, allowPromotedUid: '888');
      expect(profilePage.items.map((s) => s.id).toList(), ['2001']);

      final feedPage = parseCards(root);
      expect(feedPage.items, isEmpty);
    });

    test('桌面端 mymblog 解析产出 desktop:<page>:<since_id> 游标并识别到底', () {
      final root = _json('''
      {
        "ok": 1,
        "data": {
          "since_id": "5000000001kp2",
          "list": [
            {"idstr": "5001", "mid": "5001", "text": "桌面第一条", "user": {"idstr": "777", "screen_name": "大V"}},
            {"idstr": "5000", "mid": "5000", "text": "桌面商业博", "mark": "WeiboAD", "user": {"idstr": "777", "screen_name": "大V"}}
          ]
        }
      }
      ''');
      final p1 = parseDesktopUserStatuses(root, uid: '777', page: 1);
      expect(p1.items.map((s) => s.id).toList(), ['5001', '5000']);
      expect(p1.sinceId, 'desktop:2:5000000001kp2');
      expect(p1.hasMore, isTrue);

      final parsed = parseDesktopUserCursor(p1.sinceId);
      expect(parsed?.page, 2);
      expect(parsed?.sinceId, '5000000001kp2');

      final endRoot = _json('{"ok": 1, "data": {"since_id": "", "list": []}}');
      final endPage = parseDesktopUserStatuses(
        endRoot,
        uid: '777',
        page: 2,
        currentSinceId: '5000000001kp2',
      );
      expect(endPage.items, isEmpty);
      expect(endPage.sinceId, isNull);
      expect(endPage.hasMore, isFalse);
    });
  });

  group('特别关注组合分页', () {
    test('远端分组有下一页时保留游标，且本机更旧的微博等待下一页不乱序提前', () {
      final page1 = mergeSpecialGroupAndLocal(
        gid: 'g_special',
        remoteItems: [_status('100', uid: 'r1'), _status('90', uid: 'r2')],
        remoteNext: '90',
        localUids: const ['l1'],
        localFetched: {
          'l1': [_status('95', uid: 'l1'), _status('80', uid: 'l1')],
        },
        prevLocalCursor: const {},
        localDone: const {},
      );

      // 80 落在远端本页最旧条目 90 之前，留待下一页输出。
      expect(page1.items.map((s) => s.id).toList(), ['100', '95', '90']);
      expect(page1.sinceId, isNotNull);
      final cursor1 = SpecialFeedCursor.parse(page1.sinceId);
      expect(cursor1?.mode, 'group');
      expect(cursor1?.gid, 'g_special');
      expect(cursor1?.remote, '90');
      expect(cursor1?.local['l1'], '95');
    });

    test('远端分组到底后继续翻本机用户，全部到底才返回 null 游标', () {
      final page = mergeSpecialGroupAndLocal(
        gid: 'g_special',
        remoteItems: const [],
        remoteNext: null,
        localUids: const ['l1'],
        localFetched: {
          'l1': [_status('80', uid: 'l1'), _status('70', uid: 'l1')],
        },
        prevLocalCursor: const {'l1': '95'},
        localDone: const {'l1'},
      );
      expect(page.items.map((s) => s.id).toList(), ['80', '70']);
      expect(page.sinceId, isNull);
      expect(page.hasMore, isFalse);
    });

    test('远端最后一页超过 pageSize 时完整保留所有远端条目，不丢尾部微博', () {
      // 远端最后一页 25 条（groupFeed 每页 25 条），混合一个本机额外标记用户的新旧两条。
      final remote = [
        for (var i = 0; i < 25; i++) _status('${100 - i}', uid: 'r$i'),
      ];
      final page1 = mergeSpecialGroupAndLocal(
        gid: 'g_special',
        remoteItems: remote,
        remoteNext: null,
        localUids: const ['l1'],
        localFetched: {
          'l1': [_status('200', uid: 'l1'), _status('50', uid: 'l1')],
        },
        prevLocalCursor: const {},
        localDone: const {},
      );
      final ids = page1.items.map((s) => s.id).toList();
      for (final s in remote) {
        expect(ids, contains(s.id), reason: '远端最后一页的 ${s.id} 不能被截掉');
      }
      expect(ids.first, '200');
      expect(ids, isNot(contains('50')), reason: '更旧的本机微博留给下一页');
      expect(page1.sinceId, isNotNull);
      final cursor = SpecialFeedCursor.parse(page1.sinceId);
      expect(cursor?.mode, 'group');
      expect(cursor?.remote, isNull);
      expect(cursor?.local['l1'], '200');

      final page2 = mergeSpecialGroupAndLocal(
        gid: 'g_special',
        remoteItems: const [],
        remoteNext: null,
        localUids: const ['l1'],
        localFetched: {
          'l1': [_status('50', uid: 'l1')],
        },
        prevLocalCursor: cursor?.local ?? const {},
        localDone: const {'l1'},
      );
      expect(page2.items.map((s) => s.id).toList(), ['50']);
      expect(page2.sinceId, isNull);
    });

    test('SpecialFeedCursor 编码解码往返保留各模式字段', () {
      const users = SpecialFeedCursor(
        mode: 'users',
        local: {'100': '900'},
      );
      final parsed = SpecialFeedCursor.parse(users.encode());
      expect(parsed?.mode, 'users');
      expect(parsed?.local['100'], '900');

      const friends = SpecialFeedCursor(mode: 'friends', friends: 'max-2');
      final parsedFriends = SpecialFeedCursor.parse(friends.encode());
      expect(parsedFriends?.mode, 'friends');
      expect(parsedFriends?.friends, 'max-2');
    });
  });
}
