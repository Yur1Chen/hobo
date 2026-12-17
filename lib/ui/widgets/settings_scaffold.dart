import 'package:flutter/widgets.dart';

import 'common.dart';

/// 设置二级页的统一骨架：浮动标题栏 + 返回键 + 与设置首页一致的分组列表留白。
class SettingsCategoryPage extends StatelessWidget {
  const SettingsCategoryPage({
    super.key,
    required this.title,
    required this.children,
  });

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return HoboPage(
      title: title,
      leading: const HoboBackButton(),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          0,
          pageTopInset(context),
          0,
          pageBottomInset(context),
        ),
        children: children,
      ),
    );
  }
}
