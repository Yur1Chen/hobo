/// 微博多层转发链结构化拆解与边界态判定。
///
/// 微博接口将所有中间转发人的评论用 `//@昵称:` 拼进当前微博的 `textHtml`，
/// 仅把最底层的源微博单独放在 `status.retweeted`。本模块直接基于
/// `parseWeiboHtml` 产出的 `List<WeiboSegment>` 拆链，完整保留可点击链接与内联表情。
library;

import 'dart:collection';

import 'html_text.dart';
import 'models.dart';

/// 正文与转发链里「查看图片」这类链接文案。
const viewImageLabels = {'查看图片', '查看大图', '查看原图'};

bool isViewImageLink(String text) => viewImageLabels.contains(text.trim());

/// 转发链中的单层发言节点。
class RepostHop {
  const RepostHop({
    this.author,
    this.authorUrl,
    required this.segments,
  });

  /// 发言人昵称（如 `@张三`）；为 null 表示当前微博作者本人。
  final String? author;

  /// 发言人主页链接（如 `/n/张三`）。
  final String? authorUrl;

  /// 该层发言的富文本片段（保留链接与表情）。
  final List<WeiboSegment> segments;

  /// 该层包含的「查看图片」链接数量（用于折叠按钮透出含图提示）。
  int get inlineImageCount => segments
      .whereType<WeiboLinkSegment>()
      .where((s) => isViewImageLink(s.text))
      .length;

  /// 是否为无实际内容的纯转发噪音。
  ///
  /// 包含任意链接（尤其是「查看图片」）或表情的节点一律视为有效内容，绝不误杀。
  bool get isNoise {
    final hasRich = segments.any(
      (s) => s is WeiboLinkSegment || s is WeiboEmojiSegment,
    );
    if (hasRich) return false;
    final plain = segments
        .whereType<WeiboTextSegment>()
        .map((s) => s.text)
        .join()
        .trim();
    if (plain.isEmpty) return true;
    final lower = plain.toLowerCase();
    return plain == '转发微博' ||
        plain == '快转微博' ||
        plain == '转发' ||
        lower == 'repost' ||
        lower == 'repost weibo';
  }
}

/// 拆解后的完整转发链视图模型。
class ParsedRepostChain {
  const ParsedRepostChain({
    required this.lead,
    required this.hops,
    required this.effectiveHops,
    required this.noiseHops,
  });

  /// 当前博主自己的发言（第一段）。
  final RepostHop lead;

  /// 所有中间转发节点（不含当前博主本人，按时间倒序排列）。
  final List<RepostHop> hops;

  /// 过滤掉纯转发噪音后的有效中间节点。
  final List<RepostHop> effectiveHops;

  /// 被自动折叠的纯转发噪音节点。
  final List<RepostHop> noiseHops;

  /// 当前博主是否未写正文（纯转发）。
  bool get isLeadSilent => lead.isNoise;

  /// 整条转发链（当前博主 + 所有中间节点）是否均无实际评论。
  bool get isAllSilent => lead.isNoise && effectiveHops.isEmpty;

  /// 除默认展示的前 [visibleCount] 条有效节点外，其余隐藏节点的总数（含噪音）。
  int hiddenTotalCount(int visibleCount) {
    final hiddenEffective = effectiveHops.length > visibleCount
        ? effectiveHops.length - visibleCount
        : 0;
    return hiddenEffective + noiseHops.length;
  }

  /// 隐藏的有效节点里总共夹带了多少张「查看图片」。
  int hiddenImageCount(int visibleCount) {
    if (effectiveHops.length <= visibleCount) return 0;
    var count = 0;
    for (final hop in effectiveHops.skip(visibleCount)) {
      count += hop.inlineImageCount;
    }
    return count;
  }
}

final _leadingColon = RegExp(r'^\s*[:：]\s*');

const _repostChainCacheCapacity = 256;
final LinkedHashMap<String, ParsedRepostChain> _repostChainCache =
    LinkedHashMap<String, ParsedRepostChain>();

/// 将微博正文 HTML 直接拆解为 [ParsedRepostChain]（带 LRU 缓存，避免列表滚动反复拆链）。
ParsedRepostChain parseRepostChain(String html) {
  final cached = _repostChainCache.remove(html);
  if (cached != null) {
    _repostChainCache[html] = cached;
    return cached;
  }
  final parsed = splitRepostChain(parseWeiboHtml(html));
  _repostChainCache[html] = parsed;
  if (_repostChainCache.length > _repostChainCacheCapacity) {
    _repostChainCache.remove(_repostChainCache.keys.first);
  }
  return parsed;
}

/// 将 `parseWeiboHtml` 产出的片段列表按 `//@昵称:` 边界拆分为多层节点。
ParsedRepostChain splitRepostChain(List<WeiboSegment> segments) {
  if (segments.isEmpty) {
    const empty = RepostHop(segments: []);
    return const ParsedRepostChain(
      lead: empty,
      hops: [],
      effectiveHops: [],
      noiseHops: [],
    );
  }

  final allHops = <RepostHop>[];
  var current = <WeiboSegment>[];
  String? currentAuthor;
  String? currentUrl;

  void commit() {
    allHops.add(
      RepostHop(
        author: currentAuthor,
        authorUrl: currentUrl,
        segments: List.unmodifiable(_trimEdgeWhitespace(current)),
      ),
    );
    current = <WeiboSegment>[];
  }

  final work = List<WeiboSegment>.of(segments);
  for (var i = 0; i < work.length; i++) {
    final seg = work[i];
    if (seg is WeiboTextSegment && seg.text.contains('//')) {
      final nextIsMention = i + 1 < work.length &&
          work[i + 1] is WeiboLinkSegment &&
          (work[i + 1] as WeiboLinkSegment).text.startsWith('@');
      if (nextIsMention) {
        final slashIndex = seg.text.lastIndexOf('//');
        final trailing = seg.text.substring(slashIndex + 2);
        if (trailing.trim().isEmpty) {
          final before = seg.text.substring(0, slashIndex).trimRight();
          if (before.isNotEmpty) {
            current.add(WeiboTextSegment(before));
          }
          commit();

          final mention = work[++i] as WeiboLinkSegment;
          currentAuthor = mention.text;
          currentUrl = mention.url;

          // 只去掉冒号，保留正文中可能存在的下一段 `//` 边界，
          // 让下一轮循环继续把它拆成新的 hop（否则多层转发会全被吞进当前层）。
          if (i + 1 < work.length && work[i + 1] is WeiboTextSegment) {
            final nextText = (work[i + 1] as WeiboTextSegment).text;
            final stripped = nextText.replaceFirst(_leadingColon, '');
            if (stripped != nextText) {
              work[i + 1] = WeiboTextSegment(stripped);
            }
          }
          continue;
        }
      }
    }
    if (seg is WeiboTextSegment && seg.text.isEmpty) continue;
    current.add(seg);
  }
  commit();

  final lead = allHops.first;
  final rest = allHops.length > 1
      ? List<RepostHop>.unmodifiable(allHops.sublist(1))
      : const <RepostHop>[];
  final effective = <RepostHop>[];
  final noise = <RepostHop>[];
  for (final hop in rest) {
    if (hop.isNoise) {
      noise.add(hop);
    } else {
      effective.add(hop);
    }
  }

  return ParsedRepostChain(
    lead: lead,
    hops: rest,
    effectiveHops: List.unmodifiable(effective),
    noiseHops: List.unmodifiable(noise),
  );
}

List<WeiboSegment> _trimEdgeWhitespace(List<WeiboSegment> items) {
  if (items.isEmpty) return items;
  final out = List<WeiboSegment>.from(items);
  while (out.isNotEmpty && out.first is WeiboTextSegment) {
    final t = (out.first as WeiboTextSegment).text.trimLeft();
    if (t.isEmpty) {
      out.removeAt(0);
    } else {
      out[0] = WeiboTextSegment(t);
      break;
    }
  }
  while (out.isNotEmpty && out.last is WeiboTextSegment) {
    final t = (out.last as WeiboTextSegment).text.trimRight();
    if (t.isEmpty) {
      out.removeLast();
    } else {
      out[out.length - 1] = WeiboTextSegment(t);
      break;
    }
  }
  return out;
}

/// 判定被引用的源微博是否已删除、被屏蔽或不可见。
bool isUnavailableRetweet(Status status) {
  final noAuthor = status.user == null || status.user!.name.trim().isEmpty;
  if (noAuthor && status.media.isEmpty) return true;
  if (status.media.isNotEmpty) return false;
  final plain = stripHtml(status.textHtml);
  return plain.startsWith('抱歉，此微博已被作者删除') ||
      plain.startsWith('由于作者设置') ||
      plain.startsWith('该微博因被投诉') ||
      plain.startsWith('抱歉，作者已设置') ||
      plain.startsWith('此微博已被删除');
}

/// 不可见原博的单行友好提示文案。
String unavailableRetweetLabel(Status status) {
  final plain = stripHtml(status.textHtml).trim();
  if (plain.isNotEmpty && plain.length <= 36) return plain;
  return '原微博已被作者删除或设为不可见';
}
