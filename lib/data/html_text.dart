/// 微博正文是 HTML：`<a href>` 是链接，`<img alt="[可爱]">` 是表情，其余标签只影响排版。
/// 这里把它拆成「文本 / 链接 / 表情」三种片段，供纯文本摘要与富文本渲染共用。
library;

import 'dart:collection';

sealed class WeiboSegment {
  const WeiboSegment();
}

class WeiboTextSegment extends WeiboSegment {
  const WeiboTextSegment(this.text);

  final String text;
}

class WeiboLinkSegment extends WeiboSegment {
  const WeiboLinkSegment({required this.text, required this.url});

  final String text;
  final String url;
}

class WeiboEmojiSegment extends WeiboSegment {
  const WeiboEmojiSegment({required this.alt, required this.url});

  final String alt;
  final String url;
}

final _token = RegExp(
  r'''<a\b([^>]*)>([\s\S]*?)</a>|<img\b([^>]*)>|</?([a-zA-Z][\w-]*)\b[^>]*>''',
  caseSensitive: false,
);
final _tag = RegExp(r'<[^>]*>');
// 微博真实接口里的 `<a href='/n/昵称'>`、`<img src='...'>` 大量使用单引号，
// 必须同时兼容双引号、单引号与无引号属性，否则转发链里的 @ 全部变成死文本。
final _attr = RegExp(
  r'''([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))''',
);
final _numericEntity = RegExp(r'&#(\d+);');
final _hexEntity = RegExp(r'&#[xX]([0-9a-fA-F]+);');
final _doubleEncodedNumeric = RegExp(r'&amp;#(\d+);');
final _namedEntity = RegExp(r'&(\w+);');
final _trailingLineSpaces = RegExp(r'[ \t]+\n');
final _excessNewlines = RegExp(r'\n{3,}');

const _parseCacheCapacity = 512;
final LinkedHashMap<String, List<WeiboSegment>> _parseCache =
    LinkedHashMap<String, List<WeiboSegment>>();

const _namedEntities = <String, String>{
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': '\u00A0',
  'hellip': '…',
  'mdash': '—',
  'ndash': '–',
  'ldquo': '“',
  'rdquo': '”',
  'lsquo': '‘',
  'rsquo': '’',
  'middot': '·',
};

/// 微博偶尔把数字实体重复转义（`&amp;#10;`），先一层层剥掉，换行和文字才不会被当成字面量。
String normalizeWeiboHtml(String html) {
  if (!html.contains('&amp;#')) return html;
  var normalized = html;
  for (var i = 0; i < 4; i++) {
    final next = normalized.replaceAllMapped(
      _doubleEncodedNumeric,
      (m) => '&#${m[1]};',
    );
    if (next == normalized) break;
    normalized = next;
  }
  return normalized;
}

String decodeHtmlEntities(String input) {
  if (!input.contains('&')) return input;
  var out = input.replaceAllMapped(_numericEntity, (m) {
    final code = int.tryParse(m[1]!);
    if (code == null || code <= 0 || code > 0x10FFFF) return m[0]!;
    return String.fromCharCode(code);
  });
  out = out.replaceAllMapped(_hexEntity, (m) {
    final code = int.tryParse(m[1]!, radix: 16);
    if (code == null || code <= 0 || code > 0x10FFFF) return m[0]!;
    return String.fromCharCode(code);
  });
  return out.replaceAllMapped(
    _namedEntity,
    (m) => _namedEntities[m[1]!.toLowerCase()] ?? m[0]!,
  );
}

String _cleanText(String text) {
  return decodeHtmlEntities(text)
      .replaceAll('\uFFFC', '')
      .replaceAll('\u200B', '')
      .replaceAll('\uFEFF', '')
      .replaceAll('\u00A0', ' ');
}

Map<String, String> _attributesOf(String source) {
  final out = <String, String>{};
  for (final match in _attr.allMatches(source)) {
    out[match[1]!.toLowerCase()] = match[2] ?? match[3] ?? match[4] ?? '';
  }
  return out;
}

String _absoluteImageUrl(String url) {
  final trimmed = decodeHtmlEntities(url).trim();
  if (trimmed.startsWith('//')) return 'https:$trimmed';
  if (trimmed.startsWith('http')) return trimmed;
  if (trimmed.isEmpty) return '';
  return 'https://wx1.sinaimg.cn/thumb150/$trimmed';
}

final _emailLead = RegExp(r'[A-Za-z0-9._%+-]$');

/// HTML → 片段列表。链接里嵌套的标签会被压平成文字，链接本身保留可点。
List<WeiboSegment> parseWeiboHtml(String html) {
  if (html.isEmpty) return const [];
  final cached = _parseCache.remove(html);
  if (cached != null) {
    _parseCache[html] = cached;
    return cached;
  }
  final source = normalizeWeiboHtml(html);
  final segments = <WeiboSegment>[];
  final buffer = StringBuffer();
  var cursor = 0;

  void appendPlainWithMentions(String text) {
    if (!text.contains('@')) {
      segments.add(WeiboTextSegment(text));
      return;
    }
    var pos = 0;
    for (final match in weiboMentionPattern.allMatches(text)) {
      if (match.start > 0 &&
          _emailLead.hasMatch(text.substring(match.start - 1, match.start))) {
        continue;
      }
      final name = match[1]!;
      if (match.start > pos) {
        segments.add(WeiboTextSegment(text.substring(pos, match.start)));
      }
      segments.add(WeiboLinkSegment(text: '@$name', url: '/n/$name'));
      pos = match.end;
    }
    if (pos < text.length) {
      segments.add(WeiboTextSegment(text.substring(pos)));
    }
  }

  void flush() {
    if (buffer.isEmpty) return;
    final text = _cleanText(buffer.toString());
    buffer.clear();
    if (text.isEmpty) return;
    appendPlainWithMentions(text);
  }

  for (final match in _token.allMatches(source)) {
    if (match.start > cursor) {
      buffer.write(source.substring(cursor, match.start));
    }
    cursor = match.end;
    final anchorAttrs = match[1];
    final anchorBody = match[2];
    final imageAttrs = match[3];
    if (anchorAttrs != null && anchorBody != null) {
      flush();
      final url = decodeHtmlEntities(_attributesOf(anchorAttrs)['href'] ?? '').trim();
      final text = _cleanText(anchorBody.replaceAll(_tag, '')).trim();
      if (text.isEmpty) continue;
      if (url.isEmpty) {
        if (text.startsWith('@') && text.length > 1) {
          final mentionName = text.substring(1).trim();
          segments.add(WeiboLinkSegment(text: text, url: '/n/$mentionName'));
        } else {
          appendPlainWithMentions(text);
        }
      } else {
        segments.add(WeiboLinkSegment(text: text, url: url));
      }
      continue;
    }
    if (imageAttrs != null) {
      flush();
      final attrs = _attributesOf(imageAttrs);
      final alt = _cleanText(attrs['alt'] ?? '').trim();
      final url = _absoluteImageUrl(attrs['src'] ?? '');
      if (alt.isNotEmpty && url.isNotEmpty) {
        segments.add(WeiboEmojiSegment(alt: alt, url: url));
      } else if (alt.isNotEmpty) {
        segments.add(WeiboTextSegment(alt));
      }
      continue;
    }
    final name = (match[4] ?? '').toLowerCase();
    // 段落只在闭合处换行：`<p>` 与 `</p>` 都换会多出一行空行。
    if (name == 'br' || (name == 'p' && match[0]!.startsWith('</'))) {
      buffer.write('\n');
    }
  }
  if (cursor < source.length) {
    buffer.write(source.substring(cursor));
  }
  flush();
  final result = List<WeiboSegment>.unmodifiable(segments);
  if (_parseCache.length >= _parseCacheCapacity) {
    _parseCache.remove(_parseCache.keys.first);
  }
  _parseCache[html] = result;
  return result;
}

/// 展示层过滤正文里最后一条命中的 `<a>` 链接：只删除一个锚点，其余 HTML 保留。
///
/// 投票微博正文可能同时带普通短链与投票短链；只移除末尾追加的那条投票链接，
/// 避免误删前面的普通 `t.cn` 链接。
String stripLastWeiboLinkHtml(
  String html,
  bool Function(String text, String url) test,
) {
  if (html.isEmpty) return html;
  ({int start, int end})? target;
  for (final match in _token.allMatches(html)) {
    final anchorAttrs = match[1];
    final anchorBody = match[2];
    if (anchorAttrs == null || anchorBody == null) continue;
    final url = decodeHtmlEntities(
      _attributesOf(anchorAttrs)['href'] ?? '',
    ).trim();
    final text = _cleanText(anchorBody.replaceAll(_tag, '')).trim();
    if (text.isEmpty || !test(text, url)) continue;
    target = (start: match.start, end: match.end);
  }
  if (target == null) return html;
  final out = html.substring(0, target.start) + html.substring(target.end);
  return out.trim();
}

const _fullTextAnchorTexts = {'全文', '展开全文', '查看全文', '展开'};
const _hintTagNames = {'a', 'span'};
const _voidTags = {
  'area',
  'base',
  'br',
  'col',
  'embed',
  'hr',
  'img',
  'input',
  'link',
  'meta',
  'param',
  'source',
  'track',
  'wbr',
};
final _anyTagToken = RegExp(r'<[^>]*>');
final _tagNamePattern = RegExp(r'^<\s*/?\s*([a-zA-Z][\w-]*)');
final _closingTagStart = RegExp(r'^<\s*/');
final _whitespace = RegExp(r'\s+');
final _zeroWidthChars = RegExp(r'[\u200B\u200C\u200D\uFEFF]');
final _imageTagToken = RegExp(r'<img\b', caseSensitive: false);

class _OpenTagFrame {
  const _OpenTagFrame({
    required this.name,
    required this.start,
    required this.contentStart,
  });

  final String name;
  final int start;
  final int contentStart;
}

/// 接口在长文预览末尾附带「全文 / 展开全文 / 展开 / 查看全文」提示（可能包在
/// `<a>` 或 `<span class="expand">` 里，允许互相嵌套），据此判断正文是否只是截断预览。
/// 兼容内嵌标签/实体、换行空白与零宽字符、以及提示外层包裹的闭合标签；只认末尾的
/// 提示，避免普通正文以“全文/展开”结尾或中间引用被误判。
({int start, int end})? _trailingFullTextAnchorSpan(String? html) {
  if (html == null || html.isEmpty) return null;
  final source = html.trimRight();
  final stack = <_OpenTagFrame>[];
  ({int start, int closeEnd})? best;
  for (final match in _anyTagToken.allMatches(source)) {
    final raw = match.group(0)!;
    final name = _tagNamePattern.firstMatch(raw)?.group(1)?.toLowerCase();
    if (name == null) continue;
    if (_closingTagStart.hasMatch(raw)) {
      final index = stack.lastIndexWhere((frame) => frame.name == name);
      if (index < 0) continue;
      final open = stack[index];
      stack.removeRange(index, stack.length);
      if (!_hintTagNames.contains(name)) continue;
      final body = _visibleHintText(source.substring(open.contentStart, match.start));
      if (!_fullTextAnchorTexts.contains(body)) continue;
      if (!_isOnlyTrailingMarkup(source.substring(match.end))) continue;
      if (best == null || match.end >= best.closeEnd) {
        best = (start: open.start, closeEnd: match.end);
      }
    } else {
      if (raw.endsWith('/>') || _voidTags.contains(name)) continue;
      stack.add(
        _OpenTagFrame(name: name, start: match.start, contentStart: match.end),
      );
    }
  }
  if (best == null) return null;
  return (start: best.start, end: source.length);
}

String _visibleHintText(String raw) {
  final plain = decodeHtmlEntities(raw.replaceAll(_anyTagToken, ''))
      .replaceAll('\u00A0', ' ')
      .replaceAll(_zeroWidthChars, '');
  return plain.replaceAll(_whitespace, '');
}

bool _isOnlyTrailingMarkup(String raw) {
  final plain = decodeHtmlEntities(raw.replaceAll(_anyTagToken, ''))
      .replaceAll('\u00A0', ' ')
      .replaceAll(_zeroWidthChars, '');
  return plain.trim().isEmpty;
}

/// 轻量判断一段正文 HTML 是否有可见内容（文字、链接文字或表情），不写入解析缓存。
bool hasVisibleWeiboHtml(String? html) {
  if (html == null || html.isEmpty) return false;
  if (_imageTagToken.hasMatch(html)) return true;
  final plain = decodeHtmlEntities(html.replaceAll(_anyTagToken, ''))
      .replaceAll('\u00A0', ' ')
      .replaceAll(_zeroWidthChars, '');
  return plain.replaceAll(_whitespace, '').isNotEmpty;
}

bool isTruncatedWeiboHtml(String? html) =>
    _trailingFullTextAnchorSpan(html) != null;

final _trailingMarkup = RegExp(
  r'(?:</?p\b[^>]*>|<br\s*/?>|&nbsp;|&#160;|\u200B|\u200C|\u200D|\uFEFF|\s)+$',
  caseSensitive: false,
);
final _trailingEllipsis = RegExp(
  r'(?:\.{2,}|…+|&hellip;|&#8230;|&#x2026;)\s*$',
  caseSensitive: false,
);

/// 去掉接口预览末尾的「全文」链接（以及紧挨它的省略号、空白/换行/段落标签），
/// 保留原始 `textHtml` 不改写，供展示层和纯文本摘要统一使用。
String stripFullTextHint(String? html) {
  if (html == null || html.isEmpty) return '';
  final span = _trailingFullTextAnchorSpan(html);
  if (span == null) return html;
  final trimmed = html.trimRight();
  var cleaned = trimmed.substring(0, span.start);
  cleaned = cleaned.replaceFirst(_trailingMarkup, '');
  cleaned = cleaned.replaceFirst(_trailingEllipsis, '');
  cleaned = cleaned.replaceFirst(_trailingMarkup, '');
  return cleaned.trimRight();
}

/// 纯文本：链接只留文字，表情留 alt。
String stripHtml(String? html) {
  if (html == null || html.trim().isEmpty) return '';
  return parseWeiboHtml(html)
      .map(
        (segment) => switch (segment) {
          WeiboTextSegment(:final text) => text,
          WeiboLinkSegment(:final text) => text,
          WeiboEmojiSegment(:final alt) => alt,
        },
      )
      .join()
      .replaceAll(_trailingLineSpaces, '\n')
      .replaceAll(_excessNewlines, '\n\n')
      .trim();
}

/// 私信正文里的 emoji 是 `<img alt="[可爱]">`，纯文本要换成 alt 文本而不是占位符。
String chatPlainText(String? html) => stripHtml(html);

/// 正文里 `#话题#` 与 `@昵称` 的提取，用于发布前的联想与高亮。
final weiboTopicPattern = RegExp(r'#([^#\s]{1,40})#');
final weiboMentionPattern = RegExp(r'@([\u4e00-\u9fa5\w\-·]{1,30})');
