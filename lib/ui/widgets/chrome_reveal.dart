import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../chrome.dart';

/// 跟手渐进 + 松手吸附的 chrome 显隐包装。
///
/// [ChromeController.reveal] 是当前显现进度：手指拖动时直接跟随，
/// 松手后按剩余行程动态选择 120ms–240ms 的缓动动画吸附到 0 / 1，
/// 避免卡在半截；使用 [RepaintBoundary] 与 [ValueListenableBuilder] 隔离重绘，
/// 滚动与吸附期间零重建 [child]，且始终保持子树结构稳定不触发卸载重挂。
class HoboChromeReveal extends StatefulWidget {
  const HoboChromeReveal({
    super.key,
    required this.chrome,
    required this.child,
    required this.hiddenOffset,
    this.fade = false,
    this.hiddenScale = 1.0,
    this.scaleAlignment = Alignment.center,
  });

  final ChromeController chrome;
  final Widget child;

  /// 完全隐藏时的位移方向（FractionalTranslation，按自身尺寸计）：
  /// 顶栏用 `Offset(0, -1)` 向上滑走，底栏用 `Offset(0, 1)` 向下沉。
  final Offset hiddenOffset;

  /// 是否随进度做透明度渐隐（底栏的玻璃需要保留采样，顶栏保持毛玻璃实感）。
  final bool fade;

  /// 完全隐藏时的缩放；1 表示不缩放。
  final double hiddenScale;
  final Alignment scaleAlignment;

  @override
  State<HoboChromeReveal> createState() => _HoboChromeRevealState();
}

class _HoboChromeRevealState extends State<HoboChromeReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _snap = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _snap,
    curve: Curves.easeOutCubic,
  );
  late final ValueNotifier<double> _progress = ValueNotifier<double>(
    widget.chrome.reveal.clamp(0.0, 1.0),
  );

  late int _seenSnapSerial;
  double _from = 1;
  double _to = 1;
  bool? _tickerWasEnabled;

  @override
  void initState() {
    super.initState();
    _seenSnapSerial = widget.chrome.snapSerial;
    widget.chrome.addListener(_handleChrome);
    _snap.addListener(_tick);
    _followChrome();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (enabled && _tickerWasEnabled == false) {
      // 静音期间启动的 snap 动画不会 tick（首帧时间被推迟）；恢复时直接对齐
      // 控制器已到达的进度，避免回到页面时从旧起点重播并与底栏脱节。
      _snap.stop();
      _followChrome();
    }
    _tickerWasEnabled = enabled;
  }

  @override
  void didUpdateWidget(covariant HoboChromeReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chrome != widget.chrome) {
      oldWidget.chrome.removeListener(_handleChrome);
      widget.chrome.addListener(_handleChrome);
      _seenSnapSerial = widget.chrome.snapSerial;
      _snap.stop();
      _followChrome();
    }
  }

  /// 新挂载 / 换 controller 时若吸附动画仍在进行，从当前进度接管到目标值，
  /// 避免实例只拿了一次静态进度后永久停在半截。
  void _followChrome() {
    final chrome = widget.chrome;
    final reveal = chrome.reveal.clamp(0.0, 1.0);
    _progress.value = reveal;
    if (!chrome.revealDragging &&
        (reveal - chrome.snapTarget).abs() >= 0.001) {
      _animateTo(chrome.snapTarget);
    }
  }

  @override
  void dispose() {
    widget.chrome.removeListener(_handleChrome);
    _snap.removeListener(_tick);
    _snap.dispose();
    _progress.dispose();
    super.dispose();
  }

  void _tick() {
    final value = (_from + (_to - _from) * _curve.value).clamp(0.0, 1.0);
    _progress.value = value;
    // 仅朝目标方向单调同步，避免顶栏与底栏两个实例在帧间互相回写倒退。
    final current = widget.chrome.reveal;
    final advancing = _to >= _from ? value >= current : value <= current;
    if (advancing) {
      widget.chrome.syncReveal(value);
    }
  }

  void _handleChrome() {
    if (!mounted) return;
    final chrome = widget.chrome;
    if (chrome.revealDragging) {
      if (_snap.isAnimating) _snap.stop();
      _progress.value = chrome.reveal.clamp(0.0, 1.0);
      return;
    }
    if (chrome.snapSerial == _seenSnapSerial) return;
    _seenSnapSerial = chrome.snapSerial;
    _animateTo(chrome.snapTarget);
  }

  void _animateTo(double target) {
    // 统一从控制器当前进度起跳，保证顶栏与底栏的起止点与时长完全同步。
    final begin = widget.chrome.reveal.clamp(0.0, 1.0);
    final distance = (begin - target).abs();
    if (distance < 0.001) {
      _snap.stop();
      _progress.value = target;
      widget.chrome.syncReveal(target);
      return;
    }
    if (_snap.isAnimating && _to == target) return;
    _from = begin;
    _to = target;
    _progress.value = begin;
    // 剩余行程越短吸附越利落（120ms ~ 240ms），避免收尾拖沓。
    final ms = (120 + distance * 120).round().clamp(120, 240);
    _snap
      ..stop()
      ..duration = Duration(milliseconds: ms)
      ..value = 0
      ..forward();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ValueListenableBuilder<double>(
        valueListenable: _progress,
        child: widget.child,
        builder: (context, rawProgress, child) {
          final progress = rawProgress.clamp(0.0, 1.0);
          final hidden = progress <= 0.001;
          Widget content = child!;
          // 保持 LiquidGlassFade / Transform 始终在位，避免跨阈值拆树导致子树卸载重建；
          // alpha == 255 时由 _RenderLiquidGlassFade.paint 内部零开销直通绘制。
          if (widget.fade) {
            content = LiquidGlassFade(
              opacity: AlwaysStoppedAnimation<double>(progress),
              child: content,
            );
          }
          if (widget.hiddenScale != 1.0) {
            content = Transform.scale(
              scale: widget.hiddenScale + (1 - widget.hiddenScale) * progress,
              alignment: widget.scaleAlignment,
              child: content,
            );
          }
          return Offstage(
            offstage: hidden,
            child: IgnorePointer(
              ignoring: progress < 0.5,
              child: FractionalTranslation(
                translation: widget.hiddenOffset * (1 - progress),
                child: content,
              ),
            ),
          );
        },
      ),
    );
  }
}
