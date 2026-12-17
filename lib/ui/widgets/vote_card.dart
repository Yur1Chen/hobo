import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/models.dart';

/// 详情页内联投票卡片：标题、创建者、选项与参与/截止信息。
///
/// 数据来自网页版详情的 `page_info.card_info.vote_object`；点击卡片或任一选项
/// 由外部打开投票页完成投票、取消与查看比例。
class VoteCard extends StatefulWidget {
  const VoteCard({super.key, required this.vote, this.onOpen, this.clock});

  final VoteInfo vote;
  final VoidCallback? onOpen;

  /// 测试可注入当前时间；默认取系统时间。
  final DateTime Function()? clock;

  @override
  State<VoteCard> createState() => _VoteCardState();
}

class _VoteCardState extends State<VoteCard> with WidgetsBindingObserver {
  Timer? _tick;

  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleTick();
  }

  @override
  void didUpdateWidget(covariant VoteCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.vote.expireAt != widget.vote.expireAt ||
        oldWidget.vote.status != widget.vote.status ||
        oldWidget.clock != widget.clock) {
      _scheduleTick();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _scheduleTick();
      setState(() {});
    }
  }

  /// 在「还有 N 天/小时/分钟」变化点与截止时刻各重建一次，页面停留不显旧时间。
  void _scheduleTick() {
    _tick?.cancel();
    _tick = null;
    final vote = widget.vote;
    final end = vote.expireAt;
    if (end == null || vote.status == 0) return;
    final remaining = end.difference(_now());
    if (remaining <= Duration.zero) return;
    Duration delay;
    if (remaining.inDays >= 1) {
      final partial = remaining - Duration(days: remaining.inDays);
      delay = partial > Duration.zero ? partial : const Duration(seconds: 1);
    } else if (remaining.inHours >= 1) {
      final partial = remaining - Duration(hours: remaining.inHours);
      delay = partial > Duration.zero ? partial : const Duration(seconds: 1);
    } else if (remaining.inMinutes >= 1) {
      final partial = remaining - Duration(minutes: remaining.inMinutes);
      delay = partial > Duration.zero ? partial : const Duration(seconds: 1);
    } else {
      delay = remaining;
    }
    _tick = Timer(delay + const Duration(milliseconds: 50), () {
      if (!mounted) return;
      setState(() {});
      _scheduleTick();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vote = widget.vote;
    final scheme = context.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final author = vote.author?.name.trim() ?? '';
    final current = _now();
    final deadline = vote.remainingLabelAt(current);
    final showResult = vote.hasVoted || vote.isExpiredAt(current);
    final metaStyle = AppTextStyle.caption1.of(context).copyWith(
      fontSize: 12,
      color: scheme.onSurfaceVariant,
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onOpen,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
        decoration: ShapeDecoration(
          color: scheme.surfaceContainerHighest.withValues(
            alpha: dark ? 0.32 : 0.5,
          ),
          shape: AppShape.all(AppCorner.md),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              vote.title,
              style: AppTextStyle.subheadline.of(context).copyWith(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                height: 1.4,
                color: scheme.onSurface,
              ),
            ),
            if (author.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '@$author 创建',
                style: AppTextStyle.caption1.of(context).copyWith(
                  fontSize: 12.5,
                  color: scheme.primary.withValues(alpha: 0.84),
                ),
              ),
            ],
            const SizedBox(height: 12),
            for (var i = 0; i < vote.options.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _VoteOptionButton(
                option: vote.options[i],
                showResult: showResult,
                onTap: widget.onOpen,
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Text('${vote.partNum}人参与', style: metaStyle),
                const Spacer(),
                if (deadline.isNotEmpty) Text(deadline, style: metaStyle),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _VoteOptionButton extends StatelessWidget {
  const _VoteOptionButton({
    required this.option,
    required this.showResult,
    this.onTap,
  });

  final VoteOption option;
  final bool showResult;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final labelStyle = AppTextStyle.subheadline.of(context).copyWith(
      fontSize: 15,
      height: 1.3,
      fontWeight: FontWeight.w500,
      color: scheme.primary,
    );
    final content = showResult
        ? Row(
            children: [
              Expanded(
                child: Text(
                  option.title,
                  textAlign: TextAlign.center,
                  style: labelStyle,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${option.ratioLabel} · ${option.partNum}',
                style: AppTextStyle.caption1.of(context).copyWith(
                  fontSize: 11,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          )
        : Text(option.title, textAlign: TextAlign.center, style: labelStyle);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 40),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: ShapeDecoration(
          color: dark ? scheme.surfaceContainerLow : scheme.surface,
          shape: AppShape.all(AppCorner.sm).copyWith(
            side: BorderSide(
              color: scheme.outlineVariant.withValues(
                alpha: dark ? 0.5 : 0.8,
              ),
            ),
          ),
        ),
        child: content,
      ),
    );
  }
}
