import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../chrome.dart';

/// 跟手渐进 + 松手吸附的 chrome 显隐包装。
///
/// [ChromeController.reveal] 是当前显现进度：手指拖动时直接跟随，
/// 松手后由 200ms 动画把进度吸附到 0 / 1，避免卡在半截。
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

  late int _seenSnapSerial;
  double _from = 1;
  double _to = 1;

  @override
  void initState() {
    super.initState();
    _seenSnapSerial = widget.chrome.snapSerial;
    widget.chrome.addListener(_handleChrome);
    _snap.addListener(_tick);
  }

  @override
  void didUpdateWidget(covariant HoboChromeReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chrome != widget.chrome) {
      oldWidget.chrome.removeListener(_handleChrome);
      widget.chrome.addListener(_handleChrome);
      _seenSnapSerial = widget.chrome.snapSerial;
      _snap.stop();
    }
  }

  @override
  void dispose() {
    widget.chrome.removeListener(_handleChrome);
    _snap.dispose();
    super.dispose();
  }

  void _tick() {
    final value = _from + (_to - _from) * _curve.value;
    widget.chrome.syncReveal(value);
    if (mounted) setState(() {});
  }

  void _handleChrome() {
    if (!mounted) return;
    final chrome = widget.chrome;
    if (chrome.revealDragging) {
      if (_snap.isAnimating) _snap.stop();
      setState(() {});
      return;
    }
    if (chrome.snapSerial == _seenSnapSerial) return;
    _seenSnapSerial = chrome.snapSerial;
    _animateTo(chrome.snapTarget);
  }

  void _animateTo(double target) {
    final begin = widget.chrome.reveal;
    if ((begin - target).abs() < 0.001) {
      _snap.stop();
      widget.chrome.syncReveal(target);
      setState(() {});
      return;
    }
    if (_snap.isAnimating && _to == target) return;
    _from = begin;
    _to = target;
    _snap
      ..stop()
      ..value = 0
      ..forward();
  }

  @override
  Widget build(BuildContext context) {
    final progress = widget.chrome.reveal.clamp(0.0, 1.0);
    final hidden = progress <= 0.001;
    Widget content = widget.child;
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
      child: FractionalTranslation(
        translation: widget.hiddenOffset * (1 - progress),
        child: content,
      ),
    );
  }
}
