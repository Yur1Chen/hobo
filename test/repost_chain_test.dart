import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/html_text.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repost_chain.dart';

void main() {
  test('多层转发链按每个 //@ 边界拆成独立 hop', () {
    const html =
        '转发理由//<a href="https://m.weibo.cn/n/甲">@甲</a>:甲的评论//'
        '<a href="https://m.weibo.cn/n/乙">@乙</a>:乙的评论';
    final chain = parseRepostChain(html);
    expect(chain.lead.segments.map((s) => switch (s) {
      WeiboTextSegment(:final text) => text,
      WeiboLinkSegment(:final text) => text,
      _ => '',
    }).join(), '转发理由');
    expect(chain.effectiveHops.map((h) => h.author).toList(), ['@甲', '@乙']);
    expect(chain.effectiveHops[0].segments.map((s) => switch (s) {
      WeiboTextSegment(:final text) => text,
      WeiboLinkSegment(:final text) => text,
      _ => '',
    }).join(), '甲的评论');
    expect(chain.effectiveHops[1].segments.map((s) => switch (s) {
      WeiboTextSegment(:final text) => text,
      WeiboLinkSegment(:final text) => text,
      _ => '',
    }).join(), '乙的评论');
  });

  test('isTruncatedWeiboHtml 只认末尾的全文链接', () {
    expect(isTruncatedWeiboHtml('普通正文以全文结尾'), isFalse);
    expect(isTruncatedWeiboHtml('中间有<a href="/status/1">全文</a>链接的正文'), isFalse);
    expect(
      isTruncatedWeiboHtml('截断预览...<a href="/status/1">全文</a>'),
      isTrue,
    );
    expect(
      isTruncatedWeiboHtml('截断预览...<a href="/status/1">全文</a>  \n'),
      isTrue,
    );
  });

  test('parseRepostPage 无 total 时按原始条数判定 hasMore', () {
    final raw = <Map<String, dynamic>>[
      for (var i = 0; i < 10; i++)
        {
          'id': '$i',
          'text': '转发 $i',
          'user': {'id': 'u$i', 'screen_name': '用户$i'},
        },
    ];
    // 第一条缺 id 会被 Status.from 丢弃，但原始页仍有 10 条。
    raw[0] = {'text': '无效条目'};
    final page = parseRepostPage(
      jsonDecode(jsonEncode({'ok': 1, 'data': {'data': raw}}))
          as Map<String, dynamic>,
    );
    expect(page.items.length, 9);
    expect(page.hasMore, isTrue);
  });
}
