import 'package:flutter/foundation.dart';

/// 首页顶栏 / 底栏的连续显隐进度与「刷新到最新」请求。
///
/// 顶栏与底栏共用 [reveal]：0 完全收起，1 完全显示。
/// 滚动时 1:1 跟手变化；松手后结合拖动方向与帧率无关的速度（dp/s）
/// 平滑吸附到 0 或 1，惯性滚动阶段也能自然响应快速上滑回看或下滑浏览。
class ChromeController extends ChangeNotifier {
  /// 从完全隐藏到完全显示对应的滚动距离（逻辑像素），贴合顶栏/底栏真实高度。
  static const double revealDistance = 88;

  /// 松手吸附的方向阈值：
  /// - 向下滑（隐藏趋势）时收起超过 30%（reveal <= 0.70）即顺势隐藏；
  /// - 向上滑（露出趋势）时露出超过 25%（reveal >= 0.25）即顺势显示。
  static const double _hideSnapThreshold = 0.70;
  static const double _showSnapThreshold = 0.25;

  /// 帧率无关的轻扫速度阈值（dp/s），在 60Hz / 90Hz / 120Hz 下触发手感一致。
  static const double _quickVelocityThreshold = 360.0;

  /// 单帧无时间间隔可算时的兜底步长阈值（逻辑像素，兼容单步/同步测试）。
  static const double _quickSingleStepFallback = 10.0;

  /// 距离最后一次拖动超过该时长视为手指已停住，松手不再沿用旧速度。
  static const int _velocityIdleCutoffUs = 100000;

  /// 忽略抬手瞬间小于该阈值的反向微抖（逻辑像素），防止拇指离屏翻转方向。
  static const double _jitterIgnoreDelta = 1.5;

  /// 惯性滚动阶段触发自动收起 / 露出的累计位移阈值（逻辑像素）。
  static const double flingHideThreshold = 36;
  static const double flingShowThreshold = 48;

  int _homeRequests = 0;

  double _reveal = 1;
  bool _dragging = false;
  double _snapTarget = 1;
  int _snapSerial = 0;

  /// 过滤离屏微抖后的有效拖动方向（+1 向下隐藏，-1 向上露出，0 未知）。
  int _dragDir = 0;

  /// 同向微位移累计，用于判定微小步长是否真的构成换向。
  double _dirAccum = 0;

  /// 指数平滑后的手指拖动速度（dp/s，>0 向下，<0 向上）。
  double _dragVelocity = 0;

  /// 最近一次单步拖动位移（用于尚未测到有效时间间隔的兜底判断）。
  double _lastDragDelta = 0;

  /// 上一次 [dragReveal] 的时间戳（微秒）。
  int _lastDragUs = 0;

  /// 单调时钟，避免系统时间跳变影响速度计算。
  final Stopwatch _clock = Stopwatch()..start();

  /// 惯性滚动阶段同向累计位移。
  double _flingAccum = 0;

  /// 双击底栏「微博」的累加计数，按钮在收不到命令时才复用。
  int get homeRequests => _homeRequests;

  /// 顶栏 / 底栏显现进度：0 完全隐藏，1 完全显示。
  double get reveal => _reveal;

  /// 手指正在拖动显隐进度时为 true：界面直接跟手，不做补间。
  bool get revealDragging => _dragging;

  /// 松手或显式复位后的吸附目标（0 或 1）。
  double get snapTarget => _snapTarget;

  /// 每次触发吸附自增，界面据此播放一次吸附动画。
  int get snapSerial => _snapSerial;

  /// 滚动跟手：delta > 0（向下滚）收起，delta < 0（向上回拉）露出。
  /// 可选 [elapsed] 供测试注入帧间隔；默认使用系统单调时钟计算帧率无关速度。
  void dragReveal(double delta, {Duration? elapsed}) {
    if (delta == 0) return;
    _flingAccum = 0;

    final nowUs = _clock.elapsedMicroseconds;
    final dtUs = elapsed?.inMicroseconds ??
        (_lastDragUs > 0 ? nowUs - _lastDragUs : 0);
    _lastDragUs = nowUs;

    // 过滤抬手瞬间 < 1.5dp 的反向微抖：同向累计满 2dp 或单步 >= 1.5dp 才切换有效方向。
    if ((delta > 0 && _dirAccum < 0) || (delta < 0 && _dirAccum > 0)) {
      _dirAccum = 0;
    }
    _dirAccum += delta;
    final stepDir = delta > 0 ? 1 : -1;
    final isOppositeJitter =
        _dragDir != 0 &&
        stepDir != _dragDir &&
        delta.abs() < _jitterIgnoreDelta &&
        _dirAccum.abs() < 2.0;

    if (!isOppositeJitter) {
      if (delta.abs() >= _jitterIgnoreDelta || _dirAccum.abs() >= 2.0) {
        if (_dragDir != 0 && _dragDir != stepDir) _dragVelocity = 0;
        _dragDir = stepDir;
        _lastDragDelta = delta;
      }
      // 只在合理帧间隔（4ms ~ 120ms，覆盖 8Hz ~ 240Hz）内更新平滑速度；
      // 间隔过长说明拖动已中断，旧速度清零而不是保留到松手。
      if (dtUs >= 4000 && dtUs <= 120000) {
        final instant = delta * 1e6 / dtUs;
        _dragVelocity = _dragVelocity == 0
            ? instant
            : _dragVelocity * 0.4 + instant * 0.6;
      } else if (dtUs > 120000) {
        _dragVelocity = 0;
      }
    }

    final next = (_reveal - delta / revealDistance).clamp(0.0, 1.0);
    final wasDragging = _dragging;
    _dragging = true;
    if (next == _reveal && wasDragging) return;
    _reveal = next;
    notifyListeners();
  }

  /// 惯性滚动阶段响应方向：
  /// - 明显继续下滑时自动收起顶栏/底栏；
  /// - 明显快速上滑时自动露出顶栏/底栏，避免一直藏到顶才出现。
  void flingReveal(double delta) {
    if (_dragging || delta == 0) return;
    if ((delta > 0 && _flingAccum < 0) || (delta < 0 && _flingAccum > 0)) {
      _flingAccum = 0;
    }
    _flingAccum += delta;
    if (_flingAccum >= flingHideThreshold) {
      _flingAccum = 0;
      if (_reveal > 0.001 || _snapTarget != 0.0) {
        hideChrome();
      }
    } else if (_flingAccum <= -flingShowThreshold) {
      _flingAccum = 0;
      if (_reveal < 0.999 || _snapTarget != 1.0) {
        showChrome();
      }
    }
  }

  /// 手指松开：结合当前进度、有效拖动方向与帧率无关的手速决定吸附到 0 还是 1。
  void releaseReveal() {
    if (!_dragging) return;
    _dragging = false;
    final dir = _dragDir;
    final idleUs = _lastDragUs > 0
        ? _clock.elapsedMicroseconds - _lastDragUs
        : 0;
    final idle = idleUs > _velocityIdleCutoffUs;
    final velocity = idle ? 0.0 : _dragVelocity;
    // 手指停住超时后不能再拿停顿前的单步位移当「快速滑动」。
    final last = idle ? 0.0 : _lastDragDelta;
    _resetTracking();

    if (_reveal <= 0.001) {
      _snapTarget = 0.0;
    } else if (_reveal >= 0.999) {
      _snapTarget = 1.0;
    } else if (dir > 0) {
      final fastHide = velocity >= _quickVelocityThreshold ||
          (velocity == 0 && last >= _quickSingleStepFallback);
      // 向下收起意图：快滑或已收起超过 30% 即顺势隐藏。
      final hide =
          _reveal <= _hideSnapThreshold || (fastHide && _reveal < 0.92);
      _snapTarget = hide ? 0.0 : 1.0;
    } else if (dir < 0) {
      final fastShow = velocity <= -_quickVelocityThreshold ||
          (velocity == 0 && last <= -_quickSingleStepFallback);
      // 向上拉出意图：快滑或已露出超过 25% 即顺势完整显示。
      final show =
          _reveal >= _showSnapThreshold || (fastShow && _reveal > 0.08);
      _snapTarget = show ? 1.0 : 0.0;
    } else {
      _snapTarget = _reveal > 0.5 ? 1.0 : 0.0;
    }
    _snapSerial++;
    notifyListeners();
  }

  /// 切 Tab / 刷新 / 回顶等显式复位：顶栏与底栏一起回到完全显示。
  void showChrome() {
    _resetTracking();
    if (_dragging || _reveal < 0.999 || _snapTarget != 1.0) {
      _dragging = false;
      _snapTarget = 1.0;
      _snapSerial++;
      notifyListeners();
    }
  }

  /// 显式触发平滑收起（例如惯性快速下滑）。
  void hideChrome() {
    _resetTracking();
    if (_dragging || _reveal > 0.001 || _snapTarget != 0.0) {
      _dragging = false;
      _snapTarget = 0.0;
      _snapSerial++;
      notifyListeners();
    }
  }

  void _resetTracking() {
    _dragDir = 0;
    _dirAccum = 0;
    _dragVelocity = 0;
    _lastDragDelta = 0;
    _lastDragUs = 0;
    _flingAccum = 0;
  }

  /// 吸附动画每帧把当前显示进度同步回控制器（动画由界面驱动，不再通知）。
  void syncReveal(double value) {
    _reveal = value.clamp(0.0, 1.0);
  }

  void requestHomeRefresh() {
    _homeRequests++;
    notifyListeners();
  }

  @override
  void dispose() {
    _clock.stop();
    super.dispose();
  }
}
