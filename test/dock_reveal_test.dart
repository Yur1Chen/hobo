import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/ui/chrome.dart';

void main() {
  group('顶栏/底栏跟手进度与吸附', () {
    test('88dp 走完一档，越界夹在 0..1', () {
      final chrome = ChromeController();
      addTearDown(chrome.dispose);

      expect(chrome.reveal, 1.0);
      expect(chrome.revealDragging, isFalse);

      chrome.dragReveal(44);
      expect(chrome.reveal, closeTo(0.5, 1e-9));
      expect(chrome.revealDragging, isTrue);

      chrome.dragReveal(44);
      expect(chrome.reveal, 0.0);

      chrome.dragReveal(100);
      expect(chrome.reveal, 0.0);

      chrome.dragReveal(-44);
      expect(chrome.reveal, closeTo(0.5, 1e-9));

      chrome.dragReveal(-100);
      expect(chrome.reveal, 1.0);
    });

    test('松手按方向与帧率无关速度吸附：下滑超过30%即藏，上滑超过25%即露', () {
      final slowHideStay = ChromeController();
      addTearDown(slowHideStay.dispose);
      // 慢速下滑 16dp（约 100 dp/s，剩余约 0.818 > 0.70）→ 回弹显示
      for (var i = 0; i < 4; i++) {
        slowHideStay.dragReveal(4, elapsed: const Duration(milliseconds: 40));
      }
      slowHideStay.releaseReveal();
      expect(slowHideStay.revealDragging, isFalse);
      expect(slowHideStay.snapTarget, 1.0);
      expect(slowHideStay.snapSerial, 1);

      final hide = ChromeController();
      addTearDown(hide.dispose);
      // 慢速下滑 28dp（剩余约 0.68 <= 0.70）→ 顺势隐藏
      for (var i = 0; i < 7; i++) {
        hide.dragReveal(4, elapsed: const Duration(milliseconds: 40));
      }
      hide.releaseReveal();
      expect(hide.revealDragging, isFalse);
      expect(hide.snapTarget, 0.0);
      expect(hide.snapSerial, 1);

      final quickHide120Hz = ChromeController();
      addTearDown(quickHide120Hz.dispose);
      // 120Hz（8ms/帧）每帧 3.5dp ≈ 437 dp/s，总位移仅 10.5dp（reveal ≈ 0.88 < 0.92）→ 顺势隐藏
      for (var i = 0; i < 3; i++) {
        quickHide120Hz.dragReveal(
          3.5,
          elapsed: const Duration(milliseconds: 8),
        );
      }
      // 模拟抬手瞬间反向微抖 -0.8dp，不应翻转隐藏意图
      quickHide120Hz.dragReveal(-0.8, elapsed: const Duration(milliseconds: 8));
      quickHide120Hz.releaseReveal();
      expect(quickHide120Hz.snapTarget, 0.0);

      final show = ChromeController();
      addTearDown(show.dispose);
      show.dragReveal(88); // 完全隐藏
      // 慢速上拉 24dp（约 0.27 >= 0.25）→ 顺势显示
      for (var i = 0; i < 6; i++) {
        show.dragReveal(-4, elapsed: const Duration(milliseconds: 40));
      }
      show.releaseReveal();
      expect(show.snapTarget, 1.0);
    });

    test('快速拖动后停顿再松手不沿用旧速度', () async {
      final chrome = ChromeController();
      addTearDown(chrome.dispose);

      for (var i = 0; i < 3; i++) {
        chrome.dragReveal(3.5, elapsed: const Duration(milliseconds: 8));
      }
      expect(chrome.reveal, greaterThan(0.7));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      chrome.releaseReveal();
      expect(chrome.snapTarget, 1.0);
    });

    test('惯性滚动响应快速下滑收起与快速上滑露出', () {
      final chrome = ChromeController();
      addTearDown(chrome.dispose);

      chrome.flingReveal(40);
      expect(chrome.snapTarget, 0.0);
      chrome.syncReveal(0.0);

      chrome.flingReveal(-20);
      expect(chrome.snapTarget, 0.0); // 未达 48dp 阈值，不误触发
      chrome.flingReveal(-32);
      expect(chrome.snapTarget, 1.0); // 累计上滑 52dp → 平滑露出
    });

    test('没在拖动时松手不触发吸附', () {
      final chrome = ChromeController();
      addTearDown(chrome.dispose);
      chrome.releaseReveal();
      expect(chrome.snapSerial, 0);
    });

    test('showChrome 复位显隐，并请求吸附到完全显示', () {
      final chrome = ChromeController();
      addTearDown(chrome.dispose);
      chrome.dragReveal(88);
      expect(chrome.reveal, 0.0);
      chrome.releaseReveal();
      final serial = chrome.snapSerial;

      chrome.showChrome();
      expect(chrome.revealDragging, isFalse);
      expect(chrome.snapTarget, 1.0);
      expect(chrome.snapSerial, serial + 1);
    });

    test('吸附动画同步进度不额外通知', () {
      final chrome = ChromeController();
      addTearDown(chrome.dispose);
      var notified = 0;
      chrome.addListener(() => notified++);
      chrome.syncReveal(0.42);
      expect(chrome.reveal, 0.42);
      expect(notified, 0);
    });
  });
}
