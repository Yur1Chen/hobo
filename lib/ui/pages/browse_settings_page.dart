import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/settings_scaffold.dart';

/// 浏览：首页栏目与媒体偏好。
class BrowseSettingsPage extends StatefulWidget {
  const BrowseSettingsPage({super.key});

  @override
  State<BrowseSettingsPage> createState() => _BrowseSettingsPageState();
}

class _BrowseSettingsPageState extends State<BrowseSettingsPage> {
  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final repo = context.watch<Repo>();
    return SettingsCategoryPage(
      title: '浏览',
      children: [
        HoboSection(
          title: '首页与栏目',
          children: [
            HoboRow(
              title: '微博页栏目',
              subtitle: settings.visibleFeedTabs == null
                  ? '全部栏目'
                  : '已选 ${settings.visibleFeedTabs!.length} 个栏目',
              leading: const GlyphIcon(HoboGlyphs.list, size: 20),
              showChevron: true,
              onPressed: () => _pickFeedTabs(settings),
            ),
            HoboRow(
              title: '本地关注取数账号',
              subtitle: settings.localFollowUid.isEmpty
                  ? '跟随当前账号'
                  : _accountName(repo, settings.localFollowUid),
              leading: const GlyphIcon(HoboGlyphs.person, size: 20),
              showChevron: true,
              onPressed: () => _pickLocalFollowAccount(repo, settings),
            ),
            HoboRow(
              title: '附近城市',
              subtitle: settings.nearbyCustom
                  ? settings.nearbyPlaceName
                  : '跟随设备定位',
              leading: const GlyphIcon(HoboGlyphs.location, size: 20),
              showChevron: true,
              onPressed: () => openNearby(context),
            ),
            HoboRow(
              title: '热搜榜',
              subtitle: settings.hotBoards.isEmpty
                  ? '已隐藏'
                  : settings.hotBoards.map((b) => b.label).join('、'),
              leading: const GlyphIcon(HoboGlyphs.trending, size: 20),
              showChevron: true,
              onPressed: () => _pickHotBoards(settings),
            ),
          ],
        ),
        HoboSection(
          title: '图片与视频',
          children: [
            HoboRow(
              title: '看图默认画质',
              subtitle: settings.imageBrowseQuality.label,
              leading: const GlyphIcon(HoboGlyphs.image, size: 20),
              showChevron: true,
              onPressed: () => _pickImageQuality(settings),
            ),
            HoboRow(
              title: '视频倍速',
              subtitle: settings.videoSpeed == VideoSpeed.normal
                  ? '原速播放'
                  : '默认 ${settings.videoSpeed.label}',
              leading: const GlyphIcon(HoboGlyphs.play, size: 20),
              showChevron: true,
              onPressed: () => _pickVideoSpeed(settings),
            ),
          ],
        ),
      ],
    );
  }

  String _accountName(Repo repo, String uid) {
    for (final account in repo.store.accounts()) {
      if (account.uid == uid) {
        return account.name.isEmpty ? account.uid : account.name;
      }
    }
    return uid;
  }

  Future<void> _pickFeedTabs(Settings settings) async {
    final repo = context.read<Repo>();
    var groups = const <FollowGroup>[];
    try {
      groups = await repo.followGroups();
    } on Object {
      groups = const [];
    }
    if (!mounted) return;
    // 顺序和首页栏目条一致；「原创」还没有独立数据源，先不放进来。
    const order = [
      FeedTabItem.follow,
      FeedTabItem.recommend,
      FeedTabItem.circle,
      FeedTabItem.special,
      FeedTabItem.secret,
      FeedTabItem.local,
      FeedTabItem.favorites,
      FeedTabItem.nearby,
    ];
    final options = <FeedTabSelection>[
      for (final item in order) FeedTabSelection(item),
      for (final group in groups) FeedTabSelection(FeedTabItem.group, group),
    ];
    final saved = settings.visibleFeedTabs;
    final initial = saved ?? {for (final option in options) option.key};
    final picked = await showFloatingDialog<Set<String>>(
      context: context,
      child: _FeedTabsDialog(options: options, selected: initial),
    );
    if (picked == null || !mounted) return;
    // 本次没拉到的关注分组（接口失败）不要因为保存而从已选里消失。
    final known = {for (final option in options) option.key};
    final kept =
        saved?.where((key) => !known.contains(key)) ?? const <String>{};
    final keys = {...picked, ...kept};
    settings.applyVisibleFeedTabs(keys);
    if (!keys.contains(settings.feedTab.key)) {
      final fallback = options.firstWhere(
        (option) => keys.contains(option.key),
        orElse: () => options.first,
      );
      settings.applyFeedTab(fallback);
      settings.applyFeedTabKey(fallback.key);
    }
  }

  Future<void> _pickLocalFollowAccount(Repo repo, Settings settings) async {
    final accounts = repo.store.accounts();
    await showHoboActionSheet(
      context,
      title: '本地关注取数账号',
      actions: [
        ('跟随当前账号', () => settings.applyLocalFollowUid('')),
        for (final account in accounts)
          (
            account.name.isEmpty ? account.uid : account.name,
            () => settings.applyLocalFollowUid(account.uid),
          ),
      ],
    );
  }

  Future<void> _pickHotBoards(Settings settings) async {
    final selected = {...settings.hotBoards};
    await showFloatingDialog<void>(
      context: context,
      child: _HotBoardDialog(selected: selected, settings: settings),
    );
  }

  Future<void> _pickImageQuality(Settings settings) async {
    await showHoboActionSheet(
      context,
      title: '看图默认画质',
      actions: [
        for (final quality in ImageBrowseQuality.values)
          (quality.label, () => settings.applyImageBrowseQuality(quality)),
      ],
    );
  }

  Future<void> _pickVideoSpeed(Settings settings) async {
    await showHoboActionSheet(
      context,
      title: '视频倍速',
      actions: [
        for (final speed in VideoSpeed.values)
          (
            speed == VideoSpeed.normal ? '${speed.label}（原速）' : speed.label,
            () => settings.applyVideoSpeed(speed),
          ),
      ],
    );
  }
}

/// 热搜榜多选。
class _HotBoardDialog extends StatefulWidget {
  const _HotBoardDialog({required this.selected, required this.settings});

  final Set<HotBoard> selected;
  final Settings settings;

  @override
  State<_HotBoardDialog> createState() => _HotBoardDialogState();
}

class _HotBoardDialogState extends State<_HotBoardDialog> {
  late final Set<HotBoard> _selected = {...widget.selected};

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: '热搜榜',
      showRim: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('完成'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final board in HotBoard.values)
            HoboRow(
              title: board.label,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              trailing: Switch(
                value: _selected.contains(board),
                onChanged: (value) {
                  setState(() {
                    if (value) {
                      _selected.add(board);
                    } else {
                      _selected.remove(board);
                    }
                  });
                  widget.settings.applyHotBoards(_selected);
                },
              ),
            ),
          const SizedBox(height: 4),
          Text(
            '一个都不选时，发现页不显示热搜区块',
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(
                  fontSize: 11,
                  color: context.colorScheme.onSurfaceVariant,
                ),
          ),
        ],
      ),
    );
  }
}

/// 微博页栏目多选：勾选并保存后，首页才显示这些栏目。
class _FeedTabsDialog extends StatefulWidget {
  const _FeedTabsDialog({required this.options, required this.selected});

  final List<FeedTabSelection> options;
  final Set<String> selected;

  @override
  State<_FeedTabsDialog> createState() => _FeedTabsDialogState();
}

class _FeedTabsDialogState extends State<_FeedTabsDialog> {
  late final Set<String> _selected = {...widget.selected};
  bool _emptyHint = false;

  void _toggle(String key) {
    setState(() {
      if (!_selected.remove(key)) _selected.add(key);
      _emptyHint = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: '微博页栏目',
      showRim: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () {
            if (_selected.isEmpty) {
              setState(() => _emptyHint = true);
              return;
            }
            Navigator.of(context).pop(_selected);
          },
          child: const Text('保存'),
        ),
      ],
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.55,
          minWidth: 260,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final option in widget.options)
                HoboRow(
                  title: option.label,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  onPressed: () => _toggle(option.key),
                  trailing: Checkbox(
                    value: _selected.contains(option.key),
                    onChanged: (_) => _toggle(option.key),
                  ),
                ),
              if (_emptyHint)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '至少保留一个栏目',
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: context.colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
