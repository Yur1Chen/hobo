/// 评论正文的展示前处理：配图链接去重与 `//@` 评论引用链拆解。
///
/// 只派生展示结构，不修改 [Comment] 里的原始 `textHtml`，复制、缓存与通知中心
/// 仍拿到原文。
library;

import 'html_text.dart';
import 'links.dart';
import 'models.dart';
import 'repost_chain.dart';

/// 一条评论拆解后的展示内容。
class ParsedCommentContent {
  const ParsedCommentContent({
    required this.leadSegments,
    required this.quotedHops,
    required this.hasPics,
  });

  /// 当前评论者自己的正文；有配图时已剥离「查看图片」类链接。
  final List<WeiboSegment> leadSegments;

  /// 通过 `//@用户:` 引用的评论层，按正文中的先后顺序保留全部层（含空正文层）。
  final List<RepostHop> quotedHops;

  /// 当前评论是否带结构化配图（`Comment.pics` 非空）。
  final bool hasPics;

  bool get hasLead => leadSegments.isNotEmpty;

  bool get hasQuote => quotedHops.isNotEmpty;

  int get quoteCount => quotedHops.length;

  String get quoteSummary => quotedHopsSummary(quotedHops);
}

/// 楼中楼预览需要的最小信息：正文片段、纯文本 + 内容类型标记。
class CommentPreviewContent {
  const CommentPreviewContent({
    required this.segments,
    required this.hasPics,
    required this.quoteCount,
  });

  /// 当前回复者自己的正文片段（保留链接，供预览识别可点开的配图链接）。
  final List<WeiboSegment> segments;

  final bool hasPics;
  final int quoteCount;

  bool get hasQuote => quoteCount > 0;

  /// 纯文本形式（含链接文字），兼容只关心文本的调用方与测试。
  String get text => _segmentsPlainText(segments);
}

/// 楼中楼回复正文里的图片链接 → 单张配图。
///
/// 微博对图片回复常不给结构化 `pic`，只在正文里塞一条「评论配图 / 查看图片」
/// 链接：m.weibo.cn 的口径是 `sinaurl` 包着图片直链，桌面端口径是直链本身。
/// 仅当文案属于这类链接且解开后确实是图片直链时返回，普通链接不受影响。
bool _isCommentImageLinkLabel(String text) {
  final label = text.trim();
  return isViewImageLink(label) || label == '评论配图';
}

Pic? commentImageLinkPic(WeiboLinkSegment segment) {
  if (!_isCommentImageLinkLabel(segment.text)) return null;
  final raw = segment.url.trim();
  final resolved = normalizeMediaUrl(unwrapSinaUrl(raw) ?? raw);
  if (!isImageLink(resolved)) return null;
  return Pic(thumb: resolved, large: resolved);
}

/// 拆解一条评论的展示内容。
///
/// 复用 [parseRepostChain] 的 `//@` 拆层规则（已有按 HTML 的缓存）；当评论本身
/// 有配图时，只剥离当前评论者自己正文里的「查看图片 / 查看大图 / 查看原图 /
/// 评论配图」链接及其紧邻空白，被引用的评论内容保持原样。
ParsedCommentContent parseCommentContent(Comment comment) {
  final chain = parseRepostChain(comment.textHtml);
  final hasPics = comment.pics.isNotEmpty;
  final leadSegments = hasPics
      ? _stripViewImageLinks(chain.lead.segments)
      : chain.lead.segments;
  return ParsedCommentContent(
    leadSegments: leadSegments,
    quotedHops: chain.hops,
    hasPics: hasPics,
  );
}

/// 楼中楼预览内容：只取当前回复者自己的正文，不铺引用链。
CommentPreviewContent commentPreviewContent(Comment comment) {
  final parsed = parseCommentContent(comment);
  return CommentPreviewContent(
    segments: List<WeiboSegment>.unmodifiable(
      _normalizePreviewSegments(parsed.leadSegments),
    ),
    hasPics: parsed.hasPics,
    quoteCount: parsed.quotedHops.length,
  );
}

/// 引用层作者显示名：兼容接口返回的昵称是否自带 `@`。
String hopAuthorLabel(RepostHop hop) {
  final raw = (hop.author ?? '').trim();
  if (raw.isEmpty) return '';
  return raw.startsWith('@') ? raw : '@$raw';
}

/// 引用链折叠摘要：「引用 @A 的评论」/「引用 @A 等 N 条评论」。
String quotedHopsSummary(List<RepostHop> hops) {
  if (hops.isEmpty) return '';
  final first = hopAuthorLabel(hops.first);
  if (first.isEmpty) {
    return hops.length == 1 ? '引用 1 条评论' : '引用 ${hops.length} 条评论';
  }
  return hops.length == 1 ? '引用 $first 的评论' : '引用 $first 等 ${hops.length} 条评论';
}

/// 剥离正文里的「查看图片」类链接，并裁掉它紧邻的空白与整个正文首尾空白。
///
/// 没有命中时直接返回原列表，保持与上游解析缓存相同的对象身份。
List<WeiboSegment> _stripViewImageLinks(List<WeiboSegment> segments) {
  final out = <WeiboSegment>[];
  var removed = false;
  var trimNextLeading = false;
  for (final segment in segments) {
    if (segment is WeiboLinkSegment &&
        _isCommentImageLinkLabel(segment.text)) {
      removed = true;
      if (out.isNotEmpty && out.last is WeiboTextSegment) {
        final trimmed = (out.last as WeiboTextSegment).text.trimRight();
        if (trimmed.isEmpty) {
          out.removeLast();
        } else {
          out[out.length - 1] = WeiboTextSegment(trimmed);
        }
      }
      trimNextLeading = true;
      continue;
    }
    if (segment is WeiboTextSegment) {
      var text = segment.text;
      if (trimNextLeading) {
        text = text.trimLeft();
        if (text.isEmpty) continue;
        trimNextLeading = false;
      }
      if (text.isEmpty) continue;
      out.add(WeiboTextSegment(text));
    } else {
      trimNextLeading = false;
      out.add(segment);
    }
  }
  if (!removed) return segments;
  return List<WeiboSegment>.unmodifiable(_trimSegmentEdges(out));
}

/// 预览片段与纯文本保持同一套空白规则：行尾空白与 3 个以上连续换行会被收敛，
/// 避免多 `<br>` 把 3 行预览占满、把后文和配图胶囊挤掉；同时裁掉首尾空白。
List<WeiboSegment> _normalizePreviewSegments(List<WeiboSegment> segments) {
  // 先合并相邻文本段：空锚点/无 alt 图片会切出多段文本，跨段连续换行
  // 不合并就逃过折叠，和 `preview.text` 不一致。
  final merged = <WeiboSegment>[];
  for (final segment in segments) {
    if (segment is WeiboTextSegment) {
      if (merged.isNotEmpty && merged.last is WeiboTextSegment) {
        final previous = merged.removeLast() as WeiboTextSegment;
        merged.add(WeiboTextSegment(previous.text + segment.text));
      } else {
        merged.add(segment);
      }
    } else {
      merged.add(segment);
    }
  }
  final out = <WeiboSegment>[];
  for (final segment in merged) {
    if (segment is WeiboTextSegment) {
      final text = segment.text
          .replaceAll(RegExp(r'[ \t]+\n'), '\n')
          .replaceAll(RegExp(r'\n{3,}'), '\n\n');
      if (text.isEmpty) continue;
      out.add(WeiboTextSegment(text));
    } else {
      out.add(segment);
    }
  }
  return _trimSegmentEdges(out);
}

List<WeiboSegment> _trimSegmentEdges(List<WeiboSegment> segments) {
  final out = List<WeiboSegment>.of(segments);
  while (out.isNotEmpty && out.first is WeiboTextSegment) {
    final trimmed = (out.first as WeiboTextSegment).text.trimLeft();
    if (trimmed.isEmpty) {
      out.removeAt(0);
    } else {
      out[0] = WeiboTextSegment(trimmed);
      break;
    }
  }
  while (out.isNotEmpty && out.last is WeiboTextSegment) {
    final trimmed = (out.last as WeiboTextSegment).text.trimRight();
    if (trimmed.isEmpty) {
      out.removeLast();
    } else {
      out[out.length - 1] = WeiboTextSegment(trimmed);
      break;
    }
  }
  return out;
}

String _segmentsPlainText(List<WeiboSegment> segments) {
  final buffer = StringBuffer();
  for (final segment in segments) {
    switch (segment) {
      case WeiboTextSegment(:final text):
        buffer.write(text);
      case WeiboLinkSegment(:final text):
        buffer.write(text);
      case WeiboEmojiSegment(:final alt):
        buffer.write(alt);
    }
  }
  return buffer
      .toString()
      .replaceAll(RegExp(r'[ \t]+\n'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}
