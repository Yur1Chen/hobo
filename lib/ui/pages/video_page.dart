import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../data/api.dart';
import '../../data/media_saver.dart';
import '../../data/models.dart';
import '../../data/network_info.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/video_seek_bar.dart';

/// 长按倍速的目标倍率：常规档按住加速到 2.0x，已设为 2.0x 时进一步加速到 3.0x。
double longPressBoostRate(VideoSpeed base) => base.rate < 2.0 ? 2.0 : 3.0;

/// 格式化播放倍速文案（例如 `2.0x`、`3.0x`）。
String formatPlaybackRate(double rate) {
  if ((rate - rate.roundToDouble()).abs() < 0.01) {
    return '${rate.toStringAsFixed(1)}x';
  }
  return '${rate}x';
}

/// 判断地址是否像是可直接交给原生播放器解码的视频流。
/// 微博视频页（`video.weibo.com/show?fid=...`）和第三方视频网页返回 false，
/// 播放页只提示无法播放，不再引导到内置网页。
bool isDirectVideoMediaUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return false;
  final lower = trimmed.toLowerCase();
  final path = lower.split('?').first.split('#').first;
  if (path.endsWith('.mp4') ||
      path.endsWith('.m4v') ||
      path.endsWith('.mov') ||
      path.endsWith('.m3u8') ||
      path.endsWith('.webm')) {
    return true;
  }
  const nonVideo = [
    '.jpg',
    '.jpeg',
    '.png',
    '.gif',
    '.webp',
    '.srt',
    '.vtt',
    '.ass',
  ];
  if (nonVideo.any(path.endsWith)) return false;
  final uri = Uri.tryParse(trimmed);
  final host = uri?.host.toLowerCase() ?? '';
  if ((host.endsWith('.weibocdn.com') || host.endsWith('.sinaimg.cn')) &&
      (lower.contains('kid=unistore,video') ||
          lower.contains('label=mp4_') ||
          lower.contains('label=hevc_') ||
          lower.contains('label=flv_'))) {
    return true;
  }
  return false;
}

/// 在真正拉起 ExoPlayer 之前判断是否应当先回源刷新新鲜签名地址：
/// 信息流续看快照 / 收藏 / 历史里的视频链接往往带已过期的 `Expires`。
bool shouldRefreshVideoBeforePlayback(
  VideoInfo video,
  VideoQuality? selected, {
  DateTime? now,
}) {
  if (video.statusId.trim().isEmpty) return false;
  final primary = normalizeMediaUrl(selected?.url ?? video.url);
  if (primary.isEmpty || !isDirectVideoMediaUrl(primary)) return true;
  if (isMediaUrlExpired(primary, now: now)) return true;
  return false;
}

/// 回源拿到新鲜清晰度列表后，尽量对齐用户刚才选中（或偏好）的那一档清晰度。
VideoQuality? matchQualityAfterRefresh(
  VideoInfo fresh,
  VideoQuality? preferred,
) {
  if (preferred == null || fresh.qualities.isEmpty) return fresh.current;
  final targetLabel = preferred.label.trim();
  if (targetLabel.isNotEmpty) {
    for (final q in fresh.qualities) {
      if (q.label.trim() == targetLabel) return q;
    }
  }
  if (preferred.height > 0) {
    for (final q in fresh.qualities) {
      if (q.height == preferred.height) return q;
    }
  }
  return fresh.current;
}

/// 单次播放器初始化尝试：包含目标地址、请求头与命中的清晰度档位。
class VideoPlaybackAttempt {
  const VideoPlaybackAttempt({
    required this.url,
    required this.referer,
    required this.userAgent,
    this.quality,
  });

  final String url;
  final String referer;
  final String userAgent;
  final VideoQuality? quality;
}

/// 为一次视频加载规划尝试顺序：
/// - 始终先把微博系明文 `http://` 归一化为 `https://`（兼容旧收藏/历史里留存的地址）；
/// - 未过期地址永远排在已过期签名地址之前，避免先撞一串 403；
/// - 针对当前档位依次尝试 `m.weibo.cn` 与 `weibo.com` Referer；
/// - 首次加载（[allowFallback] = true）时，把其余清晰度档位也排进候选，
///   任一单档 403 / 签名过期 / 编码不支持时自动回退到可播档位。
List<VideoPlaybackAttempt> buildVideoPlaybackAttempts(
  VideoInfo video,
  VideoQuality? selected, {
  required bool allowFallback,
  DateTime? now,
}) {
  final freshOut = <VideoPlaybackAttempt>[];
  final expiredOut = <VideoPlaybackAttempt>[];
  final seen = <String>{};

  void addPair(String rawUrl, VideoQuality? quality, {bool withDesktop = false}) {
    final normalized = normalizeMediaUrl(rawUrl);
    if (!isDirectVideoMediaUrl(normalized)) return;
    final expired = isMediaUrlExpired(normalized, now: now);
    final out = expired ? expiredOut : freshOut;
    final candidates = <String>[
      if (normalized.toLowerCase().startsWith('http://'))
        'https://${normalized.substring(7)}',
      normalized,
    ];
    for (final url in candidates) {
      if (seen.add('$url|m')) {
        out.add(
          VideoPlaybackAttempt(
            url: url,
            referer: 'https://m.weibo.cn/',
            userAgent: Api.webUa,
            quality: quality,
          ),
        );
      }
      if (withDesktop && seen.add('$url|w')) {
        out.add(
          VideoPlaybackAttempt(
            url: url,
            referer: 'https://weibo.com/',
            userAgent: Api.desktopUa,
            quality: quality,
          ),
        );
      }
    }
  }

  final primaryUrl = selected?.url ?? video.url;
  addPair(primaryUrl, selected, withDesktop: true);

  if (allowFallback) {
    final freshQualities = <VideoQuality>[];
    final expiredQualities = <VideoQuality>[];
    for (final quality in video.qualities) {
      if (isMediaUrlExpired(quality.url, now: now)) {
        expiredQualities.add(quality);
      } else {
        freshQualities.add(quality);
      }
    }
    for (final quality in [...freshQualities, ...expiredQualities]) {
      addPair(quality.url, quality);
    }
    if (video.url.isNotEmpty) {
      addPair(video.url, video.current);
    }
  }
  return [...freshOut, ...expiredOut];
}

/// 视频播放。微博 CDN 只认带 Referer 的请求，所以给播放器带上请求头；
/// 如果拿到的不是直链（视频页 / 第三方站点），播放页提示无法播放。
///
/// [videos] 是整条微博的视频序列：多视频微博（`mix_media_info` / 多视频）点任意一格
/// 进来都在这里，可以按序号切、播完自动接下一段。
///
/// 两条硬规矩（都是实测踩出来的）：
///
/// 1. 横屏视频要能全屏：进全屏时把系统方向锁到横屏、隐藏状态栏与导航条，
///    只留一层浮在画面上的控件；返回键先退全屏，再按才离开本页。
/// 2. 进度条必须自己声明横向拖动。本页是 prism 的 `CardPageRoute`，整页外面挂着
///    `DragBackRouteMixin` 的横向拖拽识别器；进度条原来只有 `onTapDown`，
///    手指一横向移动就没有任何成员接管，竞技场里只剩跟手返回，
///    于是「拖进度条」变成「把整页往右拖」。声明了横向拖动之后，
///    进度条在命中测试里更深、先进竞技场，拖动归它、页面不动。
class VideoPage extends StatefulWidget {
  const VideoPage({super.key, required this.videos, this.initialIndex = 0});

  final List<VideoInfo> videos;
  final int initialIndex;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  VideoPlayerController? _controller;
  bool _loading = true;
  String? _error;

  /// 整条微博的视频序列与当前第几个。空列表兜一条空视频，后面的错误分支照旧提示。
  late final List<VideoInfo> _videos = widget.videos.isEmpty
      ? const [VideoInfo(title: '', cover: '', url: '')]
      : List<VideoInfo>.from(widget.videos);
  late int _index = widget.initialIndex.clamp(0, _videos.length - 1);
  VideoInfo get _video => _videos[_index];

  /// 播完自动接下一段时防止重入。
  bool _advancing = false;
  late VideoQuality? _quality = _video.current;
  late VideoSpeed _speed = VideoSpeed.normal;

  /// 防止连续切条/切清晰度时旧的异步初始化结果覆盖新状态。
  int _initEpoch = 0;

  /// 已尝试从网页版详情补全清晰度的视频下标；以及本次网络默认选低档标记。
  final Set<int> _enrichedIndexes = {};
  bool _preferLowest = false;

  /// 长按临时倍速；松手或取消时清零并恢复到 [_speed]。
  double? _boostRate;
  bool _saving = false;
  double _saveProgress = 0;

  /// 全屏中：方向锁横屏、系统栏隐藏、顶栏与底栏都浮在画面上。
  bool _fullscreen = false;

  /// 全屏时控件静止几秒自动淡出，点一下画面再叫回来。
  bool _controlsVisible = true;
  Timer? _hideTimer;

  /// 当前主题亮度：本页是纯黑底，离开时要把状态栏图标改回主题那一档。
  Brightness _themeBrightness = Brightness.light;

  String get _url => normalizeMediaUrl(_quality?.url ?? _video.url);

  @override
  void initState() {
    super.initState();
    // 倍速跟着设置走：上一篇调过的档，下一篇打开还是它。
    _speed = context.read<Settings>().videoSpeed;
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _themeBrightness = Theme.of(context).brightness;
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    // 页面被回退时可能还在全屏里：把方向和系统栏还回去，别让下一页面卡在横屏。
    if (_fullscreen) _restoreSystemChrome();
    // 本页把状态栏图标改成了白色，回退后要恢复成当前主题那一档
    // （prism 只在主题变化时下发一次，不会替我们收尾）。
    SystemChrome.setSystemUIOverlayStyle(
      _themeBrightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
    );
    _controller?.dispose();
    super.dispose();
  }

  void _restoreSystemChrome() {
    unawaited(
      SystemChrome.setPreferredOrientations(DeviceOrientation.values),
    );
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }

  VideoInfo? _videoFromStatus(Status? status, int index) {
    if (status == null) return null;
    final fresh =
        status.videoAt(index) ??
        status.retweeted?.videoAt(index) ??
        status.video ??
        status.retweeted?.video;
    if (fresh == null || fresh.url.isEmpty) return null;
    return fresh;
  }

  bool _preferDesktopRefresh(VideoInfo video) =>
      video.qualities.length > 2 ||
      video.qualities.any((q) => q.height >= 1080 || q.width >= 1920);

  Future<VideoInfo?> _refreshVideoInfo() async {
    final statusId = _video.statusId.trim();
    if (statusId.isEmpty) return null;
    try {
      final status = await context.read<Repo>().refreshStatusForVideo(
        statusId,
        preferDesktop: _preferDesktopRefresh(_video),
      );
      if (status == null) return null;
      final freshList = status.videos.isNotEmpty
          ? status.videos
          : (status.retweeted?.videos ?? const <VideoInfo>[]);
      if (freshList.length == _videos.length) {
        for (var i = 0; i < freshList.length; i++) {
          if (freshList[i].url.isNotEmpty) _videos[i] = freshList[i];
        }
      }
      final fresh = _videoFromStatus(status, _index);
      if (fresh == null || fresh.url.isEmpty) return null;
      return fresh;
    } on Object {
      return null;
    }
  }

  VideoQuality? _qualityAfterRefresh(VideoInfo fresh, VideoQuality? preferred) {
    VideoQuality? matched;
    if (preferred != null) {
      final label = preferred.label.trim();
      if (label.isNotEmpty) {
        for (final q in fresh.qualities) {
          if (q.label.trim() == label) {
            matched = q;
            break;
          }
        }
      }
      if (matched == null && preferred.height > 0) {
        for (final q in fresh.qualities) {
          if (q.height == preferred.height) {
            matched = q;
            break;
          }
        }
      }
    }
    return matched ??
        defaultVideoQuality(fresh, preferLowest: _preferLowest) ??
        fresh.current;
  }

  /// 首次/切条前：必要时用网页版详情补全多清晰度，再按当前网络选默认档。
  Future<void> _prepareCurrent(int epoch) async {
    final index = _index;
    final video = _videos[index];
    final statusId = video.statusId.trim();
    final needsEnrich =
        statusId.isNotEmpty &&
        !_enrichedIndexes.contains(index) &&
        (video.qualities.length < 2 ||
            video.qualities.every((q) => q.height <= 0));
    if (needsEnrich) {
      _enrichedIndexes.add(index);
      try {
        final status = await context
            .read<Repo>()
            .desktopDetail(statusId)
            .timeout(const Duration(milliseconds: 1200));
        final fresh = _videoFromStatus(status, index);
        if (mounted &&
            _index == index &&
            epoch == _initEpoch &&
            fresh != null &&
            fresh.qualities.length >= _videos[index].qualities.length) {
          setState(() => _videos[index] = fresh);
        }
      } on Object {
        // 桌面详情失败不阻塞播放，继续用列表里的视频信息。
      }
    }
    final kind = await NetworkInfo.activeKind();
    if (!mounted || _index != index || epoch != _initEpoch) return;
    _preferLowest = kind == NetworkKind.mobile;
    final routed = defaultVideoQuality(
      _videos[index],
      preferLowest: _preferLowest,
    );
    if (routed != null) {
      setState(() => _quality = routed);
    }
  }

  /// 切到本条的另一个视频：先停旧控制器，再按新地址走一次 [_init]。
  ///
  /// 全屏中切条不退出全屏，方向锁与系统栏保持不动，看起来像播放列表翻页。
  Future<void> _switchTo(int index) async {
    if (index < 0 || index >= _videos.length || index == _index) {
      _advancing = false;
      return;
    }
    _initEpoch++;
    final previous = _controller;
    _hideTimer?.cancel();
    setState(() {
      _controller = null;
      _index = index;
      _quality = _video.current;
      _error = null;
      _loading = true;
      _boostRate = null;
    });
    await previous?.dispose();
    if (!mounted) return;
    await _init();
    if (mounted) setState(() => _advancing = false);
  }

  /// 当前这段播完了：还有下一段就自动接上（整条微博连着看完）。
  void _onControllerTick() {
    final controller = _controller;
    if (controller == null || !controller.value.isCompleted) return;
    if (_advancing || _index + 1 >= _videos.length) return;
    _advancing = true;
    unawaited(_switchTo(_index + 1));
  }

  Future<bool> _init({
    Duration? startAt,
    bool play = true,
    bool allowRefresh = true,
  }) async {
    final epoch = ++_initEpoch;
    final switching = _controller != null;
    if (!switching) {
      await _prepareCurrent(epoch);
      if (!mounted || epoch != _initEpoch) return false;
    }

    // 过期快照 / 收藏 / 历史链接先回源刷新，避免每档都白等播放器报错。
    if (allowRefresh &&
        _video.statusId.isNotEmpty &&
        shouldRefreshVideoBeforePlayback(_video, _quality)) {
      final preferred = _quality;
      final fresh = await _refreshVideoInfo();
      if (!mounted || epoch != _initEpoch) return false;
      if (fresh != null && fresh.url.isNotEmpty) {
        setState(() {
          _videos[_index] = fresh;
          _quality = _qualityAfterRefresh(fresh, preferred);
        });
        return _init(startAt: startAt, play: play, allowRefresh: false);
      }
    }

    final attempts = buildVideoPlaybackAttempts(
      _video,
      _quality,
      allowFallback: !switching && !_preferLowest,
    );
    if (attempts.isEmpty) {
      if (!mounted || epoch != _initEpoch) return false;
      setState(() {
        _loading = false;
        _error = '这一条不是视频直链';
      });
      return false;
    }

    final repo = context.read<Repo>();
    final cookie = repo.cookie();
    Object? lastError;

    for (final attempt in attempts) {
      if (!mounted || epoch != _initEpoch) return false;
      // 未刷新前如果轮到了已过期的兜底档位，立刻转入回源刷新。
      if (!switching &&
          allowRefresh &&
          _video.statusId.isNotEmpty &&
          isMediaUrlExpired(attempt.url)) {
        break;
      }
      final controller = VideoPlayerController.networkUrl(
        Uri.parse(attempt.url),
        httpHeaders: {
          'Referer': attempt.referer,
          'User-Agent': attempt.userAgent,
          if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
        },
      );
      try {
        await controller.initialize().timeout(const Duration(seconds: 15));
        if (!mounted || epoch != _initEpoch) {
          await controller.dispose();
          return false;
        }
        final previous = _controller;
        setState(() {
          _controller = controller;
          if (attempt.quality != null) _quality = attempt.quality;
          _boostRate = null;
          _loading = false;
          _error = null;
        });
        await previous?.dispose();
        // 换清晰度会新建控制器，倍速得重新设一遍。
        await controller.setPlaybackSpeed(_speed.rate);
        // 播完自动接下一段：多视频微博从第一段一路看完，不必回卡片点第二次。
        controller.addListener(_onControllerTick);
        if (startAt != null && startAt > Duration.zero) {
          await controller.seekTo(startAt);
        }
        if (play) await controller.play();
        return true;
      } on Object catch (e) {
        lastError = e;
        await controller.dispose();
        if (!mounted || epoch != _initEpoch) return false;
      }
    }

    // 首次加载或切换清晰度因签名过期/403/404 失败时，回源拉一次最新详情再重试一轮。
    if (allowRefresh && _video.statusId.isNotEmpty) {
      final preferred = _quality;
      final fresh = await _refreshVideoInfo();
      if (!mounted || epoch != _initEpoch) return false;
      if (fresh != null && fresh.url.isNotEmpty) {
        setState(() {
          _videos[_index] = fresh;
          _quality = _qualityAfterRefresh(fresh, preferred);
        });
        return _init(startAt: startAt, play: play, allowRefresh: false);
      }
    }

    // 换清晰度失败时保留原来那一档，别把正在看的画面弄没。
    if (!mounted || epoch != _initEpoch) return false;
    if (_controller != null) {
      setState(() => _loading = false);
      showHoboToast(context, '切换清晰度失败：$lastError', level: BannerLevel.error);
      return false;
    }
    setState(() {
      _loading = false;
      _error = lastError?.toString() ?? '视频加载失败';
    });
    return false;
  }

  void _toggle() {
    final controller = _controller;
    if (controller == null) return;
    _endLongPressSpeed();
    setState(() {
      if (controller.value.isPlaying) {
        controller.pause();
      } else {
        controller.play();
      }
    });
  }

  void _startLongPressSpeed() {
    final controller = _controller;
    if (controller == null || _loading) return;
    if (!controller.value.isInitialized || !controller.value.isPlaying) return;
    final target = longPressBoostRate(_speed);
    HapticFeedback.lightImpact();
    setState(() => _boostRate = target);
    unawaited(controller.setPlaybackSpeed(target));
  }

  void _endLongPressSpeed() {
    if (_boostRate == null) return;
    setState(() => _boostRate = null);
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      unawaited(controller.setPlaybackSpeed(_speed.rate));
    }
  }

  // ---------------------------------------------------------------------------
  // 全屏
  // ---------------------------------------------------------------------------

  /// 重置「控件自动隐藏」计时。非全屏时控件永远可见，只把计时器停掉。
  void _bumpControls() {
    _hideTimer?.cancel();
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    if (!_fullscreen) return;
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted || !_fullscreen) return;
      setState(() => _controlsVisible = false);
    });
  }

  /// 全屏下点画面：有控件就收起，没有就叫回来。
  void _toggleControls() {
    if (!_fullscreen) return;
    _hideTimer?.cancel();
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _bumpControls();
  }

  void _onScrubChanged(bool scrubbing) {
    _hideTimer?.cancel();
    // 松手之后重新开始倒计时，别在拖到一半时把控件淡掉。
    if (!scrubbing) _bumpControls();
  }

  Future<void> _setFullscreen(bool value) async {
    if (_fullscreen == value) return;
    _hideTimer?.cancel();
    setState(() {
      _fullscreen = value;
      _controlsVisible = true;
    });
    if (value) {
      // 只有横向视频才转屏：竖视频（9:16）硬转成横的只会越看越小。
      final aspect = _controller?.value.aspectRatio ?? 16 / 9;
      if (aspect > 1.05) {
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      }
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      if (mounted) _bumpControls();
    } else {
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      if (mounted) _bumpControls();
    }
  }

  // ---------------------------------------------------------------------------
  // 清晰度 / 倍速 / 保存
  // ---------------------------------------------------------------------------

  Future<void> _pickQuality() async {
    final qualities = _video.qualities;
    if (qualities.length < 2) return;
    final picked = await showHoboChoices<VideoQuality>(
      context,
      title: '清晰度',
      choices: [
        for (final quality in qualities)
          HoboChoice(
            value: quality,
            label: quality.label,
            subtitle: quality.detail.isEmpty ? null : quality.detail,
            selected: normalizeMediaUrl(quality.url) == _url,
          ),
      ],
    );
    if (picked == null || !mounted || normalizeMediaUrl(picked.url) == _url) {
      return;
    }
    final position = _controller?.value.position ?? Duration.zero;
    final wasPlaying = _controller?.value.isPlaying ?? true;
    final previous = _quality;
    setState(() {
      _quality = picked;
      _loading = true;
    });
    final ok = await _init(startAt: position, play: wasPlaying);
    if (!ok && mounted) setState(() => _quality = previous);
  }

  /// 播放列表：把这条微博的几段视频按序号列出来，直接跳到某一段。
  Future<void> _pickVideo() async {
    if (_videos.length < 2) return;
    final picked = await showHoboChoices<int>(
      context,
      title: '这条微博共 ${_videos.length} 个视频',
      choices: [
        for (var i = 0; i < _videos.length; i++)
          HoboChoice(
            value: i,
            label: _videos[i].title.isEmpty ? '视频 ${i + 1}' : _videos[i].title,
            subtitle: [
              '第 ${i + 1} 个',
              if (_videos[i].durationLabel.isNotEmpty) _videos[i].durationLabel,
            ].join(' · '),
            selected: i == _index,
          ),
      ],
    );
    if (picked == null || !mounted) return;
    await _switchTo(picked);
  }

  bool get _hasPrevious => _index > 0;

  bool get _hasNext => _index + 1 < _videos.length;

  void _step(int delta) => unawaited(_switchTo(_index + delta));

  Future<void> _pickSpeed() async {
    final picked = await showHoboChoices<VideoSpeed>(
      context,
      title: '播放速度',
      choices: [
        for (final speed in VideoSpeed.values)
          HoboChoice(
            value: speed,
            label: speed.label,
            subtitle: speed == VideoSpeed.normal ? '原速' : null,
            selected: speed == _speed,
          ),
      ],
    );
    if (picked == null || !mounted || picked == _speed) return;
    setState(() => _speed = picked);
    // 记进设置：退出播放器后再进来还是这一档。
    context.read<Settings>().applyVideoSpeed(picked);
    await _controller?.setPlaybackSpeed(picked.rate);
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _saveProgress = 0;
    });
    final repo = context.read<Repo>();
    final cookie = repo.cookie();
    try {
      var targetUrl = _url;
      var referer = 'https://m.weibo.cn/';
      var userAgent = Api.webUa;
      var useCookie = cookie != null && cookie.isNotEmpty;
      var refreshed = false;

      // 快照地址已过期时，下载前先回源拿新鲜链接，避免直接撞 403/404。
      if ((targetUrl.isEmpty || isMediaUrlExpired(targetUrl)) &&
          _video.statusId.isNotEmpty) {
        final preferred = _quality;
        final fresh = await _refreshVideoInfo();
        refreshed = true;
        if (mounted && fresh != null && fresh.url.isNotEmpty) {
          final matched = _qualityAfterRefresh(fresh, preferred);
          setState(() {
            _videos[_index] = fresh;
            if (_controller == null) _quality = matched;
          });
          targetUrl = normalizeMediaUrl(matched?.url ?? fresh.url);
        }
      }

      Future<void> tryDownload(String url) => MediaSaver.saveVideo(
        url,
        cookie: useCookie ? cookie : null,
        referer: referer,
        userAgent: userAgent,
        onProgress: (received, total) {
          if (!mounted || total <= 0) return;
          setState(() => _saveProgress = received / total);
        },
      );

      try {
        await tryDownload(targetUrl);
      } on Object catch (firstError) {
        final retryable =
            firstError is ApiException ||
            (firstError is ApiHttpException &&
                (firstError.code == 403 ||
                    firstError.code == 404 ||
                    firstError.code == 410));
        if (!retryable) rethrow;
        final candidates = <String>[];
        if (!refreshed && _video.statusId.isNotEmpty) {
          final preferred = _quality;
          final fresh = await _refreshVideoInfo();
          if (fresh != null && fresh.url.isNotEmpty) {
            final matched = _qualityAfterRefresh(fresh, preferred);
            if (mounted) {
              setState(() {
                _videos[_index] = fresh;
                if (_controller == null) _quality = matched;
              });
            }
            final freshPrimary = normalizeMediaUrl(matched?.url ?? fresh.url);
            if (freshPrimary.isNotEmpty) candidates.add(freshPrimary);
            for (final q in fresh.qualities) {
              final u = normalizeMediaUrl(q.url);
              if (u.isNotEmpty && !candidates.contains(u)) candidates.add(u);
            }
          }
        }
        for (final q in _video.qualities) {
          final u = normalizeMediaUrl(q.url);
          if (u.isNotEmpty &&
              u != targetUrl &&
              !isMediaUrlExpired(u) &&
              !candidates.contains(u)) {
            candidates.add(u);
          }
        }
        if (candidates.isEmpty) rethrow;
        Object? lastErr = firstError;
        var ok = false;
        referer = 'https://m.weibo.cn/';
        userAgent = Api.webUa;
        useCookie = cookie != null && cookie.isNotEmpty;
        for (final candidate in candidates) {
          try {
            await tryDownload(candidate);
            ok = true;
            break;
          } on Object catch (e) {
            lastErr = e;
          }
        }
        if (!ok) throw lastErr!;
      }

      if (mounted) showHoboToast(context, '已保存视频到相册');
    } on Object catch (e) {
      if (mounted) {
        showHoboToast(context, '保存失败：$e', level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ---------------------------------------------------------------------------
  // 构建
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final topInset = MediaQuery.paddingOf(context).top;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // 整页纯黑：状态栏 / 导航条图标必须用亮色，否则深色图标和背景糊成一片，
      // 看起来就像「进了播放页状态栏没了」。离开时在 dispose 里还原。
      value: const SystemUiOverlayStyle(
        statusBarColor: Color(0x00000000),
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Color(0xFF000000),
        systemNavigationBarIconBrightness: Brightness.light,
        systemNavigationBarDividerColor: Color(0x00000000),
      ),
      child: PopScope(
        // 全屏时先把返回键吃掉：第一下退全屏，第二下才关页面。
        canPop: !_fullscreen,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _fullscreen) unawaited(_setFullscreen(false));
        },
        child: ColoredBox(
          color: const Color(0xFF000000),
          child: Stack(
            children: [
              Positioned.fill(child: _buildVideo()),
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: _chrome(
                  Listener(
                    onPointerDown: (_) => _bumpControls(),
                    child: _buildTopBar(context),
                  ),
                ),
              ),
              if (_boostRate != null)
                Positioned(
                  left: 0,
                  right: 0,
                  top: topInset + 58,
                  child: IgnorePointer(
                    child: Center(child: _BoostSpeedBadge(rate: _boostRate!)),
                  ),
                ),
              if (controller != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: _chrome(
                    Listener(
                      onPointerDown: (_) => _bumpControls(),
                      child: _Controls(
                        controller: controller,
                        speed: _speed,
                        boostRate: _boostRate,
                        fullscreen: _fullscreen,
                        onPickSpeed: _pickSpeed,
                        onToggle: _toggle,
                        onToggleFullscreen: () =>
                            unawaited(_setFullscreen(!_fullscreen)),
                        onScrubChanged: _onScrubChanged,
                        playlist: _videos.length > 1,
                        onPrevious: _hasPrevious ? () => _step(-1) : null,
                        onNext: _hasNext ? () => _step(1) : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 全屏时给顶栏 / 底栏套一层淡入淡出；非全屏原样返回，不做多余的重建。
  Widget _chrome(Widget child) {
    if (!_fullscreen) return child;
    return AnimatedOpacity(
      opacity: _controlsVisible ? 1 : 0,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      child: IgnorePointer(ignoring: !_controlsVisible, child: child),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return Container(
      padding: EdgeInsets.fromLTRB(
        8 + padding.left,
        padding.top + 4,
        8 + padding.right,
        12,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x99000000), Color(0x00000000)],
        ),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () {
              if (_fullscreen) {
                unawaited(_setFullscreen(false));
              } else {
                Navigator.of(context).maybePop();
              }
            },
            tooltip: _fullscreen ? '退出全屏' : '返回',
            icon: const GlyphIcon(
              Glyphs.chevronBack,
              size: 24,
              color: Color(0xFFFFFFFF),
            ),
          ),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    _saving
                        ? '正在下载 ${(_saveProgress * 100).round()}%'
                        : (_video.title.isEmpty ? '视频' : _video.title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote.of(context).copyWith(
                      fontSize: 14,
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                ),
                // 多视频微博：标题后面挂一个「第几个 / 共几个」，点了就是播放列表。
                if (_videos.length > 1) ...[
                  const SizedBox(width: 6),
                  GestureDetector(
                    onTap: _pickVideo,
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: const ShapeDecoration(
                        color: Color(0x33FFFFFF),
                        shape: AppShape.full,
                      ),
                      child: Text(
                        '${_index + 1}/${_videos.length}',
                        style: AppTextStyle.caption1.of(context).copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (_videos.length > 1)
            IconButton(
              onPressed: _pickVideo,
              tooltip: '本微博的视频列表',
              icon: const GlyphIcon(
                HoboGlyphs.list,
                size: 20,
                color: Color(0xFFFFFFFF),
              ),
            ),
          if (_video.qualities.length > 1)
            TextButton(
              onPressed: _pickQuality,
              child: Text(
                _quality?.label ?? '清晰度',
                style: AppTextStyle.footnote.of(context).copyWith(
                  fontSize: 13,
                  color: const Color(0xFFFFFFFF),
                ),
              ),
            ),
          IconButton(
            onPressed: _save,
            tooltip: '保存视频',
            icon: _saving
                ? const ActivityIndicator(size: 20, color: Color(0xFFFFFFFF))
                : const GlyphIcon(
                    HoboGlyphs.download,
                    size: 20,
                    color: Color(0xFFFFFFFF),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildVideo() {
    final controller = _controller;
    if (controller == null) {
      if (_loading) {
        return const Center(
          child: ActivityIndicator(size: 28, color: Color(0xFFFFFFFF)),
        );
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Text(
            _error ?? '视频加载失败',
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote.of(context).copyWith(
              color: const Color(0xFFFFFFFF),
            ),
          ),
        ),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // 全屏里单击是「叫出 / 收起控件」，普通模式还是播放暂停。
      onTap: _fullscreen ? _toggleControls : _toggle,
      onLongPressStart: (_) {
        _bumpControls();
        _startLongPressSpeed();
      },
      onLongPressEnd: (_) => _endLongPressSpeed(),
      onLongPressCancel: _endLongPressSpeed,
      child: Center(
        child: AspectRatio(
          aspectRatio: controller.value.aspectRatio == 0
              ? 16 / 9
              : controller.value.aspectRatio,
          // 播放状态要跟着控制器走：换清晰度后 play() 不会触发本页重建，
          // 不监听的话暂停图标会一直挂在那儿。
          child: ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: controller,
            builder: (context, value, child) => Stack(
              fit: StackFit.expand,
              children: [
                child!,
                if (!value.isPlaying) const Center(child: _PlayOverlay()),
                if (_loading)
                  const Center(
                    child: ActivityIndicator(
                      size: 28,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
              ],
            ),
            child: VideoPlayer(controller),
          ),
        ),
      ),
    );
  }
}

class _BoostSpeedBadge extends StatelessWidget {
  const _BoostSpeedBadge({required this.rate});

  final double rate;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: const ShapeDecoration(
        color: Color(0xB3000000),
        shape: AppShape.full,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const GlyphIcon(
            HoboGlyphs.fastForward,
            size: 16,
            color: Color(0xFFFFFFFF),
          ),
          const SizedBox(width: 6),
          Text(
            '${formatPlaybackRate(rate)} 倍速播放中',
            style: AppTextStyle.caption1.of(context).copyWith(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: const Color(0xFFFFFFFF),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlayOverlay extends StatelessWidget {
  const _PlayOverlay();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 60,
      height: 60,
      alignment: Alignment.center,
      decoration: const ShapeDecoration(
        color: Color(0x73000000),
        shape: AppShape.full,
      ),
      child: const Padding(
        padding: EdgeInsets.only(left: 4),
        child: GlyphIcon(HoboGlyphs.play, size: 26, color: Color(0xFFFFFFFF)),
      ),
    );
  }
}

/// 底部控制条：一条整宽的进度条 + 一排按钮。
///
/// 进度条单独占一整行（原来是夹在时间文字中间、高 4dp 的一小段），
/// 既给了手指一个像样的落点，也顺手把「点了没反应」修掉：
/// 命中区 32dp、按下立刻跳到对应位置、横向拖动持续跟手。
class _Controls extends StatefulWidget {
  const _Controls({
    required this.controller,
    required this.speed,
    this.boostRate,
    required this.onPickSpeed,
    required this.onToggle,
    required this.onToggleFullscreen,
    required this.fullscreen,
    required this.onScrubChanged,
    this.playlist = false,
    this.onPrevious,
    this.onNext,
  });

  final VideoPlayerController controller;
  final VideoSpeed speed;
  final double? boostRate;
  final VoidCallback onPickSpeed;
  final VoidCallback onToggle;
  final VoidCallback onToggleFullscreen;
  final bool fullscreen;
  final ValueChanged<bool> onScrubChanged;

  /// 这条微博有多个视频：显示上一个 / 下一个，到头的那一侧置灰。
  final bool playlist;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  State<_Controls> createState() => _ControlsState();
}

class _ControlsState extends State<_Controls> {
  /// 同一时刻只发一次 seekTo，后来的目标覆盖前一个。
  /// 拖得快的时候每一帧都 await 一次 seekTo 会把解码器排队排死，
  /// 表现就是「条停了、画面也停了」。
  Duration? _queuedSeek;
  bool _draining = false;

  @override
  void dispose() {
    _draining = false;
    super.dispose();
  }

  void _seek(Duration target) {
    if (!widget.controller.value.isInitialized) return;
    _queuedSeek = target;
    if (_draining) return;
    _draining = true;
    unawaited(_drainSeeks());
  }

  Future<void> _drainSeeks() async {
    while (_queuedSeek != null) {
      if (!mounted) {
        _draining = false;
        return;
      }
      final next = _queuedSeek!;
      _queuedSeek = null;
      try {
        await widget.controller.seekTo(next);
      } on Object {
        break;
      }
    }
    _draining = false;
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return Container(
      padding: EdgeInsets.fromLTRB(
        // 进度条两端离屏幕边缘留出 20dp：Android 的手势导航会把从屏幕边缘
        // 起手的横向滑动判成「返回」，起点太靠边就会被系统抢走。
        16 + padding.left,
        4,
        16 + padding.right,
        padding.bottom + 10,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xB3000000), Color(0x00000000)],
        ),
      ),
      child: ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: widget.controller,
        builder: (context, value, _) {
          final duration = value.duration;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: VideoSeekBar(
                  position: value.position,
                  duration: duration,
                  isPlaying: value.isPlaying && !value.isBuffering,
                  playbackSpeed: value.playbackSpeed,
                  onSeek: _seek,
                  onScrubChanged: widget.onScrubChanged,
                ),
              ),
              Row(
                children: [
                  _iconButton(
                    value.isPlaying ? HoboGlyphs.pause : HoboGlyphs.play,
                    value.isPlaying ? '暂停' : '播放',
                    widget.onToggle,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    '${_time(value.position)} / ${_time(duration)}',
                    style: AppTextStyle.caption1.of(context).copyWith(
                      fontSize: 11.5,
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                  const Spacer(),
                  if (widget.playlist) ...[
                    _playlistButton(
                      Glyphs.chevronBack,
                      '上一个视频',
                      widget.onPrevious,
                    ),
                    _playlistButton(
                      Glyphs.chevronForward,
                      '下一个视频',
                      widget.onNext,
                    ),
                    const SizedBox(width: 4),
                  ],
                  _buildSpeedPill(),
                  const SizedBox(width: 6),
                  _iconButton(
                    widget.fullscreen
                        ? HoboGlyphs.fullscreenExit
                        : HoboGlyphs.fullscreen,
                    widget.fullscreen ? '退出全屏' : '全屏',
                    widget.onToggleFullscreen,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSpeedPill() {
    return GestureDetector(
      onTap: widget.onPickSpeed,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 30,
        constraints: const BoxConstraints(minWidth: 46),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: widget.boostRate != null
              ? context.colorScheme.primary.withValues(alpha: 0.85)
              : const Color(0x33FFFFFF),
          shape: AppShape.full,
        ),
        child: Text(
          widget.boostRate != null
              ? formatPlaybackRate(widget.boostRate!)
              : widget.speed.label,
          style: AppTextStyle.caption1.of(context).copyWith(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: const Color(0xFFFFFFFF),
          ),
        ),
      ),
    );
  }

  Widget _iconButton(Glyph glyph, String label, VoidCallback onTap) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(
            child: GlyphIcon(glyph, size: 22, color: const Color(0xFFFFFFFF)),
          ),
        ),
      ),
    );
  }

  /// 上一个 / 下一个：到头的那一侧置灰但仍然占位，避免按钮位置左右跳。
  Widget _playlistButton(Glyph glyph, String label, VoidCallback? onTap) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 32,
          height: 40,
          child: Center(
            child: Opacity(
              opacity: onTap == null ? 0.3 : 1,
              child: GlyphIcon(
                glyph,
                size: 20,
                color: const Color(0xFFFFFFFF),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _time(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}
