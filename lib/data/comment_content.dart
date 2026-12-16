/// 评论正文的展示前处理：配图链接去重与 `//@` 评论引用链拆解。
///
/// 只派生展示结构，不修改 [Comment] 里的原始 `textHtml`，复制、缓存与通知中心
/// 仍拿到原文。
library;

import 'html_text.dart';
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

/// 楼中楼预览需要的最小信息：纯文本正文 + 内容类型标记。
class CommentPreviewContent {
  const CommentPreviewContent({
    required this.text,
    required this.hasPics,
    required this.quoteCount,
  });

  final String text;
  final bool hasPics;
  final int quoteCount;

  bool get hasQuote => quoteCount > 0;
}

/// 拆解一条评论的展示内容。
///
/// 复用 [parseRepostChain] 的 `//@` 拆层规则（已有按 HTML 的缓存）；当评论本身
/// 有配图时，只剥离当前评论者自己正文里的「查看图片 / 查看大图 / 查看原图」
/// 链接及其紧邻空白，被引用的评论内容保持原样。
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
    text: _segmentsPlainText(parsed.leadSegments),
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
    if (segment is WeiboLinkSegment && isViewImageLink(segment.text)) {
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
