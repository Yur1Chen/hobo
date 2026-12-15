import 'package:flutter/foundation.dart';

/// 首页顶栏 / 底栏的连续显隐进度与「刷新到最新」请求。
///
/// 顶栏与底栏共用 [reveal]：0 完全收起，1 完全显示；滚动时跟手变化，
/// 松手后由外壳和顶栏各自吸附到最近一端。
class ChromeController extends ChangeNotifier {
  /// 从完全隐藏到完全显示对应的滚动距离（逻辑像素）。
  static const double revealDistance = 60;

  int _homeRequests = 0;

  double _reveal = 1;
  bool _dragging = false;
  double _snapTarget = 1;
  int _snapSerial = 0;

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
  void dragReveal(double delta) {
    if (delta == 0) return;
    final next = (_reveal - delta / revealDistance).clamp(0.0, 1.0);
    final wasDragging = _dragging;
    _dragging = true;
    if (next == _reveal && wasDragging) return;
    _reveal = next;
    notifyListeners();
  }

  /// 手指松开：露出来过半就完整显示，没过半就收回去。
  void releaseReveal() {
    if (!_dragging) return;
    _dragging = false;
    _snapTarget = _reveal > 0.5 ? 1.0 : 0.0;
    _snapSerial++;
    notifyListeners();
  }

  /// 切 Tab / 刷新 / 回顶等显式复位：顶栏与底栏一起回到完全显示。
  void showChrome() {
    var changed = false;
    if (_dragging || _reveal != 1.0) {
      _dragging = false;
      _snapTarget = 1.0;
      _snapSerial++;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// 吸附动画每帧把当前显示进度同步回控制器（动画由界面驱动，不再通知）。
  void syncReveal(double value) {
    _reveal = value.clamp(0.0, 1.0);
  }

  void requestHomeRefresh() {
    _homeRequests++;
    notifyListeners();
  }
}
