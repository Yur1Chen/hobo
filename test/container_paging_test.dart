import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/api.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/ui/widgets/feed_list.dart';

Map<String, dynamic> _json(String text) {
  final decoded = jsonDecode(text);
  return {for (final e in (decoded as Map).entries) e.key.toString(): e.value};
}

void main() {
  group('容器接口访客翻页到底', () {
    test('访客续页返回 ok:-100 时当到底，不抛错', () {
      final page = parseContainerPage(
        _json('{"ok":-100,"url":"https://passport.weibo.com/sso/signin"}'),
        guest: true,
        continuing: true,
      );
      expect(page.items, isEmpty);
      expect(page.sinceId, isNull);
    });

    test('登录态续页返回 ok:-100 仍按失败处理', () {
      expect(
        () => parseContainerPage(
          _json('{"ok":-100,"msg":"请先登录"}'),
          guest: false,
          continuing: true,
        ),
        throwsA(isA<ApiException>()),
      );
    });

    test('since_id / page>1 识别为续页', () {
      expect(isContainerContinuation('1', const {}), isTrue);
      expect(isContainerContinuation(null, const {'page': '2'}), isTrue);
      expect(isContainerContinuation(null, const {}), isFalse);
      expect(isContainerContinuation(null, const {'page': '1'}), isFalse);
    });

    test('访客第一页正常返回列表与游标', () {
      final page = parseContainerPage(
        _json('''{
          "ok": 1,
          "data": {
            "cardlistInfo": {"since_id": "1"},
            "cards": [
              {"mblog": {
                "id": "5001", "mid": "5001",
                "created_at": "Mon Nov 17 10:23:45 +0800 2025",
                "text": "访客第一条",
                "user": {"id": "1", "screen_name": "博主"}
              }}
            ]
          }
        }'''),
        guest: true,
        continuing: false,
      );
      expect(page.items, hasLength(1));
      expect(page.sinceId, '1');
    });

    test('访客信息流续页到底后停止加载，不报错也不空转', () async {
      final controller = FeedController((cursor, {required force}) async {
        if (cursor == null) {
          return parseContainerPage(
            _json('''{
              "ok": 1,
              "data": {
                "cardlistInfo": {"since_id": "1"},
                "cards": [
                  {"mblog": {
                    "id": "5001", "mid": "5001",
                    "created_at": "Mon Nov 17 10:23:45 +0800 2025",
                    "text": "访客第一条",
                    "user": {"id": "1", "screen_name": "博主"}
                  }}
                ]
              }
            }'''),
            guest: true,
            continuing: false,
          );
        }
        return parseContainerPage(
          _json('{"ok":-100,"url":"https://passport.weibo.com/sso/signin"}'),
          guest: true,
          continuing: true,
        );
      });
      addTearDown(controller.dispose);

      await controller.refresh();
      expect(controller.items, hasLength(1));
      expect(controller.atEnd, isFalse);

      await controller.loadMore();
      expect(controller.atEnd, isTrue);
      expect(controller.items, hasLength(1));
      expect(controller.error, isNull);
    });
  });

  group('访客推荐流网页版 hottimeline', () {
    String pageJson(int id) =>
        '{"ok":1,"statuses":[{"id":$id,"idstr":"$id","mid":"$id",'
        '"created_at":"Wed Dec 16 15:26:38 +0800 2026",'
        '"text":"网页版推荐 $id",'
        '"user":{"id":1,"screen_name":"博主"},'
        '"pic_ids":["abc"],'
        '"pic_infos":{"abc":{"largest":{"url":"https://wx1.sinaimg.cn/large/abc.jpg","width":1200,"height":1600}}}}]}';

    test('按 max_id 页码返回列表与下一页游标', () {
      final first = parseHotTimelinePage(_json(pageJson(5001)), page: 0);
      expect(first.items, hasLength(1));
      expect(first.items.single.id, '5001');
      expect(first.items.single.pics, hasLength(1));
      expect(first.sinceId, '1');

      final empty = parseHotTimelinePage(
        _json('{"ok":1,"statuses":[]}'),
        page: 3,
      );
      expect(empty.items, isEmpty);
      expect(empty.sinceId, isNull);
    });

    test('访客 cookie 被拒时提示登录后可用', () {
      expect(
        () => parseHotTimelinePage(_json('{"ok":-100}'), page: 0),
        throwsA(
          isA<ApiException>().having((e) => e.message, 'message', contains('登录')),
        ),
      );
    });

    test('FeedController 可连续加载多页，不提前到底', () async {
      var calls = 0;
      final controller = FeedController((cursor, {required force}) async {
        final page = int.tryParse(cursor ?? '') ?? 0;
        calls++;
        return parseHotTimelinePage(_json(pageJson(5001 + page)), page: page);
      });
      addTearDown(controller.dispose);

      await controller.refresh();
      expect(controller.items.map((s) => s.id), ['5001']);
      expect(controller.atEnd, isFalse);

      await controller.loadMore();
      await controller.loadMore();
      expect(calls, 3);
      expect(controller.items.map((s) => s.id), ['5001', '5002', '5003']);
      expect(controller.atEnd, isFalse);
      expect(controller.error, isNull);
    });
  });
}
