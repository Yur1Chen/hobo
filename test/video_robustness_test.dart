import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/pages/video_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _json(String text) {
  final decoded = jsonDecode(text);
  return {for (final e in (decoded as Map).entries) e.key.toString(): e.value};
}

Status _statusWithVideoUrl(String url) => Status.from(
  _json('''
  {
    "id": "123",
    "text": "测试视频",
    "page_info": {
      "type": "video",
      "page_title": "视频",
      "page_pic": {"url": "https://wx1.sinaimg.cn/orj480/cover.jpg"},
      "urls": {"mp4_720p_mp4": "$url"}
    }
  }
  '''),
)!;

class _FakeRefreshRepo extends Repo {
  _FakeRefreshRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  Status? mobile;
  Status? desktop;
  final List<String> calls = [];

  @override
  Future<Status?> detail(String id, {bool force = false}) async {
    calls.add('mobile');
    return mobile;
  }

  @override
  Future<Status?> desktopDetail(String id, {bool force = false}) async {
    calls.add('desktop');
    return desktop;
  }
}

void main() {
  group('视频过期预刷新与档位保持', () {
    test('已过期快照直链触发预刷新，新鲜直链与无 statusId 不触发', () {
      final now = DateTime.fromMillisecondsSinceEpoch(1797345000 * 1000);
      const expired = 1797300000;
      const fresh = 1797350000;

      const expiredVideo = VideoInfo(
        title: '过期快照视频',
        cover: '',
        url: 'https://f.video.weibocdn.com/o0/a.mp4?Expires=$expired&ssig=old',
        statusId: '5376167297422515',
      );
      expect(
        shouldRefreshVideoBeforePlayback(expiredVideo, null, now: now),
        isTrue,
      );

      const freshVideo = VideoInfo(
        title: '新鲜视频',
        cover: '',
        url: 'https://f.video.weibocdn.com/o0/a.mp4?Expires=$fresh&ssig=new',
        statusId: '5376167297422515',
      );
      expect(
        shouldRefreshVideoBeforePlayback(freshVideo, null, now: now),
        isFalse,
      );

      const noIdVideo = VideoInfo(
        title: '无微博id',
        cover: '',
        url: 'https://f.video.weibocdn.com/o0/a.mp4?Expires=$expired&ssig=old',
      );
      expect(
        shouldRefreshVideoBeforePlayback(noIdVideo, null, now: now),
        isFalse,
      );
    });

    test('matchQualityAfterRefresh 刷新后按标签/高度保持原清晰度档位', () {
      const fresh = VideoInfo(
        title: 't',
        cover: '',
        url: 'https://f.video.weibocdn.com/o0/720.mp4',
        qualities: [
          VideoQuality(label: '高清 1080p', url: 'https://f.video.weibocdn.com/o0/1080.mp4', height: 1080),
          VideoQuality(label: '高清 720p', url: 'https://f.video.weibocdn.com/o0/720.mp4', height: 720),
          VideoQuality(label: '标清 480p', url: 'https://f.video.weibocdn.com/o0/480.mp4', height: 480),
        ],
      );
      const preferred = VideoQuality(
        label: '标清 480p',
        url: 'https://f.video.weibocdn.com/o0/old_480.mp4',
        height: 480,
      );
      expect(
        matchQualityAfterRefresh(fresh, preferred)?.url,
        'https://f.video.weibocdn.com/o0/480.mp4',
      );
      expect(
        matchQualityAfterRefresh(fresh, null)?.url,
        'https://f.video.weibocdn.com/o0/720.mp4',
      );
    });

    test('isDirectVideoMediaUrl 支持 hevc_/flv_ 流并拒绝图片/字幕后缀', () {
      expect(
        isDirectVideoMediaUrl(
          'https://f.video.weibocdn.com/o0/abc?label=hevc_mp4_hd&ssig=x',
        ),
        isTrue,
      );
      expect(
        isDirectVideoMediaUrl(
          'https://f.video.weibocdn.com/o0/abc?label=flv_mp4_sd&ssig=x',
        ),
        isTrue,
      );
      expect(
        isDirectVideoMediaUrl('https://wx1.sinaimg.cn/large/a.jpg'),
        isFalse,
      );
      expect(
        isDirectVideoMediaUrl('https://f.video.weibocdn.com/o0/a.srt?Expires=1'),
        isFalse,
      );
    });

    test('playback_list 低于 720p 时仍优先 H.264，不默认选 HEVC', () {
      final fresh = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
      final status = Status.from(
        _json('''
        {
          "id": "9100",
          "text": "低清 HEVC/H264 混排",
          "page_info": {
            "type": "11",
            "object_type": "video",
            "page_pic": "https://wx1.sinaimg.cn/orj480/cover.jpg",
            "media_info": {
              "playback_list": [
                {
                  "meta": {"type": 1, "quality_desc": "标清", "quality_label": "540p"},
                  "play_info": {
                    "mime": "video/mp4",
                    "label": "mp4_540_hevc",
                    "video_codecs": "hvc1.1.6.L120.90",
                    "width": 600,
                    "height": 900,
                    "url": "https://f.video.weibocdn.com/o0/hevc.mp4?Expires=$fresh&ssig=a&KID=unistore,video"
                  }
                },
                {
                  "meta": {"type": 1, "quality_desc": "标清", "quality_label": "540p"},
                  "play_info": {
                    "mime": "video/mp4",
                    "label": "mp4_540_avc",
                    "video_codecs": "avc1.64001f",
                    "width": 540,
                    "height": 960,
                    "url": "https://f.video.weibocdn.com/o0/avc.mp4?Expires=$fresh&ssig=b&KID=unistore,video"
                  }
                }
              ]
            }
          }
        }
        '''),
      );
      final video = status!.video!;
      expect(video.current?.url, contains('avc.mp4'));
    });

    testWidgets('refreshStatusForVideo 校验新鲜度并在过期时回退另一源', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final setup = await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('hobo_video_refresh_');
        final store = await Store.open(dir);
        final prefs = await SharedPreferences.getInstance();
        return (dir: dir, store: store, prefs: prefs);
      });
      final dir = setup!.dir;
      final store = setup.store;
      final settings = Settings(setup.prefs);
      final tags = FollowTags(store);
      final repo = _FakeRefreshRepo(
        store: store,
        settings: settings,
        followTags: tags,
      );
      addTearDown(() {
        repo.dispose();
        if (dir.existsSync()) {
          try {
            dir.deleteSync(recursive: true);
          } on Object {
            // 忽略 Windows 文件句柄延迟释放。
          }
        }
      });

      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      repo.mobile = _statusWithVideoUrl(
        'https://f.video.weibocdn.com/o0/m.mp4?Expires=${nowSec - 120}&ssig=old',
      );
      repo.desktop = _statusWithVideoUrl(
        'https://f.video.weibocdn.com/o0/d.mp4?Expires=${nowSec + 3600}&ssig=new',
      );
      final refreshed = await repo.refreshStatusForVideo('123');
      expect(refreshed, same(repo.desktop));
      expect(repo.calls, ['mobile', 'desktop']);
    });
  });
}
