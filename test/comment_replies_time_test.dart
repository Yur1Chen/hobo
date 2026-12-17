// 评论区按时间排序楼中楼回归测试（不涉及头衔标识）。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';

Map<String, dynamic> _json(String raw) {
  final decoded = jsonDecode(raw);
  return {for (final e in (decoded as Map).entries) e.key.toString(): e.value};
}

void main() {
  group('按时间排序评论（buildComments flow=1）与楼中楼解析', () {
    test('保留一级评论楼中楼预览、total_number、游标以及正确的子评论回复目标', () {
      final root = _json('''
      {
        "ok": 1,
        "max_id": 5376503424484988,
        "max_id_type": 0,
        "data": [
          {
            "idstr": "5376504214586427",
            "rootidstr": "5376504214586427",
            "created_at": "Tue Dec 15 21:39:17 +0800 2026",
            "text": "平安",
            "source": "广东",
            "like_counts": 12,
            "total_number": 10,
            "user": {"idstr": "8418979552", "screen_name": "小鱼"},
            "comments": [
              {
                "idstr": "5376504290000001",
                "rootidstr": "5376504214586427",
                "created_at": "Tue Dec 15 21:39:30 +0800 2026",
                "text": "直接回复顶层",
                "user": {"idstr": "111", "screen_name": "粉丝甲"},
                "reply_comment": {
                  "idstr": "5376504214586427",
                  "text": "平安",
                  "user": {"idstr": "8418979552", "screen_name": "小鱼"}
                }
              },
              {
                "idstr": "5376504290000002",
                "rootidstr": "5376504214586427",
                "created_at": "Tue Dec 15 21:39:50 +0800 2026",
                "text": "同意你的看法",
                "user": {"idstr": "222", "screen_name": "粉丝乙"},
                "reply_comment": {
                  "idstr": "5376504290000001",
                  "text": "直接回复顶层",
                  "user": {"idstr": "111", "screen_name": "粉丝甲"}
                }
              }
            ]
          }
        ]
      }
      ''');

      final page = parseBuildCommentsPage(root);
      expect(page.maxId, '5376503424484988');
      expect(page.items.length, 1);

      final parent = page.items.single;
      expect(parent.replyCount, 10);
      expect(parent.replies.length, 2);

      // 直接回复 rootid 的子评论不重复套一层 reply。
      final sub1 = parent.replies[0];
      expect(sub1.reply, isNull);

      // 回复另一条子评论的回复正确保留 reply.user。
      final sub2 = parent.replies[1];
      expect(sub2.reply?.user?.name, '粉丝甲');
    });

    test('兜底旧接口 api/comments/show 的 reply_text 也能解析出被回复内容', () {
      final legacy = Comment.from(
        _json('''
        {
          "id": "c3",
          "text": "回复@小明:确实",
          "reply_id": "c0",
          "reply_text": "原评论内容",
          "user": {"id": "3", "screen_name": "小红"}
        }
        '''),
      )!;
      expect(legacy.reply, isNotNull);
      expect(legacy.reply!.id, 'c0');
      expect(legacy.reply!.plainText, '原评论内容');
    });

    test('parseBuildCommentsPage 支持 desktop: 游标前缀与 depth=1 的 total_number', () {
      final root = _json('''
      {
        "ok": 1,
        "max_id": "778899",
        "max_id_type": 1,
        "total_number": 23,
        "data": [
          {
            "idstr": "9001",
            "rootidstr": "8000",
            "text": "楼中楼回复",
            "user": {"idstr": "9", "screen_name": "子回复"}
          }
        ]
      }
      ''');
      final page = parseBuildCommentsPage(
        root,
        depth: 1,
        cursorPrefix: 'desktop:',
      );
      expect(page.items.length, 1);
      expect(page.maxId, 'desktop:778899');
      expect(page.maxIdType, 1);
      expect(page.nextPage, 23);

      final ended = parseBuildCommentsPage(
        _json('{"ok": 1, "max_id": "0", "data": []}'),
      );
      expect(ended.maxId, isEmpty);
    });

    test('replyCount 不小于实际内联回复数', () {
      final comment = Comment.from(
        _json('''
        {
          "id": "c4",
          "text": "评论",
          "total_number": 1,
          "user": {"id": "4", "screen_name": "博主"},
          "comments": [
            {"id": "r1", "text": "回复一"},
            {"id": "r2", "text": "回复二"}
          ]
        }
        '''),
      )!;
      expect(comment.replies.length, 2);
      expect(comment.replyCount, 2);
    });
  });
}
