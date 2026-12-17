import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/font_scale.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/ui/widgets/comment_tile.dart';
import 'package:hobo/ui/widgets/common.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一条带楼中楼预览的评论：块里几行长短不一，最容易出现「按内容收紧再居中」。
Comment _comment() => const Comment(
  id: 'c1',
  user: User(id: 'u1', name: '大名螳螂'),
  textHtml: '这波啊，最招笑的是湾湾那帮跟着民主党狗哨围剿老黄的水军。',
  createdAt: '2026-11-23 22:10:00',
  region: '福建',
  replyCount: 7,
  replies: [
    Comment(
      id: 'r1',
      user: User(id: 'u2', name: '刹那之夜'),
      textHtml: '这波啊，是一根筋两头堵啦！',
    ),
    Comment(
      id: 'r2',
      user: User(id: 'u3', name: '瓜哒老付'),
      textHtml: '天才！',
    ),
  ],
);

Widget _host(Widget child, {Settings? settings}) {
  Widget body = MediaQuery(
    data: const MediaQueryData(size: Size(400, 800)),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 400, child: child),
      ),
    ),
  );
  if (settings != null) {
    body = ChangeNotifierProvider<Settings>.value(value: settings, child: body);
  }
  return body;
}

void main() {
  testWidgets('楼中楼预览块铺满正文宽度，文字统一从左边起排', (tester) async {
    await tester.pumpWidget(_host(CommentTile(comment: _comment())));
    await tester.pump();

    final tile = tester.getRect(find.byType(CommentTile));
    final line = find.textContaining('一根筋两头堵');
    expect(line, findsOneWidget);

    // 头像 30 + 间距 10 + 左右内边距 16，再缩进楼中楼竖线 10 + 描边 2：
    // 文字盒左边界落在 68，短行与长行同一左缘，不会被居中。
    final rect = tester.getRect(line);
    expect(rect.left, closeTo(tile.left + 16 + 30 + 10 + 10 + 2, 0.5));

    // 盒子铺满 + 显式左对齐，短的一行也不会跑到中间。
    expect(tester.widget<Text>(line).textAlign ?? TextAlign.start, TextAlign.start);

    final short = find.textContaining('天才');
    expect(tester.getRect(short).left, closeTo(rect.left, 0.5));
  });

  testWidgets('统一通栏紧凑流：没有卡片底，楼中楼与字号固定', (tester) async {
    await tester.pumpWidget(
      _host(CommentTile(comment: _comment(), onOpenReplies: () {})),
    );
    await tester.pump();

    expect(find.byType(HoboCard), findsNothing);
    // 靠条目间距分隔，不画分隔线。
    expect(find.byKey(const ValueKey('comment-divider')), findsNothing);
    // 楼中楼带预览：回复正文看得到，底部是「共 N 条回复」。
    expect(find.textContaining('一根筋两头堵'), findsOneWidget);
    expect(find.text('共 7 条回复'), findsOneWidget);
    // 时间/来源与点赞落在正文下面那一行。
    expect(find.textContaining('福建'), findsOneWidget);

    final name = tester.widget<Text>(find.text('大名螳螂'));
    final body = tester.widget<RichText>(
      find.textContaining('最招笑的是湾湾', findRichText: true),
    );
    final meta = tester.widget<Text>(find.textContaining('福建'));
    final replies = tester.widget<Text>(find.text('共 7 条回复'));
    expect(name.style?.fontSize, closeTo(13.0, 0.01));
    expect(body.text.style?.fontSize, closeTo(14.5, 0.01));
    expect(meta.style?.fontSize, closeTo(12.0, 0.01));
    expect(replies.style?.fontSize, closeTo(12.0, 0.01));
  });

  testWidgets('评论遵循基准字号并响应分类微调', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance());

    await tester.pumpWidget(
      _host(
        CommentTile(comment: _comment(), onOpenReplies: () {}),
        settings: settings,
      ),
    );
    await tester.pump();

    final name = tester.widget<Text>(find.text('大名螳螂'));
    final body = tester.widget<RichText>(
      find.textContaining('最招笑的是湾湾', findRichText: true),
    );
    expect(name.style?.fontSize, 13.0);
    expect(body.text.style?.fontSize, 14.5);

    // 仅调节「评论」分类字号：评论正文同步缩放，作者名保持原大小。
    settings.adjustFontTuning(FontCategory.comment, scaleSteps: -2);
    await tester.pump();

    final tunedName = tester.widget<Text>(find.text('大名螳螂'));
    final tunedBody = tester.widget<RichText>(
      find.textContaining('最招笑的是湾湾', findRichText: true),
    );
    expect(tunedName.style?.fontSize, 13.0);
    expect(tunedBody.text.style?.fontSize, closeTo(14.5 * 0.9, 0.01));
  });

  testWidgets('评论区默认不带卡片外壳与分隔线', (tester) async {
    await tester.pumpWidget(_host(CommentTile(comment: _comment())));
    await tester.pump();

    expect(find.byType(HoboCard), findsNothing);
    expect(find.byKey(const ValueKey('comment-divider')), findsNothing);
  });

  group('紧凑操作区', () {
    testWidgets('回复入口在元信息行，点赞靠右上且 0 计数不占位', (tester) async {
      await tester.pumpWidget(
        _host(
          Column(
            children: [
              CommentTile(
                comment: _comment(),
                onReply: () {},
                onLike: () {},
                onOpenReplies: () {},
              ),
              CommentTile(
                comment: const Comment(
                  id: 'c2',
                  user: User(id: 'u9', name: '另一个人'),
                  textHtml: '赞很多的一条',
                  likes: 12345,
                ),
                onReply: () {},
                onLike: () {},
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      expect(find.text('回复'), findsNWidgets(2));
      expect(find.text('1.2万'), findsOneWidget);
      expect(find.text('赞'), findsNothing);

      final meta = find.textContaining('福建');
      expect(
        tester.getRect(find.text('回复').first).left,
        greaterThan(tester.getRect(meta).left),
      );
      final like = tester.getRect(find.text('1.2万'));
      final name = tester.getRect(find.text('另一个人'));
      expect(like.top, closeTo(name.top, 8));
      expect(like.left, greaterThan(name.left));
    });
  });

  group('楼中楼预览', () {
    const withReplies = Comment(
      id: 'c-replies',
      user: User(id: 'u1', name: '大名螳螂'),
      textHtml: '主评论正文',
      replyCount: 5,
      replies: [
        Comment(
          id: 'r1',
          user: User(id: 'u2', name: '一阵风'),
          textHtml: '第一层楼中楼',
        ),
        Comment(
          id: 'r2',
          user: User(id: 'u3', name: '第二个人'),
          textHtml: '第二层楼中楼',
        ),
      ],
    );

    testWidgets('回复正文与「共 N 条回复」都在', (tester) async {
      await tester.pumpWidget(
        _host(
          CommentTile(
            comment: withReplies,
            onOpenReplies: () {},
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('第一层楼中楼'), findsOneWidget);
      expect(find.textContaining('第二层楼中楼'), findsOneWidget);
      expect(find.text('共 5 条回复'), findsOneWidget);
      expect(find.byType(SurfaceScope), findsNothing);
      expect(find.byType(PressSurface), findsNothing);
    });

    testWidgets('只有计数、没有预览数据时退回「共 N 条回复」入口', (tester) async {
      await tester.pumpWidget(
        _host(
          CommentTile(
            comment: const Comment(
              id: 'c-count',
              user: User(id: 'u1', name: '某人'),
              textHtml: '只有计数的评论',
              replyCount: 4,
            ),
            onOpenReplies: () {},
          ),
        ),
      );
      await tester.pump();

      // 预览还没拉到：只剩入口，不会凭空多出几行。
      expect(find.text('共 4 条回复'), findsOneWidget);
      expect(find.textContaining('楼中楼'), findsNothing);
    });
  });
}
