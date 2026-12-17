/// 「平板模式」设置的落盘与读回。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('平板模式默认跟随屏幕，切换后落盘并在冷启动后读回', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = Settings(prefs);
    expect(settings.tabletLayout, TabletLayout.auto);

    settings.applyTabletLayout(TabletLayout.phone);
    expect(settings.tabletLayout, TabletLayout.phone);
    expect(prefs.getInt('tablet_layout'), TabletLayout.phone.index);

    // 冷启动重新读一遍设置，开关要还是「总是手机」。
    expect(Settings(prefs).tabletLayout, TabletLayout.phone);

    settings.applyTabletLayout(TabletLayout.tablet);
    expect(Settings(prefs).tabletLayout, TabletLayout.tablet);

    // 越界的旧值不会把形态读崩。
    await prefs.setInt('tablet_layout', 99);
    expect(Settings(prefs).tabletLayout, TabletLayout.phone);
  });
}
