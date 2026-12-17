// 楼中楼整页顶部的那条原评论不再内联预览，否则下面的「全部回复」会再摆一遍。
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/ui/widgets/comment_tile.dart';

Comment _parent() => const Comment(
  id: 'c1',
  user: User(id: 'u1', name: 'paratine'),
  textHtml: '细节碗是空的',
  replyCount: 3,
  replies: [
    Comment(
      id: 'r1',
      user: User(id: 'u2', name: '藤原家的小小妹红'),
      textHtml: '不能讲戒食',
    ),
  ],
);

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
  testWidgets('关掉楼中楼预览后不再显示回复正文和查看全部入口', (tester) async {
    await tester.pumpWidget(
      _host(
        CommentTile(
          comment: _parent(),
          showReplies: false,
          onOpenReplies: () {},
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('不能讲戒食'), findsNothing);
    expect(find.textContaining('查看全部'), findsNothing);
    expect(find.text('细节碗是空的'), findsOneWidget);
  });
}
