import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/app_version.dart';
import '../../data/models.dart';
import '../../data/notice_center.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/remote_image.dart';

/// 设置首页：账号卡片 + 分类入口。具体设置项分别在各分类页里。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<Repo>();
    final session = repo.session;
    final center = context.watch<NoticeCenter>();
    final unread = center.unreadCount;
    return HoboPage(
      title: '设置',
      leading: const HoboBackButton(),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          0,
          pageTopInset(context),
          0,
          pageBottomInset(context),
        ),
        children: [
          _AccountCard(
            session: session,
            onLogin: () => openLogin(context),
            onAccounts: () => openAccounts(context),
            onProfile: session == null
                ? null
                : () => openUserById(context, session.uid),
          ),
          HoboSection(
            title: '偏好',
            children: [
              HoboRow(
                title: '外观',
                subtitle: '主题、字体、颜色与图标',
                leading: const GlyphIcon(HoboGlyphs.palette, size: 20),
                showChevron: true,
                onPressed: () => openAppearanceSettings(context),
              ),
              HoboRow(
                title: '浏览',
                subtitle: '栏目、附近城市与媒体偏好',
                leading: const GlyphIcon(HoboGlyphs.list, size: 20),
                showChevron: true,
                onPressed: () => openBrowseSettings(context),
              ),
              HoboRow(
                title: '互动',
                subtitle: '点赞确认、底栏头像与切号',
                leading: const GlyphIcon(HoboGlyphs.like, size: 20),
                showChevron: true,
                onPressed: () => openInteractionSettings(context),
              ),
              HoboRow(
                title: '通知',
                subtitle: unread > 0 ? '$unread 条未读' : '评论、点赞与提醒方式',
                leading: const GlyphIcon(HoboGlyphs.messages, size: 20),
                showChevron: true,
                onPressed: () => openNotificationSettings(context),
              ),
              HoboRow(
                title: '数据',
                subtitle: '缓存与浏览历史',
                leading: const GlyphIcon(HoboGlyphs.delete, size: 20),
                showChevron: true,
                onPressed: () => openDataSettings(context),
              ),
              HoboRow(
                title: '关于 Mambo',
                subtitle: '版本 ${AppVersion.displayVersion}',
                leading: const GlyphIcon(HoboGlyphs.info, size: 20),
                showChevron: true,
                onPressed: () => openAbout(context),
              ),
            ],
          ),
          if (session != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: HoboCard(
                onPressed: () => _logout(context, repo),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    GlyphIcon(
                      HoboGlyphs.logout,
                      size: 18,
                      color: context.colorScheme.error,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '退出登录',
                      style: AppTextStyle.body
                          .of(context)
                          .copyWith(color: context.colorScheme.error),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _logout(BuildContext context, Repo repo) async {
    final ok = await showHoboConfirm(
      context,
      title: '退出登录？',
      message: '收藏、草稿与浏览历史会保留',
      destructive: true,
      confirmText: '退出',
    );
    if (ok != true) return;
    await repo.logout();
    if (!context.mounted) return;
    context.read<Settings>().applyLocalMode(true);
    await repo.enterLocalMode();
    if (context.mounted) showHoboToast(context, '已退出登录');
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.session,
    required this.onLogin,
    required this.onAccounts,
    this.onProfile,
  });

  final Session? session;
  final VoidCallback onLogin;
  final VoidCallback onAccounts;
  final VoidCallback? onProfile;

  @override
  Widget build(BuildContext context) {
    final account = _findAccount(context, session?.uid);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: HoboCard(
        onPressed: session == null ? onLogin : onAccounts,
        child: Row(
          children: [
            Avatar(url: account?.avatar ?? '', size: 48),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    session == null
                        ? '未登录'
                        : (account?.name.isNotEmpty == true
                              ? account!.name
                              : session!.uid),
                    style: AppTextStyle.headline
                        .of(context)
                        .copyWith(
                          fontSize: 17,
                          color: context.colorScheme.onSurface,
                        ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    session == null
                        ? '登录后可以关注、评论、发布'
                        : (session!.loggedIn ? '网页登录态' : '登录已过期'),
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(
                          fontSize: 12,
                          color: context.colorScheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
            if (session == null)
              const GlyphIcon(Glyphs.chevronForward, size: 18)
            else
              GestureDetector(
                onTap: onProfile,
                child: Text(
                  '主页',
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(
                        fontSize: 13,
                        color: context.colorScheme.primary,
                      ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static Account? _findAccount(BuildContext context, String? uid) {
    if (uid == null || uid.isEmpty) return null;
    for (final account in context.read<Repo>().store.accounts()) {
      if (account.uid == uid) return account;
    }
    return null;
  }
}
