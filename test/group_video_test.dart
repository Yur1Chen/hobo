import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/ui/pages/video_page.dart';

Map<String, dynamic> _json(String text) {
  final decoded = jsonDecode(text);
  return {for (final e in (decoded as Map).entries) e.key.toString(): e.value};
}

void main() {
  group('分组页桌面端视频解析', () {
    test('优先选用 playback_list 实时重签的 https 视频流，过滤雪碧图与字幕，并读取字符串 page_pic', () {
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final expiredSec = nowSec - 7200;
      final freshSec = nowSec + 3600;

      // 真实 weibo.com/ajax/feed/groupstimeline 形态：
      // - type="11", object_type="video"
      // - page_pic 是字符串（且可能是 http://）
      // - stream_url_hd / mp4_* 全是 http:// 且带已过期 Expires
      // - playback_list 里含 https 实时签名多清晰度流 + scrubber_hd + zh_media_subtitle
      final status = Status.from(
        _json('''
      {
        "id": "5370922657909814",
        "text": "分组里的微博视频",
        "page_info": {
          "type": "11",
          "object_type": "video",
          "page_title": "分组视频标题",
          "page_pic": "http://wx1.sinaimg.cn/orj480/cover_demo.jpg",
          "media_info": {
            "stream_url": "http://f.video.weibocdn.com/o0/v720.mp4?label=mp4_720p&Expires=$expiredSec&ssig=stale1&KID=unistore,video",
            "stream_url_hd": "http://f.video.weibocdn.com/o0/v720.mp4?label=mp4_720p&Expires=$expiredSec&ssig=stale1&KID=unistore,video",
            "mp4_720p_mp4": "http://f.video.weibocdn.com/o0/v720.mp4?label=mp4_720p&Expires=$expiredSec&ssig=stale1&KID=unistore,video",
            "mp4_hd_url": "http://f.video.weibocdn.com/o0/v480.mp4?label=mp4_hd&Expires=$expiredSec&ssig=stale2&KID=unistore,video",
            "mp4_sd_url": "http://f.video.weibocdn.com/o0/v480.mp4?label=mp4_hd&Expires=$expiredSec&ssig=stale2&KID=unistore,video",
            "playback_list": [
              {
                "meta": {"type": 1, "is_hidden": false, "quality_desc": "超清", "quality_label": "2K"},
                "play_info": {
                  "mime": "video/mp4",
                  "label": "mp4_1440p",
                  "quality_desc": "超清",
                  "quality_label": "2K",
                  "video_codecs": "avc1.640032",
                  "width": 1440,
                  "height": 2012,
                  "size": 15728640,
                  "url": "https://f.video.weibocdn.com/o0/v1440.mp4?label=mp4_1440p&Expires=$freshSec&ssig=fresh1440&KID=unistore,video"
                }
              },
              {
                "meta": {"type": 1, "is_hidden": false, "quality_desc": "高清", "quality_label": "1080p"},
                "play_info": {
                  "mime": "video/mp4",
                  "label": "mp4_1080p",
                  "quality_desc": "高清",
                  "quality_label": "1080p",
                  "video_codecs": "avc1.640028",
                  "width": 1080,
                  "height": 1508,
                  "size": 9437184,
                  "url": "https://f.video.weibocdn.com/o0/v1080.mp4?label=mp4_1080p&Expires=$freshSec&ssig=fresh1080&KID=unistore,video"
                }
              },
              {
                "meta": {"type": 1, "is_hidden": false, "quality_desc": "高清", "quality_label": "720p"},
                "play_info": {
                  "mime": "video/mp4",
                  "label": "mp4_720p",
                  "quality_desc": "高清",
                  "quality_label": "720p",
                  "video_codecs": "avc1.64001f",
                  "width": 720,
                  "height": 1004,
                  "size": 5242880,
                  "url": "https://f.video.weibocdn.com/o0/v720.mp4?label=mp4_720p&Expires=$freshSec&ssig=fresh720&KID=unistore,video"
                }
              },
              {
                "meta": {"type": 1, "is_hidden": false, "quality_desc": "标清", "quality_label": "480p"},
                "play_info": {
                  "mime": "video/mp4",
                  "label": "mp4_hd",
                  "quality_desc": "标清",
                  "quality_label": "480p",
                  "video_codecs": "avc1.64001e",
                  "width": 540,
                  "height": 752,
                  "size": 2621440,
                  "url": "https://f.video.weibocdn.com/o0/v480.mp4?label=mp4_hd&Expires=$freshSec&ssig=fresh480&KID=unistore,video"
                }
              },
              {
                "meta": {"type": 3, "label": "scrubber_hd"},
                "play_info": {
                  "mime": "image/jpeg",
                  "label": "scrubber_hd",
                  "width": 180,
                  "height": 320,
                  "url": "https://wx4.sinaimg.cn/large/scrubber.jpg"
                }
              },
              {
                "meta": {"type": 4, "label": "zh_media_subtitle"},
                "play_info": {
                  "mime": "application/x-subrip",
                  "label": "zh_media_subtitle",
                  "url": "https://podcast.video.weibocdn.com/ol/sub123"
                }
              }
            ]
          }
        }
      }
      '''),
      );

      expect(status, isNotNull);
      final video = status!.video;
      expect(video, isNotNull);
      expect(video!.statusId, '5370922657909814');
      // 封面图从字符串 page_pic 正确读取并升级为 HTTPS。
      expect(video.cover, 'https://wx1.sinaimg.cn/orj480/cover_demo.jpg');
      // 默认选中 <=1080p 最高 H.264 实时签名 HTTPS 流，而不是过期的 http stream_url_hd。
      expect(video.url, startsWith('https://f.video.weibocdn.com/o0/v1080.mp4'));
      expect(video.url, contains('ssig=fresh1080'));
      expect(video.current?.url, video.url);
      // 清晰度列表只保留 4 档视频流，过滤掉了雪碧图、字幕和重复/过期的旧字段。
      expect(video.qualities.length, 4);
      expect(
        video.qualities.map((q) => q.label).toList(),
        ['超清 2K', '高清 1080p', '高清 720p', '标清 480p'],
      );
      expect(
        video.qualities.every((q) => q.url.startsWith('https://')),
        isTrue,
      );
      expect(
        video.qualities.any((q) => q.url.contains('scrubber') || q.url.contains('sub123')),
        isFalse,
      );
    });

    test('没有 playback_list 时，微博 CDN 的 http:// 直链与 // 协议相对地址也自动升级为 https://', () {
      final status = Status.from(
        _json('''
      {
        "id": "8001",
        "text": "旧视频",
        "page_info": {
          "type": "11",
          "object_type": "video",
          "page_pic": "//wx2.sinaimg.cn/orj480/p.jpg",
          "media_info": {
            "stream_url_hd": "http://f.video.weibocdn.com/o0/old_hd.mp4?label=mp4_720p",
            "stream_url": "http://f.video.weibocdn.com/o0/old_sd.mp4?label=mp4_hd"
          }
        }
      }
      '''),
      );

      final video = status!.video!;
      expect(video.cover, 'https://wx2.sinaimg.cn/orj480/p.jpg');
      expect(video.url, 'https://f.video.weibocdn.com/o0/old_hd.mp4?label=mp4_720p');
      expect(
        video.qualities.map((q) => q.url).toList(),
        [
          'https://f.video.weibocdn.com/o0/old_hd.mp4?label=mp4_720p',
          'https://f.video.weibocdn.com/o0/old_sd.mp4?label=mp4_hd',
        ],
      );
    });

    test('移动端 m.weibo.cn 视频解析优先选 urls 里的高清档，不把 stream_url_hd 当高清', () {
      final status = Status.from(
        _json('''
      {
        "id": "8002",
        "text": "移动端视频",
        "page_info": {
          "type": "video",
          "page_title": "移动端标题",
          "page_pic": {"url": "https://wx1.sinaimg.cn/orj480/m.jpg"},
          "urls": {
            "mp4_720p_mp4": "https://f.video.weibocdn.com/u0/m720.mp4?label=mp4_720p",
            "mp4_hd_mp4": "https://f.video.weibocdn.com/u0/m480.mp4?label=mp4_hd"
          },
          "media_info": {
            "stream_url_hd": "https://f.video.weibocdn.com/u0/m480.mp4?label=mp4_hd",
            "stream_url": "https://f.video.weibocdn.com/u0/m480.mp4?label=mp4_hd"
          }
        }
      }
      '''),
      );

      final video = status!.video!;
      expect(video.cover, 'https://wx1.sinaimg.cn/orj480/m.jpg');
      expect(video.url, 'https://f.video.weibocdn.com/u0/m720.mp4?label=mp4_720p');
      expect(video.current?.label, '高清');
      expect(video.qualities.length, 2);
    });
  });

  group('播放器尝试策略与直链判定', () {
    test('buildVideoPlaybackAttempts 自动升级旧收藏中的 http 链接并按未过期档位排布回退', () {
      final now = DateTime.fromMillisecondsSinceEpoch(1796043000 * 1000);
      const expired = 1796030000;
      const fresh = 1796047000;
      const video = VideoInfo(
        title: 't',
        cover: '',
        url: 'http://f.video.weibocdn.com/o0/hd.mp4?Expires=$fresh',
        statusId: '9001',
        qualities: [
          VideoQuality(
            label: '超清',
            url: 'https://f.video.weibocdn.com/o0/expired.mp4?Expires=$expired',
          ),
          VideoQuality(
            label: '高清',
            url: 'http://f.video.weibocdn.com/o0/hd.mp4?Expires=$fresh',
          ),
          VideoQuality(
            label: '标清',
            url: 'https://f.video.weibocdn.com/o0/sd.mp4?Expires=$fresh',
          ),
        ],
      );

      final initAttempts = buildVideoPlaybackAttempts(
        video,
        video.qualities[1],
        allowFallback: true,
        now: now,
      );
      // 首选被升级为 https，依次试 m.weibo.cn 与 weibo.com Referer。
      expect(
        initAttempts[0].url,
        'https://f.video.weibocdn.com/o0/hd.mp4?Expires=$fresh',
      );
      expect(initAttempts[0].referer, 'https://m.weibo.cn/');
      expect(initAttempts[1].url, initAttempts[0].url);
      expect(initAttempts[1].referer, 'https://weibo.com/');
      // 其余候选：未过期的标清排在已过期的超清前面。
      expect(
        initAttempts[2].url,
        'https://f.video.weibocdn.com/o0/sd.mp4?Expires=$fresh',
      );
      expect(
        initAttempts[3].url,
        'https://f.video.weibocdn.com/o0/expired.mp4?Expires=$expired',
      );

      // 手动切换清晰度（allowFallback: false）时不串台到别的档位。
      final switchAttempts = buildVideoPlaybackAttempts(
        video,
        video.qualities[2],
        allowFallback: false,
        now: now,
      );
      expect(switchAttempts.length, 2);
      expect(
        switchAttempts.every(
          (a) => a.url == 'https://f.video.weibocdn.com/o0/sd.mp4?Expires=$fresh',
        ),
        isTrue,
      );
    });

    test('buildVideoPlaybackAttempts 把过期的当前档位排到未过期候选之后', () {
      final now = DateTime.fromMillisecondsSinceEpoch(1796043000 * 1000);
      const expired = 1796030000;
      const fresh = 1796047000;
      const video = VideoInfo(
        title: 't',
        cover: '',
        url: 'https://f.video.weibocdn.com/o0/hd.mp4?Expires=$expired',
        statusId: '9002',
        qualities: [
          VideoQuality(
            label: '高清',
            url: 'https://f.video.weibocdn.com/o0/hd.mp4?Expires=$expired',
          ),
          VideoQuality(
            label: '标清',
            url: 'https://f.video.weibocdn.com/o0/sd.mp4?Expires=$fresh',
          ),
        ],
      );

      final attempts = buildVideoPlaybackAttempts(
        video,
        video.qualities[0],
        allowFallback: true,
        now: now,
      );
      expect(attempts.first.url, contains('sd.mp4'));
      expect(attempts.last.url, contains('hd.mp4'));
      expect(attempts.last.url, contains('Expires=$expired'));
    });

    test('直链与网页视频页正确区分', () {
      expect(
        isDirectVideoMediaUrl('https://f.video.weibocdn.com/o0/a.mp4?label=mp4_720p'),
        isTrue,
      );
      expect(
        isDirectVideoMediaUrl(
          'https://f.video.weibocdn.com/o0/noext?label=mp4_720p&KID=unistore,video',
        ),
        isTrue,
      );
      expect(
        isDirectVideoMediaUrl('https://video.weibo.com/show?fid=1034:5370922657909814'),
        isFalse,
      );
      expect(
        isDirectVideoMediaUrl('https://wx4.sinaimg.cn/large/scrubber.jpg'),
        isFalse,
      );
    });
  });

  group('网络路由默认清晰度', () {
    const video = VideoInfo(
      title: 't',
      cover: '',
      url: 'https://f.video.weibocdn.com/o0/1080.mp4',
      qualities: [
        VideoQuality(
          label: '高清 1080p',
          url: 'https://f.video.weibocdn.com/o0/1080.mp4',
          height: 1920,
        ),
        VideoQuality(
          label: '高清 720p',
          url: 'https://f.video.weibocdn.com/o0/720.mp4',
          height: 1280,
        ),
        VideoQuality(
          label: '标清 480p',
          url: 'https://f.video.weibocdn.com/o0/480.mp4',
          height: 960,
        ),
      ],
    );

    test('WiFi 沿用解析默认档，移动网络取最低档', () {
      expect(
        defaultVideoQuality(video, preferLowest: false)?.label,
        '高清 1080p',
      );
      expect(
        defaultVideoQuality(video, preferLowest: true)?.label,
        '标清 480p',
      );
    });

    test('单档/无档位时安全回退', () {
      const single = VideoInfo(
        title: 't',
        cover: '',
        url: 'https://f.video.weibocdn.com/o0/a.mp4',
        qualities: [
          VideoQuality(label: '高清', url: 'https://f.video.weibocdn.com/o0/a.mp4'),
        ],
      );
      expect(defaultVideoQuality(single, preferLowest: true)?.url, single.url);
      const empty = VideoInfo(
        title: 't',
        cover: '',
        url: 'https://f.video.weibocdn.com/o0/a.mp4',
      );
      expect(defaultVideoQuality(empty, preferLowest: true), isNull);
    });
  });
}
