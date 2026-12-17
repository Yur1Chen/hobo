import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/cookie_vault.dart';
import 'package:hobo/data/html_text.dart';
import 'package:hobo/data/links.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/super_topic_id.dart';

Map<String, dynamic> json(String text) {
  final decoded = jsonDecode(text);
  return {for (final e in (decoded as Map).entries) e.key.toString(): e.value};
}

void main() {
  group('卡片解析', () {
    test('mblog 与转发都解析，推广博被丢掉', () {
      final root = json('''
      {
        "ok": 1,
        "data": {
          "cardlistInfo": {"since_id": "123"},
          "cards": [
            {"card_type": 9, "mblog": {
              "id": "5001", "mid": "5001", "created_at": "Mon Nov 17 10:23:45 +0800 2025",
              "text": "<a href=\\"https://m.weibo.cn/u/1\\">@小明</a> 你好 #话题# <img alt=\\"[可爱]\\" src=\\"https://img.example/emoji.png\\">",
              "source": "<a>iPhone</a>",
              "user": {"id": "1", "screen_name": "小明", "avatar_large": "https://a.example/1.jpg", "verified": true,
                       "followers_count": "72.3万", "follow_count": 12, "statuses_count": 34},
              "pics": [{"url": "https://wx1.sinaimg.cn/orj360/a.jpg"}],
              "reposts_count": 2, "comments_count": 3, "attitudes_count": 4,
              "retweeted_status": {"id": "4001", "text": "原文", "user": {"id": "2", "screen_name": "小红"}}
            }},
            {"card_type": 9, "mblog": {"id": "5002", "text": "广告", "mark": "999_reallog_mark_ad:999|WeiboAD"}}
          ]
        }
      }
      ''');
      final page = parseCards(root);
      expect(page.items.length, 1);
      expect(page.items.first.id, '5001');
      expect(page.items.first.user?.name, '小明');
      expect(page.items.first.user?.followers, 723000);
      expect(page.items.first.user?.verified, true);
      expect(page.items.first.pics.length, 1);
      expect(page.items.first.retweeted?.id, '4001');
      expect(page.items.first.source, 'iPhone');
      expect(page.items.first.mid, '5001');
      expect(page.sinceId, '123');
    });

    test('可见范围字段随 toJson 往返，信息流快照回读不丢仅粉丝可见', () {
      final original = Status.from(
        json('{"id":"7001","text":"仅粉丝可见","visible":{"type":10}}'),
      );
      expect(original, isNotNull);
      expect(original!.visibility?.type, 10);
      expect(original.visibility?.label, '仅粉丝可见');
      expect(original.visibility?.isPublic, isFalse);

      final cached = Status.from(original.toJson());
      expect(cached, isNotNull);
      expect(cached!.visibility?.type, 10);
      expect(cached.visibility?.label, '仅粉丝可见');
      expect(cached.visibility?.isPublic, isFalse);

      // 接口只给 title 提示的旧形态也要原样保留标签。
      final titleOnly = Status.from(
        json('{"id":"7002","text":"好友圈","title":{"text":"好友圈"}}'),
      );
      final roundTrip = Status.from(titleOnly!.toJson());
      expect(roundTrip, isNotNull);
      expect(roundTrip!.visibility?.label, '好友圈');
      expect(roundTrip.visibility?.isPublic, isFalse);
    });

    test('pic_ids + pic_infos 兜底、视频与投票识别', () {
      final status = Status.from(json('''
      {
        "id": "6001",
        "text": "看视频 vote_id=abc123",
        "user": {"id": "3", "screen_name": "阿强"},
        "pic_ids": ["pid1"],
        "page_info": {"type": "video", "page_title": "v", "media_info": {"stream_url_hd": "https://video.example/v.mp4"},
                      "page_pic": {"url": "https://cover.example/c.jpg"}}
      }
      '''));
      expect(status, isNotNull);
      expect(status!.pics.single.large, 'https://wx1.sinaimg.cn/large/pid1.jpg');
      expect(status.video?.url, 'https://video.example/v.mp4');
      expect(status.isVote, true);
      expect(status.voteId, 'abc123');
    });

    test('热搜广告位被跳过，排名顺延', () {
      final hot = parseHotItems(json('''
      {"data": {"cards": [{"card_group": [
        {"desc": "第一条", "card_type_name": "热"},
        {"desc": "广告位", "itemid": "is_ad_pos:1|adid:9"},
        {"desc": "第二条"}
      ]}]}}
      '''));
      expect(hot.length, 2);
      expect(hot[0].rank, 1);
      expect(hot[1].title, '第二条');
      expect(hot[1].rank, 2);
    });
  });

  group('投票对象', () {
    test('网页版详情 vote_object 解析标题、作者、选项、人数与截止时间', () {
      final status = Status.from(
        json('''
      {
        "id": "5377180291041759",
        "text": "口服螺内酯，以下不正确的是？（多选题）",
        "user": {"id": "2576278033", "screen_name": "皮肤科杨希川教授"},
        "page_info": {
          "type": "23",
          "object_type": "hudongvote",
          "card_info": {
            "vote_object": {
              "id": "2026_12263366_-_60e43e",
              "content": "口服螺内酯，以下说法不正确的是？",
              "user_id": 2576278033,
              "user_nick": "皮肤科杨希川教授",
              "is_multi_select": 1,
              "minimum": 1,
              "maximum": 2,
              "part_info": 17,
              "expire_date": 1798107947,
              "state": 1,
              "parted": 0,
              "vote_list": [
                {"id": "32490821", "content": "可以治疗男性雄激素性脱发", "part_num": "7", "part_ratio": "0.32", "selected": 0},
                {"id": "32490822", "content": "可以治疗女性痤疮", "part_num": "1", "part_ratio": "0.05", "selected": 0},
                {"id": "32490823", "content": "可以治疗女性雄激素性脱发", "part_num": "1", "part_ratio": "0.05", "selected": 0},
                {"id": "32490824", "content": "可以妊娠期使用", "part_num": "13", "part_ratio": "0.59", "selected": 0}
              ]
            }
          }
        }
      }
      '''),
      );
      expect(status, isNotNull);
      expect(status!.isVote, isTrue);
      expect(status.voteId, '2026_12263366_-_60e43e');
      final vote = status.voteInfo;
      expect(vote, isNotNull);
      expect(vote!.id, '2026_12263366_-_60e43e');
      expect(vote.title, '口服螺内酯，以下说法不正确的是？');
      expect(vote.author?.name, '皮肤科杨希川教授');
      expect(vote.options.map((o) => o.title).toList(), [
        '可以治疗男性雄激素性脱发',
        '可以治疗女性痤疮',
        '可以治疗女性雄激素性脱发',
        '可以妊娠期使用',
      ]);
      expect(vote.options.first.partRatio, closeTo(32, 0.001));
      expect(vote.options.last.partNum, '13');
      expect(vote.isMultiSelect, isTrue);
      expect(vote.maxSelect, 2);
      expect(vote.partNum, 17);
      expect(vote.expireAt?.millisecondsSinceEpoch, 1798107947 * 1000);
      expect(vote.parted, isFalse);

      // toJson / Status.from 缓存回读后投票信息完整保留。
      final cached = Status.from(status.toJson());
      expect(cached, isNotNull);
      expect(cached!.isVote, isTrue);
      expect(cached.voteId, '2026_12263366_-_60e43e');
      expect(cached.voteInfo?.id, '2026_12263366_-_60e43e');
      expect(cached.voteInfo?.title, '口服螺内酯，以下说法不正确的是？');
      expect(cached.voteInfo?.author?.name, '皮肤科杨希川教授');
      expect(cached.voteInfo?.author?.id, '2576278033');
      expect(cached.voteInfo?.isMultiSelect, isTrue);
      expect(cached.voteInfo?.maxSelect, 2);
      expect(cached.voteInfo?.partNum, 17);
      expect(cached.voteInfo?.parted, isFalse);
      expect(
        cached.voteInfo?.expireAt?.millisecondsSinceEpoch,
        1798107947 * 1000,
      );
      expect(cached.voteInfo?.options.length, 4);
      expect(cached.voteInfo?.options.first.partRatio, closeTo(32, 0.001));
      expect(cached.voteInfo?.options.last.partNum, '13');
      expect(
        cached.voteInfo?.options.every((o) => !o.selected),
        isTrue,
      );

      // 已投/选中态也要能往返。
      const voted = VoteInfo(
        id: 'v-voted',
        title: '已投',
        isMultiSelect: true,
        maxSelect: 2,
        partNum: 3,
        parted: true,
        options: [
          VoteOption(
            id: '1',
            title: '选项一',
            partNum: '2',
            partRatio: 66.7,
            selected: true,
          ),
        ],
      );
      final votedCached = Status.from(
        const Status(
          id: 'v-status',
          mid: 'v-status',
          textHtml: '投票',
          createdAt: '',
          source: '',
          isVote: true,
          voteId: 'v-voted',
          voteInfo: voted,
        ).toJson(),
      );
      expect(votedCached!.voteInfo?.parted, isTrue);
      expect(votedCached.voteInfo?.options.single.selected, isTrue);
      expect(votedCached.voteInfo?.options.single.partRatio, closeTo(66.7, 0.01));
    });

    test('投票剩余时间文案按截止时间计算', () {
      final vote = VoteInfo(
        id: 'v1',
        title: '投票',
        expireAt: DateTime(2026, 12, 24, 18, 25, 47),
      );
      final before = DateTime(2026, 12, 17, 19, 19);
      expect(vote.isExpiredAt(before), isFalse);
      expect(vote.remainingLabelAt(before), '还有 6 天结束');
      expect(
        vote.remainingLabelAt(DateTime(2026, 12, 24, 10)),
        '还有 8 小时结束',
      );
      expect(vote.remainingLabelAt(DateTime(2026, 12, 24, 19)), '投票已结束');
    });

    test('移动端只有 is_vote 与 t.cn 链接时 voteId/voteInfo 为空', () {
      final status = Status.from(
        json('''
      {
        "id": "5377180291041759",
        "text": "投票 <a href='http://t.cn/AXQxNqnS'>网页链接</a>",
        "is_vote": 1
      }
      '''),
      );
      expect(status, isNotNull);
      expect(status!.isVote, isTrue);
      expect(status.voteId, isNull);
      expect(status.voteInfo, isNull);
    });

    test('投票卡片展示层只过滤顶层最后一条投票短链，保留普通链接与引用链', () {
      const multi =
          "投票 <a href='http://t.cn/OTHER'>网页链接</a> "
          "<a href='http://t.cn/AXQxNqnS'>网页链接</a>";
      final cleanedMulti = stripVoteDisplayLinkHtml(multi);
      expect(cleanedMulti, contains('OTHER'));
      expect(cleanedMulti, isNot(contains('AXQxNqnS')));

      const quoted =
          "投票 <a href='http://t.cn/AXQxNqnS'>网页链接</a> "
          "//@A:引用 <a href='http://t.cn/OTHER'>网页链接</a>";
      final cleanedQuoted = stripVoteDisplayLinkHtml(quoted);
      expect(cleanedQuoted, isNot(contains('AXQxNqnS')));
      expect(cleanedQuoted, contains('OTHER'));

      const direct =
          "投票 <a href='https://vote.weibo.com/h5/index/index?vote_id=v1'>"
          '网页链接</a>';
      expect(stripVoteDisplayLinkHtml(direct), isNot(contains('网页链接')));

      const upper = "投票 <A href='http://t.cn/AXQxNqnS'>网页链接</A>";
      expect(stripVoteDisplayLinkHtml(upper), isNot(contains('网页链接')));

      expect(
        isVoteDisplayLink('详情', 'https://example.com/post?vote_id=1'),
        isFalse,
      );
      expect(
        stripVoteDisplayLinkHtml(
          "看 <a href='https://example.com/post?vote_id=1'>详情</a>",
        ),
        contains('详情'),
      );
    });

    test('多选 maximum 显式上限与缺省兜底', () {
      VoteInfo? parse(Map<String, dynamic> extra) => parseVoteObjectJson({
        'id': 'v-max',
        'vote_list': [
          {'id': '1', 'content': 'A'},
        ],
        ...extra,
      });
      final explicit = parse({'is_multi_select': 1, 'maximum': 1});
      expect(explicit, isNotNull);
      expect(explicit!.maxSelect, 1);
      expect(explicit.isMultiSelect, isFalse);
      final missing = parse({'is_multi_select': 1});
      expect(missing!.maxSelect, 2);
      expect(missing.isMultiSelect, isTrue);
      final single = parse({'is_multi_select': 0});
      expect(single!.maxSelect, 1);
      expect(single.isMultiSelect, isFalse);
      final fallbackLimited = parse({
        'is_multi_select': 1,
        'maximum': 0,
        'limited': 3,
      });
      expect(fallbackLimited!.maxSelect, 3);
      expect(fallbackLimited.isMultiSelect, isTrue);
    });

    test('异常 expire_date 与 part_ratio 不致抛错', () {
      final vote = parseVoteObjectJson({
        'id': 'v-bad',
        'expire_date': 999999999999999,
        'vote_list': [
          {'id': '1', 'content': 'A', 'part_ratio': 'NaN'},
          {'id': '2', 'content': 'B', 'part_ratio': 'Infinity'},
        ],
      });
      expect(vote, isNotNull);
      expect(vote!.expireAt, isNull);
      expect(vote.options.every((o) => o.partRatio == 0), isTrue);
      expect(vote.options.map((o) => o.ratioLabel).toList(), ['0%', '0%']);

      final millis = parseVoteObjectJson({
        'id': 'v-ms',
        'expire_date': 1798107947000,
        'vote_list': [
          {'id': '1', 'content': 'A'},
        ],
      });
      expect(millis!.expireAt?.millisecondsSinceEpoch, 1798107947000);
    });

    test('仅 voteId 无 voteInfo 的缓存回读保留 voteId', () {
      const original = Status(
        id: 'v-cache',
        mid: 'v-cache',
        textHtml: '投票',
        createdAt: '',
        source: '',
        isVote: true,
        voteId: 'v123',
      );
      final cached = Status.from(original.toJson());
      expect(cached, isNotNull);
      expect(cached!.isVote, isTrue);
      expect(cached.voteId, 'v123');
      expect(cached.voteInfo, isNull);

      final zero = Status.from(
        json('{"id":"z","text":"投票","is_vote":1,"vote_id":"0"}'),
      );
      expect(zero!.isVote, isTrue);
      expect(zero.voteId, isNull);
      final nullText = Status.from(
        json('{"id":"n","text":"投票","is_vote":1,"vote_id":"null"}'),
      );
      expect(nullText!.voteId, isNull);
    });
  });

  group('富文本', () {
    test('链接、表情与实体都还原', () {
      final segments = parseWeiboHtml(
        '<a href="https://m.weibo.cn/u/1">@小明</a> 你好&amp;#10;'
        '<img alt="[可爱]" src="https://img.example/e.png">',
      );
      expect(segments.first, isA<WeiboLinkSegment>());
      expect((segments.first as WeiboLinkSegment).text, '@小明');
      final emoji = segments.whereType<WeiboEmojiSegment>().single;
      expect(emoji.alt, '[可爱]');
      expect(emoji.url, 'https://img.example/e.png');
      expect(
        stripHtml('<p>a</p><p>b<br>c</p>'),
        'a\nb\nc',
      );
    });

    test('链接归一化与超话身份', () {
      expect(resolveWeiboLink('/status/123'), 'https://m.weibo.cn/status/123');
      expect(
        resolveWeiboLink('sinaweibo://detail?mblogid=456'),
        'https://m.weibo.cn/detail/456',
      );
      expect(weiboStatusId('https://m.weibo.cn/detail/789'), '789');
      expect(weiboUserId('https://m.weibo.cn/u/42'), '42');
      expect(weiboMentionName('https://m.weibo.cn/n/%E5%B0%8F%E6%98%8E'), '小明');
      expect(
        superTopicId(
          'https://m.weibo.cn/p/index?containerid=1008080123456789abcdef0123456789abcdef',
        ),
        '1008080123456789abcdef0123456789abcdef',
      );
      expect(superTopicId('https://m.weibo.cn/search?containerid=100103type%3D1'), isNull);
      expect(
        normalizedSuperTopicId('1008080123456789abcdef0123456789abcdef_-_feed'),
        '1008080123456789abcdef0123456789abcdef',
      );
    });

    test('「查看图片」链接解出图片直链', () {
      // 真实数据：正文里的「查看图片」是 sinaurl 包着的 sinaimg 直链，
      // 这条微博自己的 pic_ids 是空的，所以必须用链接指向的那张图。
      const href =
          'https://weibo.cn/sinaurl?u=https%3A%2F%2Fwx3.sinaimg.cn%2Flarge%2F'
          '005F1trVly1ij8dip16lcj30u618pkdz.jpg';
      final resolved = unwrapSinaUrl(href);
      expect(
        resolved,
        'https://wx3.sinaimg.cn/large/005F1trVly1ij8dip16lcj30u618pkdz.jpg',
      );
      expect(isImageLink(resolved!), true);
      expect(isImageLink(href), false);
    });

    test('评论配图走 pic_ids + pic_infos', () {
      final comment = Comment.from(
        json('''
      {
        "id": "c1",
        "text": "看图",
        "user": {"id": "9", "screen_name": "评论者"},
        "pic_ids": ["pid9"],
        "pic_infos": {
          "pid9": {
            "thumbnail": {"url": "https://wx1.sinaimg.cn/thumbnail/pid9.jpg"},
            "large": {"url": "https://wx1.sinaimg.cn/large/pid9.jpg",
                      "geo": {"width": 1200, "height": 900}}
          }
        }
      }
      '''),
      );
      expect(comment, isNotNull);
      expect(comment!.pics.length, 1);
      expect(comment.pics.first.large, 'https://wx1.sinaimg.cn/large/pid9.jpg');
      expect(comment.pics.first.width, 1200);
      expect(comment.pics.first.height, 900);
      // 没有图的评论不能凭空多出东西。
      final plain = Comment.from(json('{"id": "c2", "text": "只有字"}'));
      expect(plain!.pics, isEmpty);
    });

    test('时间格式化', () {
      final now = DateTime.now();
      final recent = DateTime.utc(
        now.year,
        now.month,
        now.day,
        now.hour,
        now.minute,
      ).subtract(const Duration(minutes: 5));
      final raw =
          '${_weekday(recent)} ${_month(recent)} ${recent.day.toString().padLeft(2, '0')} '
          '${recent.hour.toString().padLeft(2, '0')}:${recent.minute.toString().padLeft(2, '0')}:00 '
          '+0800 ${recent.year}';
      expect(formatWeiboTime(raw), contains('分钟前'));
      expect(formatWeiboTime(''), '');
      expect(formatWeiboTime('随便什么'), '随便什么');
    });
  });

  group('时间与视频', () {
    test('相对时间换算成绝对时间戳', () {
      final millis = weiboTimeMillis('1小时前');
      expect(millis, isNotNull);
      final diff = DateTime.now().millisecondsSinceEpoch - millis!;
      expect(diff, inInclusiveRange(3590000, 3610000));
      expect(weiboTimeMillis('刚刚'), isNotNull);
      expect(weiboTimeMillis('今天 10:23'), isNotNull);
      expect(weiboTimeMillis('11-19 10:23'), isNotNull);
      expect(weiboTimeMillis('2025-11-19 10:23'), isNotNull);
      // 超话视频卡片把时长放在 created_at 里，不能被当成时间。
      expect(weiboTimeMillis('01:23'), isNull);
      expect(weiboTimeMillis('随便什么'), isNull);
    });

    test('相对时间串解析后不再原样显示', () {
      final normalized = normalizeWeiboTime('1小时前');
      expect(int.tryParse(normalized), isNotNull);
      expect(formatWeiboTime(normalized), contains('小时前'));
      // 凌晨跑时「1小时前」会落到昨天，这时带日期也是对的。
      expect(
        formatWeiboTimeExact(normalized),
        matches(RegExp(r'^(\d{2}:\d{2}|\d{2}-\d{2} \d{2}:\d{2})$')),
      );
      expect(
        formatWeiboTimeExact(normalized, alwaysShowDate: true),
        matches(RegExp(r'^(\d{4}-)?\d{2}-\d{2} \d{2}:\d{2}$')),
      );
      expect(isRelativeWeiboTime(normalized), true);
      expect(formatWeiboTime('01:23'), '01:23');
    });

    test('视频多清晰度按分辨率从高到低', () {
      final status = Status.from(
        json('''
      {
        "id": "7001",
        "text": "视频",
        "page_info": {
          "type": "video",
          "page_title": "v",
          "media_info": {
            "stream_url_hd": "https://video.example/hd.mp4",
            "stream_url": "https://video.example/sd.mp4",
            "playback_list": [
              {"play_info": {"url": "https://video.example/1080.mp4", "label": "超清 1080P",
                             "width": 1920, "height": 1080, "size": 10485760}},
              {"play_info": {"url": "https://video.example/720.mp4", "label": "高清 720P",
                             "width": 1280, "height": 720}}
            ]
          }
        }
      }
      '''),
      );
      expect(status, isNotNull);
      final video = status!.video!;
      expect(video.qualities.first.label, '超清 1080P');
      expect(video.qualities.first.height, 1080);
      expect(
        video.qualities.map((quality) => quality.url),
        contains('https://video.example/sd.mp4'),
      );
      expect(video.current?.url, 'https://video.example/hd.mp4');
    });
  });

  group('Cookie 表', () {
    test('Set-Cookie 按域名合并，同名覆盖，空值删除', () {
      var table = CookieVault.seed('SUB=abc; SUBP=def');
      expect(CookieVault.header(table, 'm.weibo.cn'), 'SUB=abc; SUBP=def');
      table = CookieVault.absorb(
        table,
        Uri.parse('https://m.weibo.cn/api/config'),
        ['SUB=new; Domain=.weibo.cn; Path=/', '_T_WM=t1'],
      );
      expect(CookieVault.header(table, 'm.weibo.cn'), contains('_T_WM=t1'));
      expect(table['.weibo.cn'], contains('SUB=new'));
      expect(table['.m.weibo.cn'], contains('_T_WM=t1'));
      table = CookieVault.absorb(
        table,
        Uri.parse('https://weibo.com/'),
        ['XSRF-TOKEN=x; Domain=.weibo.com; Path=/'],
      );
      expect(CookieVault.desktopAuthHeader(table, 'weibo.com'), contains('XSRF-TOKEN=x'));
      expect(CookieVault.authHeader(table, 'm.weibo.cn'), contains('SUB=new'));
      table = CookieVault.absorb(
        table,
        Uri.parse('https://m.weibo.cn/api/config'),
        ['SUB=; Domain=.weibo.cn; Max-Age=0'],
      );
      expect(CookieVault.header(table, 'm.weibo.cn'), isNot(contains('SUB=')));
    });
  });

  group('评论配图', () {
    // 真实样本：m.weibo.cn/comments/hotflow 的图片评论。
    // 关键点是 `pics` 里只有一条视频占位（url 是 `&690`，请求 404），
    // 真正的图在 `pic` 里。以前优先读 `pics` 就永远拿到那个 404 地址。
    const imageComment = '''
    {
      "id": "5367005964402716",
      "text": "原曲原唱还蛮好听的",
      "pic": {
        "pid": "0092j2IYgy1ij7ljfblb3j30j60tr7e4",
        "url": "https://wx1.sinaimg.cn/orj360/0092j2IYgy1ij7ljfblb3j30j60tr7e4.jpg",
        "size": "orj360",
        "geo": {"width": 360, "height": 558, "croped": false},
        "large": {
          "size": "large",
          "url": "https://wx1.sinaimg.cn/large/0092j2IYgy1ij7ljfblb3j30j60tr7e4.jpg",
          "geo": {"width": "690", "height": "1071", "croped": false}
        }
      },
      "pics": [{
        "pid": null,
        "url": "https://ss1.sinaimg.cn/orj360/&690",
        "size": "orj360",
        "geo": false,
        "large": {"size": "large", "url": "https://ss1.sinaimg.cn/large/&690", "geo": false},
        "duration": 0,
        "type": "video"
      }]
    }
    ''';

    test('图片评论走 pic 字段，跳过 pics 里的视频占位', () {
      final comment = Comment.from(json(imageComment));
      expect(comment, isNotNull);
      expect(comment!.pics.length, 1);
      final pic = comment.pics.first;
      expect(pic.thumb, contains('0092j2IYgy1ij7ljfblb3j30j60tr7e4'));
      expect(pic.large, contains('/large/'));
      expect(pic.thumb, isNot(contains('&690')));
      expect(pic.large, isNot(contains('&690')));
      // 尺寸取 large.geo（字符串数字也要能读）。
      expect(pic.width, 690);
      expect(pic.height, 1071);
    });

    test('只有视频占位时不产出图片', () {
      final comment = Comment.from(json('''
      {
        "id": "1",
        "text": "纯视频评论",
        "pics": [{
          "pid": null,
          "url": "https://ss1.sinaimg.cn/orj360/&690",
          "large": {"url": "https://ss1.sinaimg.cn/large/&690"},
          "type": "video"
        }]
      }
      '''));
      expect(comment!.pics, isEmpty);
    });

    test('pic 与 pics 指向同一张图时只留一张', () {
      final comment = Comment.from(json('''
      {
        "id": "2",
        "text": "重复",
        "pic": {
          "url": "https://wx1.sinaimg.cn/orj360/abc.jpg",
          "large": {"url": "https://wx1.sinaimg.cn/large/abc.jpg"}
        },
        "pics": [{
          "url": "https://wx1.sinaimg.cn/orj360/abc.jpg",
          "large": {"url": "https://wx1.sinaimg.cn/large/abc.jpg"}
        }]
      }
      '''));
      expect(comment!.pics.length, 1);
    });

    test('正文的 pics 数组照常解析', () {
      final pics = picsOf(json('''
      {
        "pics": [
          {"url": "https://wx1.sinaimg.cn/orj360/a.jpg", "large": {"url": "https://wx1.sinaimg.cn/large/a.jpg"}},
          {"url": "https://wx1.sinaimg.cn/orj360/b.jpg", "large": {"url": "https://wx1.sinaimg.cn/large/b.jpg"}}
        ]
      }
      '''));
      expect(pics.length, 2);
      expect(pics[0].large, contains('/large/a.jpg'));
      expect(pics[1].large, contains('/large/b.jpg'));
    });

    test('pic_ids + pic_infos 缺项时按 id 拼地址', () {
      final pics = picsOf(json('''
      {
        "pic_ids": ["abc", "def"],
        "pic_infos": {
          "abc": {"url": "https://wx1.sinaimg.cn/orj360/abc.jpg", "large": {"url": "https://wx1.sinaimg.cn/large/abc.jpg"}}
        }
      }
      '''));
      expect(pics.length, 2);
      expect(pics[0].large, contains('/large/abc.jpg'));
      expect(pics[1].large, 'https://wx1.sinaimg.cn/large/def.jpg');
    });

    // 真实样本：同一条微博的 pics 里，同一张图以 mw2000 与 large 两种尺寸、
    // 不同 CDN 域名各给一次。按完整 URL 去重会漏掉，界面上就重复成两张。
    test('同一张图的不同尺寸 / 域名只留一张', () {
      final pics = picsOf(json('''
      {
        "pics": [
          {"url": "https://wx1.sinaimg.cn/mw2000/007s4g7Vgy1i0ovqpf1t2j32yo1o01kz.jpg",
           "large": {"url": "https://wx1.sinaimg.cn/mw2000/007s4g7Vgy1i0ovqpf1t2j32yo1o01kz.jpg"}},
          {"url": "https://wx1.sinaimg.cn/mw2000/007s4g7Vgy1i0ovqpyn77j31kw0sgwit.jpg",
           "large": {"url": "https://wx1.sinaimg.cn/mw2000/007s4g7Vgy1i0ovqpyn77j31kw0sgwit.jpg"}},
          {"url": "https://wx1.sinaimg.cn/large/007s4g7Vgy1i0ovqpf1t2j32yo1o01kz.jpg",
           "large": {"url": "https://wx1.sinaimg.cn/large/007s4g7Vgy1i0ovqpf1t2j32yo1o01kz.jpg"}},
          {"url": "https://wx1.sinaimg.cn/large/007s4g7Vgy1i0ovqpyn77j31kw0sgwit.jpg",
           "large": {"url": "https://wx1.sinaimg.cn/large/007s4g7Vgy1i0ovqpyn77j31kw0sgwit.jpg"}}
        ]
      }
      '''));
      expect(pics.length, 2, reason: '4 条里只有 2 张不同的图');
      expect(pics[0].large, contains('i0ovqpf1t2j'));
      expect(pics[1].large, contains('i0ovqpyn77j'));
    });

    test('不同 CDN 域名指向同一张图时只留一张', () {
      final pics = picsOf(json('''
      {
        "pics": [
          {"url": "https://wx3.sinaimg.cn/mw2000/0077i8SZly1ij8varrw42j30u0140q8v.jpg",
           "large": {"url": "https://wx3.sinaimg.cn/mw2000/0077i8SZly1ij8varrw42j30u0140q8v.jpg"}},
          {"url": "https://wx1.sinaimg.cn/large/0077i8SZly1ij8varrw42j30u0140q8v.jpg",
           "large": {"url": "https://wx1.sinaimg.cn/large/0077i8SZly1ij8varrw42j30u0140q8v.jpg"}}
        ]
      }
      '''));
      expect(pics.length, 1);
    });

    test('GIF 配图缺少 pic_infos 时不会被 pic_ids 兜底拼出的 .jpg 重复', () {
      final status = Status.from(json('''
      {
        "id": "5376737640713907",
        "text": "GIF 配图",
        "pic_ids": ["aaa", "bbb"],
        "pics": [
          {"pid": "aaa", "url": "https://wx4.sinaimg.cn/orj360/aaa.jpg",
           "large": {"url": "https://wx4.sinaimg.cn/mw2000/aaa.jpg"}},
          {"pid": "bbb", "url": "https://wx3.sinaimg.cn/orj360/bbb.gif",
           "type": "gifvideos",
           "videoSrc": "https://g.us.sinaimg.cn/o0/bbb.mp4",
           "large": {"url": "https://wx3.sinaimg.cn/mw2000/bbb.gif"}}
        ]
      }
      '''));
      expect(status, isNotNull);
      expect(
        status!.pics.length,
        2,
        reason: '同一张 GIF 只保留 .gif，不追加兜底 .jpg',
      );
      expect(status.pics[1].large, contains('/bbb.gif'));
      expect(status.pics[1].isLive, isFalse);
    });

    test('真正不同的图不会被误合并', () {
      final pics = picsOf(json('''
      {
        "pics": [
          {"url": "https://wx1.sinaimg.cn/large/aaa.jpg", "large": {"url": "https://wx1.sinaimg.cn/large/aaa.jpg"}},
          {"url": "https://wx1.sinaimg.cn/large/bbb.jpg", "large": {"url": "https://wx1.sinaimg.cn/large/bbb.jpg"}},
          {"url": "https://wx1.sinaimg.cn/large/ccc.jpg", "large": {"url": "https://wx1.sinaimg.cn/large/ccc.jpg"}}
        ]
      }
      '''));
      expect(pics.length, 3);
    });
  });
}

String _weekday(DateTime date) => const [
  'Mon',
  'Tue',
  'Wed',
  'Thu',
  'Fri',
  'Sat',
  'Sun',
][date.weekday - 1];

String _month(DateTime date) => const [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
][date.month - 1];
