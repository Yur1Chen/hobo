import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// 视频进度条：一条整宽的轨道 + 白色圆点，整个高度都是命中区。
///
/// 1. 声明 `onHorizontalDrag*` 抢占横向手势，防止被 `DragBackRouteMixin` 的跟手返回抢走。
/// 2. 针对 `video_player` 原生进度回调仅约 500ms 一次（2 FPS）导致的「一卡一卡」跳动，
///    播放中启用 [Ticker] 按 [playbackSpeed] 做帧间平滑插值（60/120 FPS），
///    缓冲卡顿超过 800ms 未收到新锚点时自动停住不虚跑。
/// 3. 松手后加短暂防回弹锁，等原生 `seekTo` 落地后再交还给播放进度，消除闪回旧位置的抖动。
class VideoSeekBar extends StatefulWidget {
  const VideoSeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.onSeek,
    required this.onScrubChanged,
    this.isPlaying = false,
    this.playbackSpeed = 1.0,
    this.trackHeight = 4,
    this.height = 32,
  });

  /// 控制器当前进度（没在拖动时按它做插值锚点）。
  final Duration position;

  /// 总时长；为 0 时（还没拿到时长）不响应手势。
  final Duration duration;

  /// 按下 / 拖动中持续回调目标位置。
  final ValueChanged<Duration> onSeek;

  /// 开始拖动（true）与松手 / 取消（false），外层据此暂停控件自动隐藏。
  final ValueChanged<bool> onScrubChanged;

  /// 当前是否正在流畅播放（不含缓冲态）；为 true 时启用帧间平滑插值。
  final bool isPlaying;

  /// 当前播放倍速，用于校准帧间插值速率。
  final double playbackSpeed;

  final double trackHeight;
  final double height;

  @override
  State<VideoSeekBar> createState() => _VideoSeekBarState();
}

class _VideoSeekBarState extends State<VideoSeekBar>
    with SingleTickerProviderStateMixin {
  /// 拖动中的比例；非空时完全跟手。
  double? _scrubRatio;

  /// 松手后等待异步 seekTo 落地的防回弹锁。
  double? _pendingSeekRatio;
  Timer? _pendingSeekTimer;
  int _pendingSeekToken = 0;

  /// 帧间平滑插值状态：记录最近一次原生进度回调的锚点与本地时钟。
  late final Ticker _ticker;
  Duration _anchorPos = Duration.zero;
  DateTime _anchorAt = DateTime.now();
  double _displayMs = 0;

  void _cancelPendingSeek() {
    _pendingSeekTimer?.cancel();
    _pendingSeekTimer = null;
    _pendingSeekToken++;
    _pendingSeekRatio = null;
  }

  @override
  void initState() {
    super.initState();
    _anchorPos = widget.position;
    _anchorAt = DateTime.now();
    _displayMs = widget.position.inMilliseconds.toDouble();
    _ticker = createTicker(_onTick);
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant VideoSeekBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final now = DateTime.now();
    final total = widget.duration.inMilliseconds;

    if (widget.position != oldWidget.position ||
        widget.duration != oldWidget.duration) {
      // 若有松手防回弹锁，检查原生进度是否已追上目标；超时由 Timer 兜底。
      if (_pendingSeekRatio != null && total > 0) {
        final targetMs = _pendingSeekRatio! * total;
        final arrived = (widget.position.inMilliseconds - targetMs).abs() <= 900;
        if (arrived) _cancelPendingSeek();
      }

      if (_pendingSeekRatio == null) {
        final incomingMs = widget.position.inMilliseconds.toDouble();
        final justStopped = !widget.isPlaying && oldWidget.isPlaying;
        if (justStopped && _scrubRatio == null && _displayMs > incomingMs) {
          // 暂停 / 开始缓冲与滞后 position 同帧到达时，保留当前视觉位置。
          final held = total > 0
              ? _displayMs.clamp(0.0, total.toDouble())
              : _displayMs;
          _displayMs = held;
          _anchorPos = Duration(milliseconds: held.round());
          _anchorAt = now;
        } else {
          // 正常顺播时如果插值只超前了一点点（< 220ms），保留平滑连续性不往回跳。
          final isForwardDrift = widget.isPlaying &&
              _scrubRatio == null &&
              _displayMs > incomingMs &&
              (_displayMs - incomingMs) < 220;
          _anchorPos = isForwardDrift
              ? Duration(milliseconds: _displayMs.round())
              : widget.position;
          _anchorAt = now;
          if (!isForwardDrift) {
            _displayMs = incomingMs;
          }
        }
      }
    } else if (!widget.isPlaying && oldWidget.isPlaying) {
      // 刚暂停 / 进入缓冲：不拿滞后 position 把进度条拉回去，以当前显示值为锚点。
      final held = total > 0
          ? _displayMs.clamp(0.0, total.toDouble())
          : _displayMs;
      _displayMs = held;
      _anchorPos = Duration(milliseconds: held.round());
      _anchorAt = now;
    } else if (widget.isPlaying && !oldWidget.isPlaying) {
      // 恢复播放：重置时钟起点，并把视觉位置衔接到真实进度上。
      final incomingMs = widget.position.inMilliseconds.toDouble();
      final held = _displayMs > incomingMs ? _displayMs : incomingMs;
      final next = total > 0 ? held.clamp(0.0, total.toDouble()) : held;
      _displayMs = next;
      _anchorPos = Duration(milliseconds: next.round());
      _anchorAt = now;
    }

    if (widget.playbackSpeed != oldWidget.playbackSpeed) {
      // 倍速变化时以当前显示位置重设锚点，避免旧锚点 × 新速度导致瞬间跳变。
      final held = total > 0
          ? _displayMs.clamp(0.0, total.toDouble())
          : _displayMs;
      _displayMs = held;
      _anchorPos = Duration(milliseconds: held.round());
      _anchorAt = now;
    }

    _syncTicker();
  }

  @override
  void dispose() {
    _pendingSeekTimer?.cancel();
    _ticker.dispose();
    super.dispose();
  }

  bool get _shouldTick =>
      widget.isPlaying &&
      _scrubRatio == null &&
      _pendingSeekRatio == null &&
      widget.duration > Duration.zero;

  void _syncTicker() {
    if (_shouldTick) {
      if (!_ticker.isActive) _ticker.start();
    } else {
      if (_ticker.isActive) _ticker.stop();
    }
  }

  void _onTick(Duration _) {
    if (!mounted || !_shouldTick) return;
    final total = widget.duration.inMilliseconds.toDouble();
    if (total <= 0) return;

    final elapsedMs =
        DateTime.now().difference(_anchorAt).inMilliseconds.clamp(0, 800);
    final speed = widget.playbackSpeed.clamp(0.25, 4.0);
    final nextMs =
        (_anchorPos.inMilliseconds + elapsedMs * speed).clamp(0.0, total);
    if ((nextMs - _displayMs).abs() >= 1.0) {
      setState(() => _displayMs = nextMs);
    }
  }

  double _ratioAt(double dx, double width) {
    if (width <= 0) return 0;
    return (dx / width).clamp(0.0, 1.0).toDouble();
  }

  Duration _target(double ratio) {
    final total = widget.duration.inMilliseconds;
    return Duration(milliseconds: (total * ratio).round());
  }

  void _start(double dx, double width) {
    if (widget.duration <= Duration.zero) return;
    final ratio = _ratioAt(dx, width);
    _cancelPendingSeek();
    setState(() {
      _scrubRatio = ratio;
    });
    _syncTicker();
    widget.onScrubChanged(true);
    widget.onSeek(_target(ratio));
  }

  void _update(double dx, double width) {
    if (_scrubRatio == null) return;
    final ratio = _ratioAt(dx, width);
    setState(() => _scrubRatio = ratio);
    widget.onSeek(_target(ratio));
  }

  void _end() {
    final ratio = _scrubRatio;
    if (ratio == null) return;
    final target = _target(ratio);
    widget.onSeek(target);
    if (mounted) {
      _pendingSeekTimer?.cancel();
      final token = ++_pendingSeekToken;
      setState(() {
        _scrubRatio = null;
        _pendingSeekRatio = ratio;
        _anchorPos = target;
        _anchorAt = DateTime.now();
        _displayMs = target.inMilliseconds.toDouble();
      });
      _pendingSeekTimer = Timer(const Duration(milliseconds: 550), () {
        if (!mounted ||
            token != _pendingSeekToken ||
            _pendingSeekRatio == null) {
          return;
        }
        setState(() {
          _pendingSeekRatio = null;
          // 锁超时说明 seek 未落地（如暂停态 seekTo 失败），回到控制器真实进度。
          _displayMs = widget.position.inMilliseconds.toDouble();
          _anchorPos = widget.position;
          _anchorAt = DateTime.now();
        });
        _syncTicker();
      });
      _syncTicker();
    }
    widget.onScrubChanged(false);
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.duration.inMilliseconds;
    final ratio = _scrubRatio ??
        _pendingSeekRatio ??
        (total <= 0 ? 0.0 : (_displayMs / total).clamp(0.0, 1.0).toDouble());
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final track = widget.trackHeight;
        final trackTop = (widget.height - track) / 2;
        final thumb = _scrubRatio == null ? 10.0 : 14.0;
        final fill = (width * ratio).clamp(0.0, width).toDouble();
        final thumbLeft = (fill - thumb / 2)
            .clamp(0.0, (width - thumb).clamp(0.0, width))
            .toDouble();
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // 横向拖动归自己，别让整页的跟手返回抢走。
          onHorizontalDragStart: (d) => _start(d.localPosition.dx, width),
          onHorizontalDragUpdate: (d) => _update(d.localPosition.dx, width),
          onHorizontalDragEnd: (_) => _end(),
          onHorizontalDragCancel: _end,
          // 轻点：按下就跳，抬起收尾，不必先移动过拖动阈值。
          onTapDown: (d) => _start(d.localPosition.dx, width),
          onTapUp: (_) => _end(),
          onTapCancel: _end,
          child: SizedBox(
            height: widget.height,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: trackTop,
                  height: track,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0x4DFFFFFF),
                      borderRadius: BorderRadius.circular(track / 2),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  top: trackTop,
                  height: track,
                  width: fill,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFFFF),
                      borderRadius: BorderRadius.circular(track / 2),
                    ),
                  ),
                ),
                Positioned(
                  left: thumbLeft,
                  top: (widget.height - thumb) / 2,
                  width: thumb,
                  height: thumb,
                  child: const DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0xFFFFFFFF),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
