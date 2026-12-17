import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/comment_content.dart';
import 'package:hobo/data/html_text.dart';
import 'package:hobo/data/models.dart';

const _viewImageHref =
    'https://weibo.cn/sinaurl?u=https%3A%2F%2Fwx3.sinaimg.cn%2Flarge%2Fabc.jpg';
const _pic = Pic(thumb: '', large: '');

String _textOf(List<WeiboSegment> segments) => segments
    .map(
      (segment) => switch (segment) {
        WeiboTextSegment(:final text) => text,
        WeiboLinkSegment(:final text) => text,
        WeiboEmojiSegment(:final alt) => alt,
      },
    )
    .join();

bool _hasLink(List<WeiboSegment> segments, String label) => segments.any(
  (segment) => segment is WeiboLinkSegment && segment.text == label,
);

void main() {
  group('评论配图去重', () {
    test('有配图时剥离当前评论里的查看图片链接', () {
      const comment = Comment(
        id: 'c1',
        textHtml:
            '除了有点凌乱，剩下真的没什么不好的'
            '<a href="$_viewImageHref">查看图片</a>',
        pics: [_pic],
      );
      final parsed = parseCommentContent(comment);
      expect(parsed.hasPics, isTrue);
      expect(parsed.hasLead, isTrue);
      expect(_textOf(parsed.leadSegments), '除了有点凌乱，剩下真的没什么不好的');
      expect(_hasLink(parsed.leadSegments, '查看图片'), isFalse);
    });

    test('有配图时也剥离当前评论里的评论配图链接', () {
      const comment = Comment(
        id: 'c1b',
        textHtml:
            '正文'
            '<a href="$_viewImageHref">评论配图</a>',
        pics: [_pic],
      );
      final parsed = parseCommentContent(comment);
      expect(parsed.hasPics, isTrue);
      expect(_textOf(parsed.leadSegments), '正文');
      expect(_hasLink(parsed.leadSegments, '评论配图'), isFalse);
    });

    test('无配图时保留查看图片链接', () {
      const comment = Comment(
        id: 'c2',
        textHtml:
            '图片评论'
            '<a href="$_viewImageHref">查看图片</a>',
      );
      final parsed = parseCommentContent(comment);
      expect(parsed.hasPics, isFalse);
      expect(_hasLink(parsed.leadSegments, '查看图片'), isTrue);
      final link = parsed.leadSegments.whereType<WeiboLinkSegment>().firstWhere(
        (segment) => segment.text == '查看图片',
      );
      expect(link.url, _viewImageHref);
    });

    test('开头、中间和重复的查看图片链接都清理并裁掉紧邻空白', () {
      const comment = Comment(
        id: 'c3',
        textHtml:
            '<a href="$_viewImageHref">查看图片</a><br>'
            '中间文字 '
            '<a href="$_viewImageHref">查看大图</a> 尾巴'
            '<a href="$_viewImageHref">查看原图</a>',
        pics: [_pic],
      );
      final parsed = parseCommentContent(comment);
      expect(_textOf(parsed.leadSegments), '中间文字尾巴');
      expect(_hasLink(parsed.leadSegments, '查看图片'), isFalse);
      expect(_hasLink(parsed.leadSegments, '查看大图'), isFalse);
      expect(_hasLink(parsed.leadSegments, '查看原图'), isFalse);
    });

    test('只剥离查看图片链接，普通链接保留', () {
      const comment = Comment(
        id: 'c4',
        textHtml:
            '看这个<a href="https://example.com/post">链接</a> '
            '<a href="$_viewImageHref">查看图片</a>',
        pics: [_pic],
      );
      final parsed = parseCommentContent(comment);
      expect(_textOf(parsed.leadSegments), '看这个链接');
      expect(_hasLink(parsed.leadSegments, '链接'), isTrue);
      expect(_hasLink(parsed.leadSegments, '查看图片'), isFalse);
    });

    test('只有查看图片链接且无配图时不当作空正文', () {
      const comment = Comment(
        id: 'c5',
        textHtml: '<a href="$_viewImageHref">查看图片</a>',
      );
      final parsed = parseCommentContent(comment);
      expect(parsed.hasLead, isTrue);
      expect(_textOf(parsed.leadSegments), '查看图片');
    });

    test('引用层里的查看图片链接不被当前评论的配图剥离', () {
      const comment = Comment(
        id: 'c6',
        textHtml:
            '自己的话 //@小虾米angel23335:引用正文'
            '<a href="$_viewImageHref">查看图片</a>',
        pics: [_pic],
      );
      final parsed = parseCommentContent(comment);
      expect(_textOf(parsed.leadSegments), '自己的话');
      expect(parsed.quotedHops.length, 1);
      expect(_hasLink(parsed.quotedHops.first.segments, '查看图片'), isTrue);
    });

    test('展示层清洗不改模型原始 textHtml 与复制用纯文本', () {
      const comment = Comment(
        id: 'c7',
        textHtml: '文字<a href="$_viewImageHref">查看图片</a>',
        pics: [_pic],
      );
      final parsed = parseCommentContent(comment);
      expect(_hasLink(parsed.leadSegments, '查看图片'), isFalse);
      // 模型原文保持不变，长按复制的 plainText 仍按原文输出。
      expect(comment.textHtml, contains('查看图片'));
      expect(comment.plainText, '文字查看图片');
    });
  });

  group('评论引用链解析', () {
    test('拆出自己正文与全部引用层，包含噪音层和空层', () {
      const comment = Comment(
        id: 'q1',
        textHtml:
            '自己的话 //@小虾米angel23335:第一层 '
            '//@NintendoW:转发微博 //@空层:',
      );
      final parsed = parseCommentContent(comment);
      expect(_textOf(parsed.leadSegments), '自己的话');
      expect(parsed.quotedHops.length, 3);
      expect(parsed.quotedHops.map((hop) => hop.author), [
        '@小虾米angel23335',
        '@NintendoW',
        '@空层',
      ]);
      expect(parsed.quotedHops.map((hop) => _textOf(hop.segments)), [
        '第一层',
        '转发微博',
        '',
      ]);
      expect(parsed.quoteSummary, '引用 @小虾米angel23335 等 3 条评论');
    });

    test('全角冒号、空白与邮箱地址不误拆', () {
      const comment = Comment(id: 'q2', textHtml: '联系 a@b.com 讨论 //@甲：内容');
      final parsed = parseCommentContent(comment);
      expect(_textOf(parsed.leadSegments), '联系 a@b.com 讨论');
      expect(parsed.quotedHops.length, 1);
      expect(parsed.quotedHops.first.author, '@甲');
      expect(_textOf(parsed.quotedHops.first.segments), '内容');
    });

    test('纯引用没有自己的正文', () {
      const comment = Comment(id: 'q3', textHtml: '//@A: 只有引用');
      final parsed = parseCommentContent(comment);
      expect(parsed.hasLead, isFalse);
      expect(parsed.hasQuote, isTrue);
      expect(parsed.quotedHops.single.author, '@A');
      expect(_textOf(parsed.quotedHops.single.segments), '只有引用');
      expect(parsed.quoteSummary, '引用 @A 的评论');
    });

    test('普通评论没有引用层', () {
      const comment = Comment(id: 'q4', textHtml: '只是普通评论');
      final parsed = parseCommentContent(comment);
      expect(parsed.hasLead, isTrue);
      expect(parsed.hasQuote, isFalse);
      expect(_textOf(parsed.leadSegments), '只是普通评论');
    });

    test('同 id 不同正文、同正文有图/无图不共用解析结果', () {
      const html = '文字<a href="$_viewImageHref">查看图片</a>';
      const withPic = Comment(id: 'same', textHtml: html, pics: [_pic]);
      const withoutPic = Comment(id: 'same', textHtml: html);
      expect(parseCommentContent(withPic).hasLead, isTrue);
      expect(
        _hasLink(parseCommentContent(withPic).leadSegments, '查看图片'),
        isFalse,
      );
      expect(
        _hasLink(parseCommentContent(withoutPic).leadSegments, '查看图片'),
        isTrue,
      );
      final changed = parseCommentContent(
        const Comment(id: 'same', textHtml: '换了的正文', pics: [_pic]),
      );
      expect(_textOf(changed.leadSegments), '换了的正文');
    });
  });

  group('楼中楼预览内容', () {
    test('只取当前回复者自己的正文并透出图片/引用标记', () {
      const reply = Comment(
        id: 'r1',
        textHtml:
            '回复正文<a href="$_viewImageHref">查看图片</a> '
            '//@A:被引用的内容',
        pics: [_pic],
      );
      final preview = commentPreviewContent(reply);
      expect(preview.text, '回复正文');
      expect(preview.hasPics, isTrue);
      expect(preview.hasQuote, isTrue);
      expect(preview.quoteCount, 1);
    });

    test('预览片段与纯文本一样收敛多余换行与行尾空格', () {
      const reply = Comment(
        id: 'r3',
        textHtml: '第一行   <br><br><br><br>第二行',
      );
      final preview = commentPreviewContent(reply);
      expect(preview.text, '第一行\n\n第二行');
      final textSegment = preview.segments.whereType<WeiboTextSegment>().single;
      expect(textSegment.text, '第一行\n\n第二行');
    });

    test('跨空锚点切出的相邻文本片段也会合并后再折叠换行', () {
      const reply = Comment(
        id: 'r3b',
        textHtml:
            'a<br><a href="https://example.com"></a><br><br><br>b',
      );
      final preview = commentPreviewContent(reply);
      expect(preview.text, 'a\n\nb');
      final textSegment = preview.segments.whereType<WeiboTextSegment>().single;
      expect(textSegment.text, 'a\n\nb');
    });

    test('纯图片回复的正文可以清空', () {
      const reply = Comment(
        id: 'r2',
        textHtml: '<a href="$_viewImageHref">查看图片</a>',
        pics: [_pic],
      );
      final preview = commentPreviewContent(reply);
      expect(preview.text, isEmpty);
      expect(preview.hasPics, isTrue);
      expect(preview.hasQuote, isFalse);
    });
  });

  group('楼中楼预览配图链接', () {
    test('识别 sinaurl 包着的评论配图与桌面端直链查看图片', () {
      final fromSinaUrl = commentImageLinkPic(
        const WeiboLinkSegment(text: '评论配图', url: _viewImageHref),
      );
      expect(fromSinaUrl, isNotNull);
      expect(fromSinaUrl!.large, 'https://wx3.sinaimg.cn/large/abc.jpg');
      expect(fromSinaUrl.thumb, 'https://wx3.sinaimg.cn/large/abc.jpg');

      final direct = commentImageLinkPic(
        const WeiboLinkSegment(
          text: '查看图片',
          url: 'https://wx2.sinaimg.cn/large/direct.jpg',
        ),
      );
      expect(direct, isNotNull);
      expect(direct!.large, 'https://wx2.sinaimg.cn/large/direct.jpg');

      expect(
        commentImageLinkPic(
          const WeiboLinkSegment(text: '普通链接', url: _viewImageHref),
        ),
        isNull,
      );
      expect(
        commentImageLinkPic(
          const WeiboLinkSegment(
            text: '评论配图',
            url: 'https://example.com/post',
          ),
        ),
        isNull,
      );
    });

    test('协议相对补全、微博系 http 升级，第三方域名保留协议', () {
      expect(
        commentImageLinkPic(
          const WeiboLinkSegment(
            text: '评论配图',
            url: '//wx3.sinaimg.cn/large/a.jpg',
          ),
        )?.large,
        'https://wx3.sinaimg.cn/large/a.jpg',
      );
      expect(
        commentImageLinkPic(
          const WeiboLinkSegment(
            text: '评论配图',
            url: 'http://wx3.sinaimg.cn/large/b.jpg',
          ),
        )?.large,
        'https://wx3.sinaimg.cn/large/b.jpg',
      );
      expect(
        commentImageLinkPic(
          const WeiboLinkSegment(
            text: '查看图片',
            url: 'http://example.com/pic.jpg',
          ),
        )?.large,
        'http://example.com/pic.jpg',
      );
    });

    test('预览保留链接片段，识别出可直达的图片地址', () {
      const reply = Comment(
        id: 'r1',
        textHtml: '看看<a href="$_viewImageHref">评论配图</a>',
      );
      final preview = commentPreviewContent(reply);
      expect(preview.hasPics, isFalse);
      expect(preview.text, '看看评论配图');
      final link = preview.segments.whereType<WeiboLinkSegment>().single;
      expect(commentImageLinkPic(link)?.large, 'https://wx3.sinaimg.cn/large/abc.jpg');
    });
  });
}
