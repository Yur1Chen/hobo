import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/ui/chrome.dart';

void main() {
  group('顶栏/底栏跟手进度与吸附', () {
    test('60dp 走完一档，越界夹在 0..1', () {
      final chrome = ChromeController();
      addTearDown(chrome.dispose);

      expect(chrome.reveal, 1.0);
      expect(chrome.revealDragging, isFalse);

      chrome.dragReveal(30);
      expect(chrome.reveal, closeTo(0.5, 1e-9));
      expect(chrome.revealDragging, isTrue);

      chrome.dragReveal(30);
      expect(chrome.reveal, 0.0);

      chrome.dragReveal(100);
      expect(chrome.reveal, 0.0);

      chrome.dragReveal(-30);
      expect(chrome.reveal, closeTo(0.5, 1e-9));

      chrome.dragReveal(-100);
      expect(chrome.reveal, 1.0);
    });

    test('松手超过一半吸附显示，不超过一半吸附隐藏', () {
      final show = ChromeController();
      addTearDown(show.dispose);
      show.dragReveal(29); // 剩约 0.517，超过一半
      show.releaseReveal();
      expect(show.revealDragging, isFalse);
      expect(show.snapTarget, 1.0);
      expect(show.snapSerial, 1);

      final hide = ChromeController();
      addTearDown(hide.dispose);
      hide.dragReveal(30); // 正好一半，不算超过
      hide.releaseReveal();
      expect(hide.revealDragging, isFalse);
      expect(hide.snapTarget, 0.0);
      expect(hide.snapSerial, 1);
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
      chrome.dragReveal(60);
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
