// 多视频 / 图文混排微博的解析、缓存往返与卡片渲染。
//
// 微博有两种下发形态，两种都得认：
//   1. 登录态 / 桌面端：`mix_media_info.items[]`，视频与图片按顺序混在一个数组里；
//   2. 访客态 m.weibo.cn：把多视频摊平成 `pics[]`，每项 `type=video` + `videoSrc`，
//      另外再给一个只含第一条视频的 `page_info`。
// 老的单视频（`page_info`）/ 多图（`pics[]`）行为必须与以前完全一致。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';

Map<String, dynamic> _json(String text) {
  final decoded = jsonDecode(text);
  return {for (final e in (decoded as Map).entries) e.key.toString(): e.value};
}

void main() {
  final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final fresh = nowSec + 3600;

  group('访客态：pics[] 里的 type=video 条目', () {
    // 实盘 m.weibo.cn/statuses/show 的形态：9 个视频全在 pics[] 里，
    // 每项带封面 url/large/geo 与 videoSrc（带 Expires 签名的 mp4 直链），
    // page_info 只给了第一条（贴小君那条 5120561132606436 就是这样）。
    final status = Status.from(
      _json('''
      {
        "id": "5120561132606436",
        "text": "九段小视频",
        "pic_num": 0,
        "is_all_video": true,
        "mix_media_ids": ["http://t.cn/A6uTJMJ0", "http://t.cn/A6uTJMJT"],
        "page_info": {
          "type": "video",
          "object_type": "11",
          "page_title": "贴小君的微博视频",
          "page_pic": {"url": "https://wx1.sinaimg.cn/orj480/003eZY7tly1hxddd4wbj5j60k00p03z402.jpg"},
          "media_info": {
            "duration": 23,
            "stream_url_hd": "https://f.video.weibocdn.com/o0/first.mp4?label=mp4_720p&Expires=$fresh&KID=unistore,video"
          }
        },
        "pics": [
          {
            "pid": "003eZY7tly1hxddd4wbj5j60k00p03z402",
            "url": "https://wx1.sinaimg.cn/orj360/003eZY7tly1hxddd4wbj5j60k00p03z402.jpg",
            "large": {"url": "https://wx1.sinaimg.cn/large/003eZY7tly1hxddd4wbj5j60k00p03z402.jpg", "geo": {"width": "720", "height": "900"}},
            "geo": {"width": 360, "height": 450},
            "duration": 23,
            "type": "video",
            "videoSrc": "https://f.video.weibocdn.com/o0/first.mp4?label=mp4_720p&Expires=$fresh&KID=unistore,video"
          },
          {
            "pid": "003eZY7tly1hxddd7h7lpj60dc0leaab02",
            "url": "https://wx2.sinaimg.cn/orj360/003eZY7tly1hxddd7h7lpj60dc0leaab02.jpg",
            "large": {"url": "https://wx2.sinaimg.cn/large/003eZY7tly1hxddd7h7lpj60dc0leaab02.jpg", "geo": {"width": "480", "height": "770"}},
            "duration": 26,
            "type": "video",
            "videoSrc": "https://f.video.weibocdn.com/o0/second.mp4?label=mp4_hd&Expires=$fresh&KID=unistore,video"
          },
          {
            "pid": "003eZY7tgy1hxdddlp8q0j60k00zcgmw02",
            "url": "https://wx1.sinaimg.cn/orj360/003eZY7tgy1hxdddlp8q0j60k00zcgmw02.jpg",
            "large": {"url": "https://wx1.sinaimg.cn/large/003eZY7tgy1hxdddlp8q0j60k00zcgmw02.jpg", "geo": {"width": "720", "height": "1272"}},
            "duration": 9,
            "type": "video",
            "videoSrc": "https://f.video.weibocdn.com/u0/third.mp4?label=mp4_720p&Expires=$fresh&KID=unistore,video"
          }
        ]
      }
      '''),
    );

    test('三条视频全部解析出来，顺序与接口一致，且不再混进图片网格', () {
      expect(status, isNotNull);
      final videos = status!.videos;
      expect(videos.length, 3);
      expect(
        videos.map((v) => v.url).toList(),
        [
          'https://f.video.weibocdn.com/o0/first.mp4?label=mp4_720p&Expires=$fresh&KID=unistore,video',
          'https://f.video.weibocdn.com/o0/second.mp4?label=mp4_hd&Expires=$fresh&KID=unistore,video',
          'https://f.video.weibocdn.com/u0/third.mp4?label=mp4_720p&Expires=$fresh&KID=unistore,video',
        ],
      );
      // 序号是回源重拉时对齐「第几条视频」的依据。
      expect(videos.map((v) => v.index).toList(), [0, 1, 2]);
      expect(videos.every((v) => v.statusId == '5120561132606436'), isTrue);
      // 时长来自 pics[] 的 duration。
      expect(videos.map((v) => v.duration.inSeconds).toList(), [23, 26, 9]);
      // 尺寸来自 large.geo（字符串数字也要能读）。
      expect(videos[1].qualities.single.width, 480);
      expect(videos[1].qualities.single.height, 770);
      // 视频封面绝不能重复出现在图片网格里。
      expect(status.pics, isEmpty);
      expect(status.media.length, 3);
      expect(status.media.every((m) => m.isVideo), isTrue);
    });

    test('page_info 的那一条不会和 pics[] 里的同一条重复成两个视频', () {
      final urls = status!.videos.map((v) => v.url).toList();
      expect(urls.toSet().length, urls.length);
      expect(status.videos.first.title, '贴小君的微博视频');
    });

    test('pics[] 内联视频与 page_info 封面/地址对不上时，也只合并不追加', () {
      final status = Status.from(
        _json('''
        {
          "id": "5376306067800911",
          "text": "两段视频 + 四张图",
          "pics": [
            {
              "type": "video",
              "url": "https://wx4.sinaimg.cn/orj360/inline-cover-1.jpg",
              "large": {"url": "https://wx4.sinaimg.cn/large/inline-cover-1.jpg"},
              "duration": 211,
              "videoSrc": "https://f.video.weibocdn.com/o0/inline-first.mp4?label=mp4_720p"
            },
            {
              "type": "video",
              "url": "https://wx1.sinaimg.cn/orj360/inline-cover-2.jpg",
              "large": {"url": "https://wx1.sinaimg.cn/large/inline-cover-2.jpg"},
              "duration": 81,
              "videoSrc": "https://f.video.weibocdn.com/o0/inline-second.mp4?label=mp4_720p"
            },
            {"url": "https://wx1.sinaimg.cn/orj360/p1.jpg", "large": {"url": "https://wx1.sinaimg.cn/mw2000/p1.jpg"}},
            {"url": "https://wx1.sinaimg.cn/orj360/p2.jpg", "large": {"url": "https://wx1.sinaimg.cn/mw2000/p2.jpg"}},
            {"url": "https://wx1.sinaimg.cn/orj360/p3.jpg", "large": {"url": "https://wx1.sinaimg.cn/mw2000/p3.jpg"}},
            {"url": "https://wx1.sinaimg.cn/orj360/p4.jpg", "large": {"url": "https://wx1.sinaimg.cn/mw2000/p4.jpg"}}
          ],
          "page_info": {
            "type": "video",
            "object_type": "11",
            "page_title": "今天也没早睡_jpg的微博视频",
            "page_pic": {"url": "https://wx4.sinaimg.cn/orj480/page-legacy-cover.jpg"},
            "media_info": {
              "duration": 211.812,
              "stream_url_hd": "https://f.video.weibocdn.com/o0/page-legacy.mp4?label=mp4_hd"
            }
          }
        }
        '''),
      )!;
      expect(status.media.map((m) => m.isVideo).toList(), [
        true,
        true,
        false,
        false,
        false,
        false,
      ]);
      expect(status.videos.length, 2);
      expect(status.videos.map((v) => v.index).toList(), [0, 1]);
      expect(status.videos.first.title, '今天也没早睡_jpg的微博视频');
      expect(status.videos.first.url, contains('inline-first.mp4'));
      expect(status.pics.length, 4);
    });
  });

  group('登录态：mix_media_info.items[]', () {
    final status = Status.from(
      _json('''
      {
        "id": "4900000000000001",
        "text": "视频 + 图 + 视频",
        "mix_media_info": {
          "items": [
            {
              "type": "video",
              "id": "video-1",
              "data": {
                "page_title": "第一段",
                "page_pic": {"url": "https://wx1.sinaimg.cn/orj480/mv1.jpg"},
                "object_id": "1034:4900000000000002",
                "media_info": {
                  "duration": 31,
                  "stream_url_hd": "https://f.video.weibocdn.com/o0/mv1.mp4?label=mp4_720p&Expires=$fresh&KID=unistore,video",
                  "playback_list": [
                    {
                      "meta": {"type": 1, "quality_desc": "高清", "quality_label": "720p"},
                      "play_info": {
                        "mime": "video/mp4",
                        "label": "mp4_720p",
                        "quality_desc": "高清",
                        "quality_label": "720p",
                        "width": 720,
                        "height": 1280,
                        "size": 5242880,
                        "url": "https://f.video.weibocdn.com/o0/mv1.mp4?label=mp4_720p&Expires=$fresh&KID=unistore,video"
                      }
                    }
                  ]
                }
              }
            },
            {
              "type": "pic",
              "data": {
                "pic_id": "0062CBUzly1hxk12ncvezj30yi09z0u3",
                "url": "https://wx3.sinaimg.cn/orj360/0062CBUzly1hxk12ncvezj30yi09z0u3.jpg",
                "large": {"url": "https://wx3.sinaimg.cn/large/0062CBUzly1hxk12ncvezj30yi09z0u3.jpg"},
                "width": 1200,
                "height": 675
              }
            },
            {
              "type": "video",
              "data": {
                "page_title": "第二段",
                "page_pic": {"url": "https://wx2.sinaimg.cn/orj480/mv2.jpg"},
                "media_info": {
                  "duration": 12,
                  "stream_url_hd": "https://f.video.weibocdn.com/o0/mv2.mp4?label=mp4_hd&Expires=$fresh&KID=unistore,video"
                }
              }
            }
          ]
        }
      }
      '''),
    );

    test('图片与视频按混排顺序排列，两段视频都带序号与清晰度', () {
      expect(status, isNotNull);
      final media = status!.media;
      expect(media.length, 3);
      expect(media[0].isVideo, isTrue);
      expect(media[1].isVideo, isFalse);
      expect(media[2].isVideo, isTrue);
      expect(media[1].pic!.thumb, contains('0062CBUzly1hxk12ncvezj30yi09z0u3'));

      final videos = status.videos;
      expect(videos.length, 2);
      expect(videos.map((v) => v.title).toList(), ['第一段', '第二段']);
      expect(videos.map((v) => v.index).toList(), [0, 1]);
      expect(videos.map((v) => v.duration.inSeconds).toList(), [31, 12]);
      expect(videos.first.qualities.single.label, '高清 720p');
      expect(status.pics.length, 1);
      expect(status.videoAt(1)!.title, '第二段');
      expect(status.videoAt(9)!.title, '第一段');
    });

    test('mix_media_info 已有完整顺序时，不再把 page_info 的视频追加到末尾', () {
      final status = Status.from(
        _json('''
        {
          "id": "4900000000000101",
          "text": "两段视频 + 四张图",
          "page_info": {
            "type": "video",
            "page_title": "第一段（旧卡片摘要）",
            "page_pic": {"url": "https://wx1.sinaimg.cn/orj480/legacy-cover.jpg"},
            "media_info": {
              "duration": 125,
              "h5_url": "https://video.weibo.com/show?fid=1034:legacy-first"
            }
          },
          "mix_media_info": {
            "items": [
              {"type": "video", "data": {"page_title": "第一段", "page_pic": {"url": "https://wx1.sinaimg.cn/orj480/mix-cover-1.jpg"}, "media_info": {"duration": 125, "stream_url_hd": "https://f.video.weibocdn.com/o0/first.mp4?label=mp4_720p"}}},
              {"type": "video", "data": {"page_title": "第二段", "page_pic": {"url": "https://wx2.sinaimg.cn/orj480/mix-cover-2.jpg"}, "media_info": {"duration": 81, "stream_url_hd": "https://f.video.weibocdn.com/o0/second.mp4?label=mp4_720p"}}},
              {"type": "pic", "data": {"url": "https://wx1.sinaimg.cn/orj360/p1.jpg", "large": {"url": "https://wx1.sinaimg.cn/large/p1.jpg"}}},
              {"type": "pic", "data": {"url": "https://wx1.sinaimg.cn/orj360/p2.jpg", "large": {"url": "https://wx1.sinaimg.cn/large/p2.jpg"}}},
              {"type": "pic", "data": {"url": "https://wx1.sinaimg.cn/orj360/p3.jpg", "large": {"url": "https://wx1.sinaimg.cn/large/p3.jpg"}}},
              {"type": "pic", "data": {"url": "https://wx1.sinaimg.cn/orj360/p4.jpg", "large": {"url": "https://wx1.sinaimg.cn/large/p4.jpg"}}}
            ]
          }
        }
        '''),
      )!;
      expect(status.media.map((m) => m.isVideo).toList(), [
        true,
        true,
        false,
        false,
        false,
        false,
      ]);
      final videos = status.videos;
      expect(videos.length, 2);
      expect(videos.map((v) => v.title).toList(), ['第一段', '第二段']);
      expect(videos.map((v) => v.duration.inSeconds).toList(), [125, 81]);
      expect(videos.map((v) => v.index).toList(), [0, 1]);
    });

    test('转发块里的多视频同样解析（retweeted_status 递归）', () {
      final quoted = Status.from(
        _json('''
        {
          "id": "4900000000000010",
          "text": "转发的多视频",
          "retweeted_status": {
            "id": "4900000000000001",
            "text": "视频 + 图 + 视频",
            "mix_media_info": {
              "items": [
                {"type": "video", "data": {"media_info": {"stream_url_hd": "https://f.video.weibocdn.com/o0/q1.mp4?label=mp4_720p"}}},
                {"type": "video", "data": {"media_info": {"stream_url_hd": "https://f.video.weibocdn.com/o0/q2.mp4?label=mp4_720p"}}}
              ]
            }
          }
        }
        '''),
      );
      expect(quoted!.retweeted!.videos.length, 2);
      expect(quoted.videos, isEmpty);
    });
  });

  group('缓存往返', () {
    test('多视频写进缓存再读回来，数量 / 顺序 / 清晰度 / 序号都不丢', () {
      final status = Status.from(
        _json('''
        {
          "id": "4900000000000020",
          "text": "三段视频",
          "mix_media_info": {
            "items": [
              {"type": "video", "data": {"page_title": "A", "page_pic": {"url": "https://wx1.sinaimg.cn/orj480/a.jpg"}, "media_info": {"duration": 5, "stream_url_hd": "https://f.video.weibocdn.com/o0/a.mp4?label=mp4_720p"}}},
              {"type": "video", "data": {"page_title": "B", "page_pic": {"url": "https://wx1.sinaimg.cn/orj480/b.jpg"}, "media_info": {"duration": 6, "stream_url_hd": "https://f.video.weibocdn.com/o0/b.mp4?label=mp4_720p"}}},
              {"type": "video", "data": {"page_title": "C", "page_pic": {"url": "https://wx1.sinaimg.cn/orj480/c.jpg"}, "media_info": {"duration": 7, "stream_url_hd": "https://f.video.weibocdn.com/o0/c.mp4?label=mp4_720p"}}}
            ]
          }
        }
        '''),
      )!;
      expect(status.videos.length, 3);

      final cached = Status.from(status.toJson());
      expect(cached, isNotNull);
      expect(cached!.videos.length, 3);
      expect(cached.videos.map((v) => v.title).toList(), ['A', 'B', 'C']);
      expect(cached.videos.map((v) => v.url).toList(), status.videos.map((v) => v.url).toList());
      expect(cached.videos.map((v) => v.index).toList(), [0, 1, 2]);
      expect(cached.videos.map((v) => v.duration.inSeconds).toList(), [5, 6, 7]);
      expect(cached.videos.first.cover, status.videos.first.cover);
    });

    test('图文混排缓存往返保留图片与视频的相对顺序', () {
      final status = Status.from(
        _json('''
        {
          "id": "4900000000000021",
          "text": "图 + 视频",
          "media": [],
          "pics": [
            {"url": "https://wx1.sinaimg.cn/orj360/p1.jpg", "large": {"url": "https://wx1.sinaimg.cn/large/p1.jpg"}}
          ],
          "mix_media_info": {
            "items": [
              {"type": "pic", "data": {"url": "https://wx1.sinaimg.cn/orj360/p1.jpg", "large": {"url": "https://wx1.sinaimg.cn/large/p1.jpg"}}},
              {"type": "video", "data": {"media_info": {"stream_url_hd": "https://f.video.weibocdn.com/o0/m.mp4?label=mp4_720p"}}},
              {"type": "pic", "data": {"url": "https://wx2.sinaimg.cn/orj360/p2.jpg", "large": {"url": "https://wx2.sinaimg.cn/large/p2.jpg"}}}
            ]
          }
        }
        '''),
      )!;
      expect(status.media.map((m) => m.isVideo).toList(), [false, true, false]);

      final cached = Status.from(status.toJson())!;
      expect(cached.media.map((m) => m.isVideo).toList(), [false, true, false]);
      expect(cached.pics.length, 2);
      expect(cached.videos.length, 1);
    });

    test('旧缓存里重复的视频会被去重并重新编号', () {
      final status = Status.from(
        _json('''
        {
          "id": "4900000000000102",
          "text": "旧缓存里的重复视频",
          "hobo_media": [
            {"type": "video", "title": "A", "cover": "https://wx1.sinaimg.cn/orj480/a.jpg", "url": "https://f.video.weibocdn.com/o0/a.mp4", "duration": 125, "index": 0},
            {"type": "video", "title": "B", "cover": "https://wx1.sinaimg.cn/orj480/b.jpg", "url": "https://f.video.weibocdn.com/o0/b.mp4", "duration": 81, "index": 1},
            {"type": "pic", "thumb": "https://wx1.sinaimg.cn/orj360/p1.jpg", "large": "https://wx1.sinaimg.cn/large/p1.jpg"},
            {"type": "video", "title": "A（重复）", "cover": "https://wx2.sinaimg.cn/orj480/a.jpg", "url": "https://f.video.weibocdn.com/u0/a.mp4?label=mp4_720p", "duration": 125, "index": 2}
          ]
        }
        '''),
      )!;
      expect(status.media.map((m) => m.isVideo).toList(), [true, true, false]);
      expect(status.videos.length, 2);
      expect(status.videos.map((v) => v.index).toList(), [0, 1]);
      expect(status.pics.length, 1);
    });
  });

  group('老形态不回归', () {
    test('单视频微博仍然是 1 条视频、0 张图', () {
      final status = Status.from(
        _json('''
        {
          "id": "8001",
          "text": "单视频",
          "page_info": {
            "type": "video",
            "page_title": "标题",
            "page_pic": {"url": "https://wx1.sinaimg.cn/orj480/single.jpg"},
            "media_info": {"stream_url_hd": "https://f.video.weibocdn.com/o0/single.mp4?label=mp4_720p"}
          }
        }
        '''),
      )!;
      expect(status.videos.length, 1);
      expect(status.pics, isEmpty);
      expect(status.media.single.isVideo, isTrue);
      expect(status.video!.index, 0);
    });

    test('多图微博仍然是 N 张图、0 条视频', () {
      final status = Status.from(
        _json('''
        {
          "id": "8002",
          "text": "九图",
          "pics": [
            {"url": "https://wx1.sinaimg.cn/orj360/a.jpg", "large": {"url": "https://wx1.sinaimg.cn/large/a.jpg"}},
            {"url": "https://wx2.sinaimg.cn/orj360/b.jpg", "large": {"url": "https://wx2.sinaimg.cn/large/b.jpg"}}
          ]
        }
        '''),
      )!;
      expect(status.pics.length, 2);
      expect(status.videos, isEmpty);
      expect(status.media.every((m) => !m.isVideo), isTrue);
    });

    test('桌面端 pic_ids + pic_infos 形态照旧', () {
      final status = Status.from(
        _json('''
        {
          "id": "8003",
          "text": "桌面端多图",
          "pic_ids": ["aaa", "bbb"],
          "pic_infos": {
            "aaa": {"url": "https://wx1.sinaimg.cn/orj360/aaa.jpg", "large": {"url": "https://wx1.sinaimg.cn/large/aaa.jpg"}},
            "bbb": {"url": "https://wx1.sinaimg.cn/orj360/bbb.jpg", "large": {"url": "https://wx1.sinaimg.cn/large/bbb.jpg"}}
          }
        }
        '''),
      )!;
      expect(status.pics.length, 2);
      expect(status.videos, isEmpty);
    });

    test('视频占位串 &690 不会被当成视频或图片', () {
      final status = Status.from(
        _json('''
        {
          "id": "8004",
          "text": "视频占位",
          "page_info": {
            "type": "video",
            "media_info": {"stream_url_hd": "https://f.video.weibocdn.com/o0/x.mp4?label=mp4_720p"}
          },
          "pics": [{"url": "https://ss1.sinaimg.cn/orj360/&690", "large": {"url": "https://ss1.sinaimg.cn/orj360/&690"}}]
        }
        '''),
      )!;
      expect(status.pics, isEmpty);
      expect(status.videos.length, 1);
    });
  });

  group('实盘样本（build/probe-*.json）', () {
    final dir = Directory('build');
    final probes = dir.existsSync()
        ? dir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.contains('probe-') && f.path.endsWith('.json'))
              .toList()
        : <File>[];

    test('访客态真实响应的媒体一条都不丢', () {
      if (probes.isEmpty) {
        // 样本是可选的：由 tool/probe_status.dart 抓到 build/ 下才跑。
        return;
      }
      for (final file in probes) {
        final decoded = jsonDecode(file.readAsStringSync());
        final data = (decoded as Map)['data'];
        if (data is! Map) continue;
        final status = Status.from({
          for (final e in data.entries) e.key.toString(): e.value,
        });
        if (status == null) continue;
        final mixedIds = (data['mix_media_ids'] as List?)?.length ?? 0;
        final total = status.videos.length + status.pics.length;
        expect(total, greaterThan(0), reason: '${file.path} 解析后一个媒体都没有');
        // 访客态用 mix_media_ids 给出完整顺序（视频是 t.cn 短链，图片是 pic id），
        // 解析出来的媒体数量必须和它对得上，不能只剩 page_info 那一条。
        if (mixedIds > 0) {
          expect(
            total,
            mixedIds,
            reason: '${file.path} 有 $mixedIds 个媒体，只解析出 $total 个',
          );
        }
        for (final video in status.videos) {
          expect(video.url, contains('weibocdn.com'));
          expect(video.url.startsWith('https://'), isTrue);
          expect(video.cover, isNotEmpty);
        }
        if (data['is_all_video'] == true) {
          expect(status.pics, isEmpty, reason: '${file.path} 全是视频，不该有图片');
          expect(status.videos.length, mixedIds);
        }
      }
    });
  });
}
