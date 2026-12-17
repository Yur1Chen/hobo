import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repost_chain.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/routes.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/comment_tile.dart';
import 'package:hobo/ui/widgets/status_card.dart' show PicGrid;
import 'package:prism_ui/prism_ui.dart';

const _viewImageHref =
    'https://weibo.cn/sinaurl?u=https%3A%2F%2Fwx3.sinaimg.cn%2Flarge%2Fabc.jpg';
const _pic = Pic(thumb: '', large: '');

Widget _host(Widget child) {
  return MediaQuery(
    data: const MediaQueryData(size: Size(400, 800)),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 400, child: child),
      ),
    ),
  );
}

void main() {
  group('评论配图去重', () {
    testWidgets('有配图时正文不再显示查看图片链接，配图保留', (tester) async {
      await tester.pumpWidget(
        _host(
          CommentTile(
            comment: const Comment(
              id: 'c1',
              user: User(id: 'u1', name: 'zzzxxuu123'),
              textHtml:
                  '除了有点凌乱，剩下真的没什么不好的'
                  '<a href="$_viewImageHref">查看图片</a>',
              pics: [_pic],
            ),
            onLink: (_) {},
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(PicGrid), findsOneWidget);
      expect(find.textContaining('除了有点凌乱', findRichText: true), findsOneWidget);
      expect(find.textContaining('查看图片', findRichText: true), findsNothing);
    });

    testWidgets('无配图时保留查看图片链接且点击回调链接', (tester) async {
      final links = <String>[];
      await tester.pumpWidget(
        _host(
          CommentTile(
            comment: const Comment(
              id: 'c2',
              user: User(id: 'u2', name: '路人'),
              textHtml:
                  '图片评论'
                  '<a href="$_viewImageHref">查看图片</a>',
            ),
            onLink: links.add,
          ),
        ),
      );
      await tester.pump();

      final link = find.textContaining('查看图片', findRichText: true);
      expect(link, findsOneWidget);
      await tester.tap(link);
      await tester.pump();
      expect(links, [_viewImageHref]);
    });
  });

  group('评论里的 //@ 引用链', () {
    testWidgets('默认折叠，摘要可展开收起，点引用正文/作者不误折叠', (tester) async {
      final links = <String>[];
      const summary = '引用 @小虾米angel23335 等 2 条评论';
      await tester.pumpWidget(
        _host(
          CommentTile(
            comment: const Comment(
              id: 'q1',
              user: User(id: 'u1', name: '学术大观察'),
              textHtml:
                  '自己的评论 //@小虾米angel23335:第一层引用 '
                  '//@NintendoW:第二层引用',
            ),
            onLink: links.add,
            onReply: () {},
            onLike: () {},
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('自己的评论', findRichText: true), findsOneWidget);
      expect(find.text(summary), findsOneWidget);
      expect(find.textContaining('第一层引用', findRichText: true), findsNothing);
      expect(find.textContaining('第二层引用', findRichText: true), findsNothing);

      await tester.tap(find.text(summary));
      await tester.pump();
      expect(find.textContaining('第一层引用', findRichText: true), findsOneWidget);
      final second = find.textContaining('第二层引用', findRichText: true);
      expect(second, findsOneWidget);

      // 点引用正文不收起。
      await tester.tapAt(tester.getCenter(second));
      await tester.pump();
      expect(find.textContaining('第二层引用', findRichText: true), findsOneWidget);

      // 点引用层作者进入其主页链接。
      final first = find.textContaining('第一层引用', findRichText: true);
      final rect = tester.getRect(first);
      await tester.tapAt(Offset(rect.left + 4, rect.center.dy));
      await tester.pump();
      expect(links, contains('/n/小虾米angel23335'));
      expect(find.textContaining('第一层引用', findRichText: true), findsOneWidget);

      await tester.tap(find.text(summary));
      await tester.pump();
      expect(find.textContaining('第一层引用', findRichText: true), findsNothing);
    });

    testWidgets('纯引用没有自己正文时默认展开', (tester) async {
      await tester.pumpWidget(
        _host(
          const CommentTile(
            comment: Comment(
              id: 'q2',
              user: User(id: 'u2', name: '转发者'),
              textHtml: '//@A: 只有引用',
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('引用 @A 的评论'), findsOneWidget);
      expect(find.textContaining('只有引用', findRichText: true), findsOneWidget);
    });

    testWidgets('噪音层和空引用层都不会丢失', (tester) async {
      await tester.pumpWidget(
        _host(
          const CommentTile(
            comment: Comment(
              id: 'q3',
              user: User(id: 'u3', name: '转发者'),
              textHtml: '自己的话 //@A:转发微博 //@B:',
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('引用 @A 等 2 条评论'));
      await tester.pump();
      expect(
        find.textContaining('@A：转发微博', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('@B：（无正文）', findRichText: true),
        findsOneWidget,
      );
    });
  });

  group('楼中楼预览内容标记', () {
    testWidgets('图片/引用标签放在正文前且不被截断，点图片直接开图、点正文进回复页', (tester) async {
      var opened = 0;
      var commentLongPressed = 0;
      final openedPics = <List<Pic>>[];
      final longPressedPics = <List<Pic>>[];
      final longText = '这是一条很长的楼中楼回复正文，' * 12;
      final reply = Comment(
        id: 'r1',
        user: const User(id: 'u2', name: '仙_姚大仙'),
        textHtml: '$longText<a href="$_viewImageHref">查看图片</a>',
        pics: const [_pic],
      );
      await tester.pumpWidget(
        _host(
          CommentTile(
            comment: Comment(
              id: 'c1',
              user: const User(id: 'u1', name: '主评论人'),
              textHtml: '主评论正文',
              replyCount: 2,
              replies: [
                reply,
                const Comment(
                  id: 'r2',
                  user: User(id: 'u3', name: '引用回复者'),
                  textHtml: '回复正文 //@A:被引用的内容',
                ),
              ],
            ),
            onOpenImage: (pics, index) => openedPics.add(pics),
            onLongPressImage: (pics, index) => longPressedPics.add(pics),
            onLongPress: () => commentLongPressed++,
            onOpenReplies: () => opened++,
          ),
        ),
      );
      await tester.pump();

      final picTag = find.text('[图片]');
      expect(picTag, findsOneWidget);
      expect(find.textContaining('[引用 1]', findRichText: true), findsOneWidget);
      // 预览不展示引用链，也不重复显示查看图片链接。
      expect(find.textContaining('被引用的内容', findRichText: true), findsNothing);
      expect(find.textContaining('查看图片', findRichText: true), findsNothing);

      // 长正文被截成 3 行时，标签实际仍在可见区域（不是在布局后被省略掉）。
      final previewFinder = find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text.toPlainText().contains('这是一条很长的楼中楼回复正文'),
      );
      expect(previewFinder, findsOneWidget);
      final previewRich = tester.widget<RichText>(previewFinder);
      final previewRender = tester.renderObject<RenderParagraph>(previewFinder);
      expect(previewRich.maxLines, 3);
      expect(previewRender.didExceedMaxLines, isTrue);
      final richRect = tester.getRect(previewFinder);
      final tagRect = tester.getRect(picTag);
      expect(richRect.contains(tagRect.center), isTrue);
      expect(tagRect.bottom, lessThanOrEqualTo(richRect.bottom + 0.1));

      // 点标签直接开图，不进回复页。
      await tester.tap(picTag);
      await tester.pump();
      expect(opened, 0);
      expect(openedPics.length, 1);
      expect(identical(openedPics.single, reply.pics), isTrue);

      // 长按标签走图片长按，不触发整条评论长按。
      await tester.longPress(picTag);
      await tester.pump();
      expect(longPressedPics.length, 1);
      expect(identical(longPressedPics.single, reply.pics), isTrue);
      expect(commentLongPressed, 0);

      // 点正文仍进回复页。
      await tester.tap(previewFinder);
      await tester.pump();
      expect(opened, 1);
    });
  });

  group('楼中楼预览配图直达', () {
    testWidgets('「评论配图」链接渲染为查看图片胶囊，点击直接开图不进回复页', (tester) async {
      final openedPics = <List<Pic>>[];
      final longPressedPics = <List<Pic>>[];
      final links = <String>[];
      var opened = 0;
      var commentLongPressed = 0;
      await tester.pumpWidget(
        _host(
          CommentTile(
            comment: const Comment(
              id: 'c1',
              user: User(id: 'u1', name: '主评论人'),
              textHtml: '主评论正文',
              replyCount: 1,
              replies: [
                Comment(
                  id: 'r1',
                  user: User(id: 'u2', name: '浴中奇思'),
                  textHtml:
                      '看了一下，正经角色) '
                      '<a href="$_viewImageHref">评论配图</a>',
                ),
              ],
            ),
            onLink: links.add,
            onOpenImage: (pics, index) => openedPics.add(pics),
            onLongPressImage: (pics, index) => longPressedPics.add(pics),
            onLongPress: () => commentLongPressed++,
            onOpenReplies: () => opened++,
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('评论配图', findRichText: true), findsNothing);
      final pill = find.text('查看图片');
      expect(pill, findsOneWidget);

      await tester.tap(pill);
      await tester.pump();
      expect(openedPics.length, 1);
      expect(openedPics.single.single.thumb, 'https://wx3.sinaimg.cn/large/abc.jpg');
      expect(openedPics.single.single.large, 'https://wx3.sinaimg.cn/large/abc.jpg');
      expect(opened, 0);
      expect(links, isEmpty);

      await tester.longPress(pill);
      await tester.pump();
      expect(longPressedPics.length, 1);
      expect(commentLongPressed, 0);

      await tester.tap(find.textContaining('正经角色', findRichText: true));
      await tester.pump();
      expect(opened, 1);
      expect(links, isEmpty);
    });

    testWidgets('长回复末尾的评论配图胶囊提前到可见区，3行截断也能直接点开', (tester) async {
      final openedPics = <List<Pic>>[];
      var opened = 0;
      final longText = '这是一条很长的楼中楼回复正文，' * 12;
      await tester.pumpWidget(
        _host(
          CommentTile(
            comment: Comment(
              id: 'c-long-pic',
              textHtml: '主评论',
              replyCount: 1,
              replies: [
                Comment(
                  id: 'r-long-pic',
                  textHtml: '$longText<a href="$_viewImageHref">评论配图</a>',
                ),
              ],
            ),
            onOpenImage: (pics, index) => openedPics.add(pics),
            onOpenReplies: () => opened++,
          ),
        ),
      );
      await tester.pump();

      final pill = find.text('查看图片');
      expect(pill, findsOneWidget);
      final previewFinder = find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text.toPlainText().contains('这是一条很长的楼中楼回复正文'),
      );
      final richRect = tester.getRect(previewFinder);
      final pillRect = tester.getRect(pill);
      expect(richRect.contains(pillRect.center), isTrue);
      expect(pillRect.bottom, lessThanOrEqualTo(richRect.bottom + 0.1));

      await tester.tap(pill);
      await tester.pump();
      expect(openedPics.length, 1);
      expect(opened, 0);
    });

    testWidgets('桌面端直链「查看图片」也能在预览里直接打开', (tester) async {
      final openedPics = <List<Pic>>[];
      var opened = 0;
      await tester.pumpWidget(
        _host(
          CommentTile(
            comment: const Comment(
              id: 'c2',
              textHtml: '主评论',
              replyCount: 1,
              replies: [
                Comment(
                  id: 'r2',
                  textHtml:
                      '看看清楚好不啦 '
                      '<a href="https://wx2.sinaimg.cn/large/real.jpg">'
                      '<img/>查看图片</a>',
                ),
              ],
            ),
            onOpenImage: (pics, index) => openedPics.add(pics),
            onOpenReplies: () => opened++,
          ),
        ),
      );
      await tester.pump();

      final pill = find.text('查看图片');
      expect(pill, findsOneWidget);
      await tester.tap(pill);
      await tester.pump();
      expect(openedPics.length, 1);
      expect(
        openedPics.single.single.large,
        'https://wx2.sinaimg.cn/large/real.jpg',
      );
      expect(opened, 0);
    });
  });

  group('引用链交互与样式细节', () {
    testWidgets('长昵称摘要单行省略且窄屏不溢出', (tester) async {
      await tester.pumpWidget(
        _host(
          const SizedBox(
            width: 240,
            child: CommentTile(
              comment: Comment(
                id: 'q-long',
                user: User(id: 'u1', name: '作者'),
                textHtml: '自己的话 //@一个非常非常非常非常非常非常长的昵称用户:引用内容',
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      final summary = tester.widget<Text>(find.textContaining('引用 @一个非常'));
      expect(summary.maxLines, 1);
      expect(summary.overflow, TextOverflow.ellipsis);
    });

    testWidgets('摘要语义包含动作与摘要文本，展开后更新', (tester) async {
      final handle = tester.ensureSemantics();
      const summary = '引用 @A 的评论';
      await tester.pumpWidget(
        _host(
          const CommentTile(
            comment: Comment(
              id: 'q-sem',
              user: User(id: 'u1', name: '作者'),
              textHtml: '自己的评论 //@A:引用正文',
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.bySemanticsLabel('展开引用评论：$summary'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^$summary\$')), findsNothing);

      final expandFinder = find.semantics.byLabel('展开引用评论：$summary');
      final expandNode = expandFinder.evaluate().single;
      expect(
        expandNode.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
      );
      tester.semantics.tap(expandFinder);
      await tester.pump();
      expect(find.textContaining('引用正文', findRichText: true), findsOneWidget);
      expect(find.bySemanticsLabel('收起引用评论：$summary'), findsOneWidget);

      final collapseFinder = find.semantics.byLabel('收起引用评论：$summary');
      final collapseNode = collapseFinder.evaluate().single;
      expect(
        collapseNode.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
      );
      tester.semantics.tap(collapseFinder);
      await tester.pump();
      expect(find.textContaining('引用正文', findRichText: true), findsNothing);
      handle.dispose();
    });

    testWidgets('父级重建与解析缓存淘汰不重置展开状态，hops 变化才重置', (tester) async {
      const baseComment = Comment(
        id: 'q-reset',
        user: User(id: 'u1', name: '作者'),
        textHtml: '自己的评论 //@A:第一层引用 //@B:第二层引用',
      );
      final summary = '引用 @A 等 2 条评论';
      await tester.pumpWidget(_host(const CommentTile(comment: baseComment)));
      await tester.pump();

      await tester.tap(find.text(summary));
      await tester.pump();
      expect(find.textContaining('第一层引用', findRichText: true), findsOneWidget);

      // 冲刷 parseRepostChain 的 LRU，让同一正文重新生成 segments 列表。
      for (var i = 0; i < 300; i++) {
        parseRepostChain('冲刷解析缓存 $i');
      }
      await tester.pumpWidget(_host(const CommentTile(comment: baseComment)));
      await tester.pump();
      expect(find.textContaining('第一层引用', findRichText: true), findsOneWidget);

      // 引用内容确实变化后，展开状态重置为默认折叠。
      await tester.pumpWidget(
        _host(
          const CommentTile(
            comment: Comment(
              id: 'q-reset',
              user: User(id: 'u1', name: '作者'),
              textHtml: '自己的评论 //@A:改过的引用 //@B:第二层引用',
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('改过的引用', findRichText: true), findsNothing);
      await tester.tap(find.text(summary));
      await tester.pump();
      expect(find.textContaining('改过的引用', findRichText: true), findsOneWidget);
    });

    testWidgets('纯引用变为有自己正文时重置为默认折叠', (tester) async {
      await tester.pumpWidget(
        _host(
          const CommentTile(
            comment: Comment(
              id: 'q-lead',
              user: User(id: 'u1', name: '作者'),
              textHtml: '//@A:引用正文',
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('引用正文', findRichText: true), findsOneWidget);

      await tester.pumpWidget(
        _host(
          const CommentTile(
            comment: Comment(
              id: 'q-lead',
              user: User(id: 'u1', name: '作者'),
              textHtml: '补充了自己的话 //@A:引用正文',
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('引用正文', findRichText: true), findsNothing);
      await tester.tap(find.text('引用 @A 的评论'));
      await tester.pump();
      expect(find.textContaining('引用正文', findRichText: true), findsOneWidget);
    });

    testWidgets('引用层每层最多 6 行，字号跟随正文与嵌套样式缩放', (tester) async {
      const comment = Comment(
        id: 'q-style',
        user: User(id: 'u1', name: '作者'),
        textHtml: '自己的评论 //@A:第一层引用',
      );

      await tester.pumpWidget(_host(const CommentTile(comment: comment)));
      await tester.pump();
      await tester.tap(find.text('引用 @A 的评论'));
      await tester.pump();

      final topLead = tester.widget<RichText>(
        find.textContaining('自己的评论', findRichText: true),
      );
      final topHop = tester.widget<RichText>(
        find.textContaining('第一层引用', findRichText: true),
      );
      expect(topHop.maxLines, 6);
      final topLeadSize = topLead.text.style?.fontSize ?? 0;
      final topHopSize = topHop.text.style?.fontSize ?? 0;
      expect(topLeadSize, greaterThan(0));
      expect(topHopSize, closeTo(topLeadSize * 0.92, 0.01));

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _host(const CommentTile(comment: comment, nested: true)),
      );
      await tester.pump();
      await tester.tap(find.text('引用 @A 的评论'));
      await tester.pump();

      final nestedLead = tester.widget<RichText>(
        find.textContaining('自己的评论', findRichText: true),
      );
      final nestedHop = tester.widget<RichText>(
        find.textContaining('第一层引用', findRichText: true),
      );
      final nestedLeadSize = nestedLead.text.style?.fontSize ?? 0;
      final nestedHopSize = nestedHop.text.style?.fontSize ?? 0;
      expect(nestedLeadSize, lessThan(topLeadSize));
      expect(nestedHopSize, closeTo(nestedLeadSize * 0.92, 0.01));
    });

    testWidgets('父级重建与再次展开后作者链接仍可点击', (tester) async {
      final links = <String>[];
      const comment = Comment(
        id: 'q-author',
        user: User(id: 'u1', name: '作者'),
        textHtml: '自己的评论 //@A:第一层引用',
      );
      await tester.pumpWidget(
        _host(CommentTile(comment: comment, onLink: links.add)),
      );
      await tester.pump();
      await tester.tap(find.text('引用 @A 的评论'));
      await tester.pump();

      Future<void> tapAuthor() async {
        final first = find.textContaining('第一层引用', findRichText: true);
        final rect = tester.getRect(first);
        await tester.tapAt(Offset(rect.left + 4, rect.center.dy));
        await tester.pump();
      }

      await tapAuthor();
      expect(links, ['/n/A']);

      // 展开状态下父级重建。
      await tester.pumpWidget(
        _host(CommentTile(comment: comment, onLink: links.add)),
      );
      await tester.pump();
      await tapAuthor();
      expect(links, ['/n/A', '/n/A']);

      // 收起后再次展开，重新创建引用层。
      await tester.tap(find.text('引用 @A 的评论'));
      await tester.pump();
      await tester.tap(find.text('引用 @A 的评论'));
      await tester.pump();
      await tapAuthor();
      expect(links, ['/n/A', '/n/A', '/n/A']);
    });
  });

  group('复制路径保持原文', () {
    testWidgets('长按评论复制面板仍拿到原始纯文本', (tester) async {
      const comment = Comment(
        id: 'c-copy',
        user: User(id: 'u1', name: '作者'),
        textHtml: '文字<a href="$_viewImageHref">查看图片</a>',
        pics: [_pic],
      );
      await tester.pumpWidget(
        PrismApp(
          theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: Builder(
            builder: (context) => Center(
              child: GestureDetector(
                onTap: () => showCommentActions(context, comment),
                child: const Text('open actions'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制评论'));
      await tester.pumpAndSettle();

      // 评论卡片清洗了查看图片链接，但复制面板仍使用原始 plainText。
      expect(find.text('文字查看图片'), findsOneWidget);
    });
  });
}
