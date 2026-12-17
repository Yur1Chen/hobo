import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/notice_center.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/settings_scaffold.dart';

/// 通知：通知中心入口与提醒方式。
class NotificationSettingsPage extends StatelessWidget {
  const NotificationSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final repo = context.watch<Repo>();
    final center = context.watch<NoticeCenter>();
    final unread = center.unreadCount;
    return SettingsCategoryPage(
      title: '通知',
      children: [
        HoboSection(
          title: '通知中心',
          footer: '通知按账号记在本机：看过的不再计入未读，退出登录后清空。',
          children: [
            HoboRow(
              title: '通知中心',
              subtitle: unread > 0
                  ? '$unread 条未读 · 评论 ${center.unreadOf(NoticeKind.comment)} · '
                        '赞 ${center.unreadOf(NoticeKind.like)}'
                  : (repo.hasSession() ? '评论与赞都集中在这里' : '登录后才会收到通知'),
              leading: const GlyphIcon(HoboGlyphs.messages, size: 20),
              showChevron: true,
              onPressed: () => openNoticeCenter(context),
            ),
          ],
        ),
        HoboSection(
          title: '提醒方式',
          children: [
            HoboRow(
              title: '评论通知',
              subtitle: '别人评论你的微博时提醒',
              leading: const GlyphIcon(HoboGlyphs.comment, size: 20),
              trailing: Switch(
                value: settings.notifyComments,
                onChanged: settings.applyNotifyComments,
              ),
            ),
            HoboRow(
              title: '点赞通知',
              subtitle: '别人赞你的微博或评论时提醒',
              leading: const GlyphIcon(HoboGlyphs.like, size: 20),
              trailing: Switch(
                value: settings.notifyLikes,
                onChanged: settings.applyNotifyLikes,
              ),
            ),
            HoboRow(
              title: '新通知横幅',
              subtitle: '应用在前台时从顶上弹一条，点开进通知中心',
              leading: const GlyphIcon(HoboGlyphs.info, size: 20),
              trailing: Switch(
                value: settings.notifyBanner,
                onChanged: settings.applyNotifyBanner,
              ),
            ),
            HoboRow(
              title: '自动检查',
              subtitle: settings.notifyInterval == NotifyInterval.off
                  ? '只在打开通知中心时拉取'
                  : settings.notifyInterval.label,
              leading: const GlyphIcon(HoboGlyphs.clock, size: 20),
              showChevron: true,
              onPressed: () => _pickNotifyInterval(context, settings),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _pickNotifyInterval(
    BuildContext context,
    Settings settings,
  ) async {
    await showHoboActionSheet(
      context,
      title: '自动检查通知',
      actions: [
        for (final interval in NotifyInterval.values)
          (
            interval == NotifyInterval.off ? '关闭（只在下拉时拉取）' : interval.label,
            () => settings.applyNotifyInterval(interval),
          ),
      ],
    );
  }
}
