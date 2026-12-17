import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/detail_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _json(String text) {
  final decoded = jsonDecode(text);
  return {for (final e in (decoded as Map).entries) e.key.toString(): e.value};
}

const _status = Status(
  id: '100',
  mid: '100',
  textHtml: '主贴正文',
  createdAt: '',
  source: '',
  editCount: 1,
  edited: true,
  reposts: 3,
  comments: 2,
  attitudes: 6,
  user: User(id: 'u1', name: '作者'),
);

class _FakeDetailRepo extends Repo {
  _FakeDetailRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  final List<int> repostPages = [];
  final List<int> likePages = [];
  bool failRepostsOnce = false;
  bool emptyLikes = false;
  bool failCommentsMore = false;
  bool failCommentsFirst = false;
  bool singlePageComments = false;
  int commentMoreCalls = 0;
  final List<bool> commentForces = [];
  final List<bool> repostForces = [];
  final List<bool> likeForces = [];
  Status detailStatus = _status;
  Status? cachedDetailStatus;
  String? fullText;
  final List<String> fullTextIds = [];
  Completer<Status?>? detailCompleter;
  Completer<String?>? fullTextCompleter;

  @override
  Future<Status?> cachedDetail(String id) async => cachedDetailStatus;

  @override
  Future<Status?> detail(String id, {bool force = false}) async {
    final pending = detailCompleter;
    if (pending != null) return pending.future;
    return detailStatus;
  }

  @override
  Future<String?> statusFullText(String id, {bool force = false}) async {
    fullTextIds.add(id);
    final pending = fullTextCompleter;
    if (pending != null) return pending.future;
    return fullText;
  }

  @override
  Future<CommentPage> comments(
    String id, {
    required String mid,
    String uid = '',
    CommentSort sort = CommentSort.hot,
    String? maxId,
    int maxIdType = 0,
    int page = 1,
    bool force = false,
  }) async {
    commentForces.add(force);
    if (failCommentsFirst && (maxId == null || maxId.isEmpty)) {
      throw Exception('评论接口失败');
    }
    if (singlePageComments && (maxId == null || maxId.isEmpty)) {
      return parseHotCommentPage({
        'ok': 1,
        'data': {
          'data': [
            {
              'id': 'c1',
              'text': '评论内容',
              'user': {'id': 'u2', 'screen_name': '评论者'},
            },
          ],
          'max': 1,
          'max_id': '5375683826290186',
          'max_id_type': 0,
        },
      });
    }
    if (maxId != null && maxId.isNotEmpty) {
      commentMoreCalls++;
      if (failCommentsMore) throw Exception('暂无数据');
      return const CommentPage(
        [
          Comment(
            id: 'c2',
            textHtml: '更多评论',
            user: User(id: 'u6', name: '更多评论者'),
          ),
        ],
        '',
        0,
      );
    }
    return const CommentPage(
      [
        Comment(
          id: 'c1',
          textHtml: '评论内容',
          user: User(id: 'u2', name: '评论者'),
        ),
      ],
      'cursor-1',
      0,
    );
  }

  @override
  Future<FeedPage> repostTimeline(
    String id, {
    int page = 1,
    int loadedBefore = 0,
    bool force = false,
  }) async {
    repostForces.add(force);
    repostPages.add(page);
    if (failRepostsOnce) {
      failRepostsOnce = false;
      throw Exception('网络波动');
    }
    if (page == 1) {
      return FeedPage(
        const [
          Status(
            id: 'r1',
            mid: 'r1',
            textHtml: '第一条转发',
            createdAt: '',
            source: '',
            reposts: 2,
            user: User(id: 'u3', name: '转发者甲'),
          ),
        ],
        null,
        hasMore: true,
      );
    }
    return FeedPage(
      const [
        Status(
          id: 'r2',
          mid: 'r2',
          textHtml: '第二条转发',
          createdAt: '',
          source: '',
          user: User(id: 'u4', name: '转发者乙'),
        ),
      ],
      null,
      hasMore: false,
    );
  }

  @override
  Future<List<User>> statusLikes(
    String id, {
    int page = 1,
    bool force = false,
  }) async {
    likeForces.add(force);
    likePages.add(page);
    if (emptyLikes) return const [];
    if (page == 1) {
      return const [
        User(id: 'u5', name: '点赞者甲', followers: 5, statuses: 2),
      ];
    }
    return const [];
  }
}

void main() {
  group('转发/点赞列表解析', () {
    test('parseRepostPage 解析转发条目、raw_text 兜底并去掉原博块', () {
      final page = parseRepostPage(
        _json('''
        {
          "ok": 1,
          "data": {
            "total": 25,
            "data": [
              {
                "id": "1001",
                "text": "我的转发",
                "created_at": "Tue Dec 15 10:00:00 +0800 2026",
                "source": "来自 iPhone",
                "reposts_count": 2,
                "user": {"id": "9", "screen_name": "甲"},
                "retweeted_status": {
                  "id": "1",
                  "text": "原博",
                  "user": {"id": "1", "screen_name": "原博主"}
                }
              },
              {
                "id": "1002",
                "raw_text": "纯转发",
                "created_at": "Tue Dec 15 09:00:00 +0800 2026",
                "user": {"id": "10", "screen_name": "乙"}
              }
            ]
          }
        }
        '''),
      );
      expect(page.items.length, 2);
      expect(page.items[0].plainText, '我的转发');
      expect(page.items[0].user?.name, '甲');
      expect(page.items[0].reposts, 2);
      expect(page.items[0].retweeted, isNull);
      expect(page.items[1].plainText, '纯转发');
      expect(page.hasMore, isTrue);

      final lastPage = parseRepostPage(
        _json('''
        {
          "ok": 1,
          "data": {
            "total": 25,
            "data": [
              {"id": "1003", "text": "最后一条", "user": {"id": "11", "screen_name": "丙"}}
            ]
          }
        }
        '''),
        page: 3,
        loadedBefore: 24,
      );
      expect(lastPage.items.single.plainText, '最后一条');
      expect(lastPage.hasMore, isFalse);
    });

    test('parseRepostPage 无 total 时按短页收尾，空数据返回空页', () {
      final shortPage = parseRepostPage(
        _json('''
        {
          "ok": 1,
          "data": {
            "data": [
              {"id": "1", "text": "只有一条", "user": {"id": "1", "screen_name": "甲"}}
            ]
          }
        }
        '''),
      );
      expect(shortPage.items.length, 1);
      expect(shortPage.hasMore, isFalse);

      final empty = parseRepostPage(_json('{"ok": 1, "data": {"data": []}}'));
      expect(empty.items, isEmpty);
      expect(empty.hasMore, isFalse);
    });

    test('parseStatusLikes 解析 user 并去重，兼容顶层 attitudes 包装', () {
      final users = parseStatusLikes(
        _json('''
        {
          "ok": 1,
          "data": {
            "data": [
              {
                "user": {
                  "id": "1",
                  "screen_name": "A",
                  "followers_count": 12,
                  "verified": true
                }
              },
              {"user": {"id": "1", "screen_name": "A"}},
              {"user": {"id": "2", "screen_name": "B"}},
              {"foo": "bar"}
            ]
          }
        }
        '''),
      );
      expect(users.map((u) => u.id).toList(), ['1', '2']);
      expect(users.first.name, 'A');
      expect(users.first.followers, 12);
      expect(users.first.verified, isTrue);

      final legacy = parseStatusLikes(
        _json('''
        {"ok": 1, "attitudes": [{"user": {"id": "3", "screen_name": "C"}}]}
        '''),
      );
      expect(legacy.single.name, 'C');
    });
  });

  group('详情页互动列表', () {
    late Directory tmp;
    late Settings settings;
    late Store store;
    late FollowTags tags;
    late _FakeDetailRepo repo;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      tmp = Directory.systemTemp.createTempSync('hobo_detail_engagement_');
      settings = Settings(prefs);
      store = await Store.open(tmp);
      tags = FollowTags(store);
      repo = _FakeDetailRepo(store: store, settings: settings, followTags: tags);
    });

    tearDown(() {
      repo.dispose();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    Widget host(
      Widget child, {
      GlobalKey<NavigatorState>? navigatorKey,
    }) => MultiProvider(
      providers: [
        Provider<Store>.value(value: store),
        ChangeNotifierProvider<Settings>.value(value: settings),
        ChangeNotifierProvider<FollowTags>.value(value: tags),
        ChangeNotifierProvider<Repo>.value(value: repo),
      ],
      child: MediaQuery(
        data: const MediaQueryData(
          size: Size(412, 915),
          padding: EdgeInsets.only(top: 44, bottom: 24),
          viewPadding: EdgeInsets.only(top: 44, bottom: 24),
        ),
        child: PrismApp(
          navigatorKey: navigatorKey,
          theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: const Size(412, 915),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: child,
        ),
      ),
    );

    testWidgets('移除编辑卡片，转发/评论/赞三栏可切换与分页', (tester) async {
      await tester.pumpWidget(
        host(
          const DetailPage(statusId: '100', mid: '100', status: _status),
        ),
      );
      await tester.pumpAndSettle();

      // 编辑记录入口卡片已删除，右上角「已编辑」胶囊仍在。
      expect(find.textContaining('查看编辑历史'), findsNothing);
      expect(find.text('已编辑'), findsOneWidget);
      // 卡片操作栏已收进底部操作条：转发/评论/赞计数只在胶囊出现一次，卡片内不再有收藏文字按钮。
      expect(find.text('写评论…'), findsOneWidget);
      expect(find.byTooltip('转发'), findsOneWidget);
      expect(find.byTooltip('赞'), findsOneWidget);
      expect(find.byTooltip('收藏'), findsOneWidget);
      expect(find.text('转发 3'), findsOneWidget);
      expect(find.text('收藏'), findsNothing);
      // 默认停在评论栏。
      expect(find.text('评论内容'), findsOneWidget);
      expect(find.text('按热度'), findsOneWidget);

      final tabs = find.byKey(const ValueKey('detail-engagement-tabs'));
      expect(tabs, findsOneWidget);
      final commentTabsWidth = tester.getSize(tabs).width;
      expect(
        find.descendant(of: tabs, matching: find.text('转发 3')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tabs, matching: find.text('评论 2')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tabs, matching: find.text('赞 6')),
        findsOneWidget,
      );

      // 切到转发：懒加载第一页，排序入口只在评论栏出现。
      await tester.tap(
        find.descendant(of: tabs, matching: find.text('转发 3')),
      );
      await tester.pumpAndSettle();
      expect(repo.repostPages, [1]);
      expect(find.text('第一条转发'), findsOneWidget);
      expect(find.text('第二条转发'), findsNothing);
      expect(find.text('按热度').hitTestable(), findsNothing);
      expect(tester.getSize(tabs).width, closeTo(commentTabsWidth, 0.01));
      expect(find.text('加载更多转发'), findsOneWidget);

      await tester.tap(find.text('加载更多转发'));
      await tester.pumpAndSettle();
      expect(repo.repostPages, [1, 2]);
      expect(find.text('第二条转发'), findsOneWidget);
      expect(
        find.text('没有更多转发了', skipOffstage: false),
        findsOneWidget,
      );

      // 切到赞：懒加载点赞用户并续页。
      await tester.tap(
        find.descendant(of: tabs, matching: find.text('赞 6')),
      );
      await tester.pumpAndSettle();
      expect(repo.likePages, [1]);
      expect(find.text('点赞者甲'), findsOneWidget);
      expect(tester.getSize(tabs).width, closeTo(commentTabsWidth, 0.01));
      expect(find.text('加载更多点赞用户'), findsOneWidget);

      await tester.tap(find.text('加载更多点赞用户'));
      await tester.pumpAndSettle();
      expect(repo.likePages, [1, 2]);
      expect(
        find.text('没有更多点赞用户了', skipOffstage: false),
        findsOneWidget,
      );

      // 切回评论：列表、排序入口都恢复。
      await tester.tap(
        find.descendant(of: tabs, matching: find.text('评论 2')),
      );
      await tester.pumpAndSettle();
      expect(find.text('评论内容'), findsOneWidget);
      expect(find.text('按热度'), findsOneWidget);
    });

    testWidgets('转发加载失败可重试，点赞为空显示空态', (tester) async {
      repo.failRepostsOnce = true;
      repo.emptyLikes = true;
      await tester.pumpWidget(
        host(
          const DetailPage(statusId: '100', mid: '100', status: _status),
        ),
      );
      await tester.pumpAndSettle();

      final tabs = find.byKey(const ValueKey('detail-engagement-tabs'));
      await tester.tap(
        find.descendant(of: tabs, matching: find.text('转发 3')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('网络波动'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);

      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(repo.repostPages, [1, 1]);
      expect(find.text('第一条转发'), findsOneWidget);

      await tester.tap(
        find.descendant(of: tabs, matching: find.text('赞 6')),
      );
      await tester.pumpAndSettle();
      expect(find.text('还没有人赞'), findsOneWidget);
    });

    testWidgets('主楼长微博在详情页自动回源全文', (tester) async {
      const truncated = Status(
        id: '100',
        mid: '100',
        textHtml: '截断预览...<a href="/status/100">全文</a>',
        createdAt: '',
        source: '',
        user: User(id: 'u1', name: '作者'),
      );
      repo.detailStatus = truncated;
      repo.fullText = '这是完整的微博正文内容';
      await tester.pumpWidget(
        host(
          const DetailPage(statusId: '100', mid: '100', status: truncated),
        ),
      );
      await tester.pumpAndSettle();
      expect(repo.fullTextIds, contains('100'));
      expect(
        find.textContaining('这是完整的微博正文内容', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('正在展开全文…'), findsNothing);
      expect(find.text('重新加载全文'), findsNothing);
    });

    testWidgets('主楼 span.expand 截断预览也会自动回源全文', (tester) async {
      const truncated = Status(
        id: '100',
        mid: '100',
        textHtml: '截断预览 ​ ...<span class="expand">展开</span>',
        createdAt: '',
        source: '',
        user: User(id: 'u1', name: '作者'),
      );
      repo.detailStatus = truncated;
      repo.fullText = 'span 标记展开后的完整正文';
      await tester.pumpWidget(
        host(
          const DetailPage(statusId: '100', mid: '100', status: truncated),
        ),
      );
      await tester.pumpAndSettle();
      expect(repo.fullTextIds, contains('100'));
      expect(
        find.textContaining('span 标记展开后的完整正文', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('查看全文'), findsNothing);
    });

    testWidgets('详情页主楼全文回源失败显示重新加载全文并可重试', (tester) async {
      const truncated = Status(
        id: '100',
        mid: '100',
        textHtml: '截断预览...<a href="/status/100">全文</a>',
        createdAt: '',
        source: '',
        user: User(id: 'u1', name: '作者'),
      );
      repo.detailStatus = truncated;
      repo.fullText = null;
      await tester.pumpWidget(
        host(
          const DetailPage(statusId: '100', mid: '100', status: truncated),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('重新加载全文'), findsOneWidget);
      // 模型保留原始 textHtml 的预览标记，只在展示层清洗原生「全文」链接。
      final card = tester.widget<StatusCard>(find.byType(StatusCard).first);
      expect(card.status.textHtml, contains('全文'));

      repo.fullText = '重试后的完整正文内容';
      await tester.tap(find.text('重新加载全文'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('重试后的完整正文内容', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('重新加载全文'), findsNothing);
    });

    testWidgets('详情页引用原博全文回源后回写父级状态供复制分享使用', (tester) async {
      const originalPreview = Status(
        id: '200',
        mid: '200',
        textHtml: '原博预览...<a href="/status/200">全文</a>',
        createdAt: '',
        source: '',
        user: User(id: 'u2', name: '原博主'),
      );
      const repost = Status(
        id: '100',
        mid: '100',
        textHtml: '转发正文',
        createdAt: '',
        source: '',
        user: User(id: 'u1', name: '转发者'),
        retweeted: originalPreview,
      );
      repo.detailStatus = repost;
      repo.fullText = '完整的原博正文';
      await tester.pumpWidget(
        host(
          const DetailPage(statusId: '100', mid: '100', status: repost),
        ),
      );
      await tester.pumpAndSettle();
      expect(repo.fullTextIds, contains('200'));
      final card = tester.widget<StatusCard>(find.byType(StatusCard).first);
      expect(card.status.retweeted?.textHtml, '完整的原博正文');
    });

    testWidgets('评论首屏失败展示错误可重试，且详情互动列表始终强制回源', (tester) async {
      repo.failCommentsFirst = true;
      await tester.pumpWidget(
        host(
          const DetailPage(statusId: '100', mid: '100', status: _status),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('还没有评论'), findsNothing);
      expect(find.textContaining('评论接口失败'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);

      repo.failCommentsFirst = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('评论内容'), findsOneWidget);

      final tabs = find.byKey(const ValueKey('detail-engagement-tabs'));
      await tester.tap(
        find.descendant(of: tabs, matching: find.text('转发 3')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('加载更多转发'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: tabs, matching: find.text('赞 6')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('加载更多点赞用户'));
      await tester.pumpAndSettle();

      expect(repo.commentForces, isNotEmpty);
      expect(repo.commentForces.every((force) => force), isTrue);
      expect(repo.repostForces, isNotEmpty);
      expect(repo.repostForces.every((force) => force), isTrue);
      expect(repo.likeForces, isNotEmpty);
      expect(repo.likeForces.every((force) => force), isTrue);
    });

    testWidgets('加载更多评论失败保留按钮，成功后追加评论并收尾', (tester) async {
      repo.failCommentsMore = true;
      await tester.pumpWidget(
        host(
          const DetailPage(statusId: '100', mid: '100', status: _status),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('评论内容'), findsOneWidget);
      expect(find.text('加载更多评论'), findsOneWidget);

      await tester.tap(find.text('加载更多评论'));
      await tester.pumpAndSettle();
      expect(repo.commentMoreCalls, 1);
      // 请求失败不能被当成「没有更多评论了」。
      expect(find.text('加载更多评论'), findsOneWidget);
      expect(find.text('没有更多评论了', skipOffstage: false), findsNothing);

      repo.failCommentsMore = false;
      await tester.tap(find.text('加载更多评论'));
      await tester.pumpAndSettle();
      expect(repo.commentMoreCalls, 2);
      expect(find.text('更多评论'), findsOneWidget);
      expect(
        find.text('没有更多评论了', skipOffstage: false),
        findsOneWidget,
      );
    });

    testWidgets('只有一页热门评论时首屏直接显示没有更多评论了', (tester) async {
      repo.singlePageComments = true;
      await tester.pumpWidget(
        host(
          const DetailPage(statusId: '100', mid: '100', status: _status),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('评论内容'), findsOneWidget);
      expect(find.text('加载更多评论'), findsNothing);
      expect(
        find.text('没有更多评论了', skipOffstage: false),
        findsOneWidget,
      );
    });

    testWidgets('长微博全文回源期间不提前铺配图、无 AnimatedSize，且并行全文不被截断详情覆盖', (
      tester,
    ) async {
      const pic = Pic(thumb: '', large: '', width: 800, height: 600);
      const truncated = Status(
        id: '100',
        mid: '100',
        textHtml: '截断预览...<a href="/status/100">全文</a>',
        createdAt: '',
        source: '',
        user: User(id: 'u1', name: '作者'),
        media: [StatusMedia.pic(pic)],
      );
      final detailCompleter = Completer<Status?>();
      final fullTextCompleter = Completer<String?>();
      repo.detailCompleter = detailCompleter;
      repo.fullTextCompleter = fullTextCompleter;

      await tester.pumpWidget(
        host(
          const DetailPage(statusId: '100', mid: '100', status: truncated),
        ),
      );
      await tester.pump();

      // 全文尚未就位：并行请求已发出，不提前渲染配图，且主贴不含 AnimatedSize。
      expect(repo.fullTextIds, contains('100'));
      expect(find.text('正在展开全文…'), findsOneWidget);
      expect(find.byType(StatusMediaView), findsNothing);
      expect(
        find.descendant(
          of: find.byType(StatusCard),
          matching: find.byType(AnimatedSize),
        ),
        findsNothing,
      );

      // 全文先返回：正文与配图同帧出现。
      fullTextCompleter.complete('这是完整的长微博正文内容');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('这是完整的长微博正文内容', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('正在展开全文…'), findsNothing);
      expect(find.byType(StatusMediaView), findsOneWidget);

      // 详情接口稍后返回截断版：不得覆盖已展开的完整正文。
      detailCompleter.complete(truncated);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('这是完整的长微博正文内容', findRichText: true),
        findsOneWidget,
      );
      expect(find.byType(StatusMediaView), findsOneWidget);
    });

    testWidgets('长微博推入详情路由时由 ArrivalHold 等全文就位后再滑出', (tester) async {
      const pic = Pic(thumb: '', large: '', width: 800, height: 600);
      const truncated = Status(
        id: '100',
        mid: '100',
        textHtml: '截断预览...<a href="/status/100">全文</a>',
        createdAt: '',
        source: '',
        user: User(id: 'u1', name: '作者'),
        media: [StatusMedia.pic(pic)],
      );
      final detailCompleter = Completer<Status?>();
      final fullTextCompleter = Completer<String?>();
      repo.detailCompleter = detailCompleter;
      repo.fullTextCompleter = fullTextCompleter;

      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        host(const SizedBox.shrink(), navigatorKey: navKey),
      );
      await tester.pumpAndSettle();

      late CardPageRoute<void> route;
      route = CardPageRoute<void>(
        builder: (_) =>
            const DetailPage(statusId: '100', mid: '100', status: truncated),
      );
      unawaited(navKey.currentState!.push(route));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // 100ms 时全文尚未返回，ArrivalHold 把路由转场按在 0。
      expect(route.animation!.value, 0.0);

      fullTextCompleter.complete('推入前已经就位的完整正文');
      detailCompleter.complete(truncated);
      await tester.pumpAndSettle();

      expect(route.animation!.value, 1.0);
      expect(
        find.textContaining('推入前已经就位的完整正文', findRichText: true),
        findsOneWidget,
      );
      expect(find.byType(StatusMediaView), findsOneWidget);
    });
  });
}
