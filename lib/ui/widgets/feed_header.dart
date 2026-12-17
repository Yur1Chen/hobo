import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/settings.dart';
import 'common.dart';
import 'glyphs.dart';

/// 首页单行顶栏：左侧菜单 + 当前栏目下拉，右侧发微博。
class FeedHeader extends StatelessWidget {
  const FeedHeader({
    super.key,
    required this.topPadding,
    required this.tabs,
    required this.selected,
    required this.onSelectTab,
    required this.onCompose,
    required this.onMenu,
  });

  /// 顶栏内容高度（不含状态栏安全区），与全站页面顶栏共用同一高度。
  static const double height = pageToolbarHeight;

  final double topPadding;
  final List<FeedTabSelection> tabs;
  final FeedTabSelection selected;
  final ValueChanged<FeedTabSelection> onSelectTab;
  final VoidCallback onCompose;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final neutralFill = SurfaceLevel.inset.colorOf(scheme);
    return HoboBlurBar(
      child: Padding(
        padding: EdgeInsets.only(top: topPadding),
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                _HeaderPill(
                  key: const ValueKey('feed-menu-button'),
                  tooltip: '更多',
                  fill: neutralFill,
                  foreground: scheme.onSurface,
                  onPressed: onMenu,
                  child: const GlyphIcon(HoboGlyphs.menu, size: 20),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FeedTabPill(
                      key: const ValueKey('feed-tab-button'),
                      tabs: tabs,
                      selected: selected,
                      onSelected: onSelectTab,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _HeaderPill(
                  key: const ValueKey('feed-compose-button'),
                  tooltip: '发微博',
                  fill: scheme.primary,
                  foreground: scheme.onPrimary,
                  onPressed: onCompose,
                  width: 44,
                  child: const GlyphIcon(HoboGlyphs.add, size: 20, fill: 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HeaderPill extends StatelessWidget {
  const _HeaderPill({
    super.key,
    required this.tooltip,
    required this.child,
    required this.fill,
    required this.foreground,
    required this.onPressed,
    this.width = 40,
  });

  final String tooltip;
  final Widget child;
  final Color fill;
  final Color foreground;
  final VoidCallback onPressed;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: PressSurface(
          fill: fill,
          shape: AppShape.full,
          pressScale: 0.94,
          padding: EdgeInsets.zero,
          minimum: BoxConstraints.tightFor(width: width, height: 36),
          tapTarget: Size(width, 44),
          onPressed: onPressed,
          child: Center(
            child: IconTheme.merge(
              data: IconThemeData(color: foreground),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// 当前栏目胶囊：点开后在正下方弹出栏目下拉。
class FeedTabPill extends StatefulWidget {
  const FeedTabPill({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelected,
  });

  final List<FeedTabSelection> tabs;
  final FeedTabSelection selected;
  final ValueChanged<FeedTabSelection> onSelected;

  @override
  State<FeedTabPill> createState() => _FeedTabPillState();
}

class _FeedTabPillState extends State<FeedTabPill> {
  final GlobalKey _anchorKey = GlobalKey();

  Future<void> _openMenu() async {
    final box = _anchorKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !mounted) return;
    final overlay = Navigator.of(context).overlay?.context.findRenderObject();
    if (overlay is! RenderBox) return;
    final anchor = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    final picked = await Navigator.of(context).push<FeedTabSelection>(
      _FeedTabMenuRoute(
        anchor: anchor,
        tabs: widget.tabs,
        selectedKey: widget.selected.key,
      ),
    );
    if (!mounted || picked == null) return;
    widget.onSelected(picked);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Semantics(
      button: true,
      label: '切换栏目：${widget.selected.label}',
      child: Tooltip(
        message: '切换栏目',
        child: PressSurface(
          key: _anchorKey,
          fill: SurfaceLevel.inset.colorOf(scheme),
          shape: AppShape.full,
          pressScale: 0.96,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          minimum: const BoxConstraints(minHeight: 36),
          tapTarget: const Size(0, 44),
          onPressed: _openMenu,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  widget.selected.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.subheadline.of(context).copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              GlyphIcon(
                Glyphs.chevronDown,
                size: 14,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeedTabMenuRoute extends PopupRoute<FeedTabSelection> {
  _FeedTabMenuRoute({
    required this.anchor,
    required this.tabs,
    required this.selectedKey,
  });

  final Rect anchor;
  final List<FeedTabSelection> tabs;
  final String selectedKey;

  @override
  Color? get barrierColor => const Color(0x14000000);

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => '关闭栏目菜单';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 160);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 120);

  Animation<double>? _curveParent;
  CurvedAnimation? _curve;

  CurvedAnimation _curveFor(Animation<double> animation) {
    if (_curve == null || _curveParent != animation) {
      _curve?.dispose();
      _curveParent = animation;
      _curve = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
    }
    return _curve!;
  }

  @override
  void dispose() {
    _curve?.dispose();
    super.dispose();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _FeedTabMenu(
      anchor: anchor,
      tabs: tabs,
      selectedKey: selectedKey,
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = _curveFor(animation);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, -0.04),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}

class _FeedTabMenu extends StatelessWidget {
  const _FeedTabMenu({
    required this.anchor,
    required this.tabs,
    required this.selectedKey,
  });

  final Rect anchor;
  final List<FeedTabSelection> tabs;
  final String selectedKey;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final padding = MediaQuery.paddingOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(252.0, constraints.maxWidth - 32);
        final maxLeft = math.max(16.0, constraints.maxWidth - width - 16.0);
        final left = anchor.left.clamp(16.0, maxLeft).toDouble();
        final top = anchor.bottom + 4;
        final maxHeight = math.max(
          96.0,
          math.min(
            constraints.maxHeight * 0.55,
            constraints.maxHeight - top - padding.bottom - 16,
          ),
        );
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: width,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight),
                child: Surface(
                  color: SurfaceLevel.floatingOf(scheme).colorOf(scheme),
                  shape: AppShape.all(AppCorner.lg).copyWith(
                    side: BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.35),
                    ),
                  ),
                  elevation: 10,
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final tab in tabs)
                            _TabMenuRow(
                              key: ValueKey('feed-tab-option-${tab.key}'),
                              tab: tab,
                              selected: tab.key == selectedKey,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _TabMenuRow extends StatelessWidget {
  const _TabMenuRow({
    super.key,
    required this.tab,
    required this.selected,
  });

  final FeedTabSelection tab;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: PressSurface(
        fill: selected
            ? scheme.primaryContainer.withValues(alpha: 0.55)
            : const Color(0x00000000),
        shape: AppShape.all(AppCorner.md),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        minimum: const BoxConstraints(minHeight: 42),
        onPressed: () => Navigator.of(context).pop(tab),
        child: Row(
          children: [
            Expanded(
              child: Text(
                tab.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.body.of(context).copyWith(
                  fontSize: 14.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected
                      ? scheme.onPrimaryContainer
                      : scheme.onSurface,
                ),
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 8),
              GlyphIcon(
                HoboGlyphs.check,
                size: 16,
                color: scheme.primary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 左侧边栏里的入口。
enum FeedSidebarAction { superTopic, history, favorites, drafts, settings }

/// 弹出首页左侧边栏；返回用户选中的入口，取消返回 null。
Future<FeedSidebarAction?> showFeedSidebar(BuildContext context) {
  return Navigator.of(context).push<FeedSidebarAction>(
    _FeedSidebarRoute(context.colorScheme.modalScrim),
  );
}

class _FeedSidebarRoute extends PopupRoute<FeedSidebarAction> {
  _FeedSidebarRoute(this._barrierColor);

  final Color _barrierColor;

  @override
  Color? get barrierColor => _barrierColor;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => '关闭侧边栏';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 240);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 180);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _FeedSidebarPage(animation: animation);
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

class _FeedSidebarPage extends StatefulWidget {
  const _FeedSidebarPage({required this.animation});

  final Animation<double> animation;

  @override
  State<_FeedSidebarPage> createState() => _FeedSidebarPageState();
}

class _FeedSidebarPageState extends State<_FeedSidebarPage> {
  late CurvedAnimation _curved;

  @override
  void initState() {
    super.initState();
    _curved = _makeCurve(widget.animation);
  }

  CurvedAnimation _makeCurve(Animation<double> animation) => CurvedAnimation(
    parent: animation,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void didUpdateWidget(covariant _FeedSidebarPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      _curved.dispose();
      _curved = _makeCurve(widget.animation);
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final curved = _curved;
    final padding = MediaQuery.paddingOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(constraints.maxWidth * 0.78, 320.0);
        return AnimatedBuilder(
          animation: curved,
          builder: (context, child) {
            final value = curved.value.clamp(0.0, 1.0);
            return Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: width,
                  child: Transform.translate(
                    offset: Offset(-width * (1 - value), 0),
                    child: child,
                  ),
                ),
              ],
            );
          },
          child: Semantics(
            scopesRoute: true,
            namesRoute: true,
            explicitChildNodes: true,
            label: '更多',
            child: Surface(
              color: SurfaceLevel.page.colorOf(scheme),
              shape: AppShape.of(
                BorderRadius.horizontal(
                  right: Radius.circular(AppCorner.xl),
                ),
              ).copyWith(
                side: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
              elevation: 12,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  12,
                  padding.top + 16,
                  12,
                  padding.bottom + 16,
                ),
                children: [
                  _SidebarRow(
                    key: const ValueKey('feed-sidebar-supertopic'),
                    icon: HoboGlyphs.superTopic,
                    label: '超话',
                    onTap: () => Navigator.of(
                      context,
                    ).pop(FeedSidebarAction.superTopic),
                  ),
                  _SidebarRow(
                    key: const ValueKey('feed-sidebar-history'),
                    icon: HoboGlyphs.clock,
                    label: '浏览历史',
                    onTap: () =>
                        Navigator.of(context).pop(FeedSidebarAction.history),
                  ),
                  _SidebarRow(
                    key: const ValueKey('feed-sidebar-favorites'),
                    icon: HoboGlyphs.star,
                    label: '收藏',
                    onTap: () => Navigator.of(
                      context,
                    ).pop(FeedSidebarAction.favorites),
                  ),
                  _SidebarRow(
                    key: const ValueKey('feed-sidebar-drafts'),
                    icon: HoboGlyphs.edit,
                    label: '草稿箱',
                    onTap: () =>
                        Navigator.of(context).pop(FeedSidebarAction.drafts),
                  ),
                  _SidebarRow(
                    key: const ValueKey('feed-sidebar-settings'),
                    icon: HoboGlyphs.wrench,
                    label: '设置',
                    onTap: () =>
                        Navigator.of(context).pop(FeedSidebarAction.settings),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SidebarRow extends StatelessWidget {
  const _SidebarRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final Glyph icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return PressSurface(
      fill: const Color(0x00000000),
      shape: AppShape.all(AppCorner.md),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      onPressed: onTap,
      child: Row(
        children: [
          GlyphIcon(icon, size: 22, color: scheme.onSurfaceVariant),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              label,
              style: AppTextStyle.body.of(context).copyWith(
                fontSize: 15.5,
                fontWeight: FontWeight.w500,
                color: scheme.onSurface,
              ),
            ),
          ),
          GlyphIcon(
            Glyphs.chevronForward,
            size: 18,
            color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
          ),
        ],
      ),
    );
  }
}
