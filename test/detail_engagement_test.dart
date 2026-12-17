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
import 'package:hobo/ui/pages/vote_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/feed_list.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:hobo/ui/widgets/vote_card.dart';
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
  int detailCalls = 0;
  Status? cachedDetailStatus;
  Status? desktopDetailStatus;
  Object? desktopDetailError;
  int desktopDetailCalls = 0;
  Completer<Status?>? desktopDetailCompleter;
  String? resolvedShortUrl;
  VoteInfo? fetchedVote;
  String? fetchedVoteId;
  VoteInfo? castVoteResult;
  int castVoteCalls = 0;
  String? lastCastVoteId;
  Comment? customComment;
  Status? customRepost;
  String? fullText;
  final List<String> fullTextIds = [];
  Completer<Status?>? detailCompleter;
  Completer<String?>? fullTextCompleter;

  @override
  Future<Status?> cachedDetail(String id) async => cachedDetailStatus;

  @override
  Future<Status?> detail(String id, {bool force = false}) async {
    detailCalls++;
    final pending = detailCompleter;
    if (pending != null) return pending.future;
    return detailStatus;
  }

  @override
  Future<Status?> desktopDetail(String id, {bool force = false}) async {
    desktopDetailCalls++;
    final pending = desktopDetailCompleter;
    if (pending != null) return pending.future;
    final error = desktopDetailError;
    if (error != null) throw error;
    return desktopDetailStatus;
  }

  @override
  Future<String> resolveShortUrl(String url) async => resolvedShortUrl ?? url;

  @override
  Future<VoteInfo> fetchVote(String voteId, {bool force = false}) async {
    fetchedVoteId = voteId;
    final vote = fetchedVote;
    if (vote == null) throw Exception('没有投票数据');
    return vote;
  }

  @override
  Future<VoteInfo> castVote(
    String voteId,
    List<String> optionIds,
    String sk,
  ) async {
    castVoteCalls++;
    lastCastVoteId = voteId;
    final result = castVoteResult ?? fetchedVote;
    if (result == null) throw Exception('没有投票数据');
    return result;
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
    return CommentPage(
      [
        customComment ??
            const Comment(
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
      final custom = customRepost;
      if (custom != null) {
        return FeedPage([custom], null, hasMore: false);
      }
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

    testWidgets('投票微博缺投票数据时由网页版详情补齐并展示内联投票卡片', (tester) async {
      final expireAt = DateTime.now().add(const Duration(days: 6, hours: 2));
      const author = User(id: 'u1', name: '皮肤科杨希川教授');
      const mobile = Status(
        id: '100',
        mid: '100',
        textHtml:
            "口服螺内酯，以下不正确的是？（多选题） <a href='http://t.cn/AXQxNqnS'>网页链接</a>",
        createdAt: '',
        source: '',
        user: author,
        isVote: true,
      );
      final vote = VoteInfo(
        id: '2026_12263366_-_60e43e',
        title: '口服螺内酯，以下说法不正确的是？',
        isMultiSelect: true,
        maxSelect: 2,
        partNum: 17,
        expireAt: expireAt,
        author: author,
        options: const [
          VoteOption(id: '1', title: '可以治疗男性雄激素性脱发'),
          VoteOption(id: '2', title: '可以治疗女性痤疮'),
          VoteOption(id: '3', title: '可以治疗女性雄激素性脱发'),
          VoteOption(id: '4', title: '可以妊娠期使用'),
        ],
      );
      repo.detailStatus = mobile;
      repo.desktopDetailStatus = Status(
        id: '100',
        mid: '100',
        textHtml: '口服螺内酯，以下不正确的是？（多选题）',
        createdAt: '',
        source: '',
        user: author,
        isVote: true,
        voteId: '2026_12263366_-_60e43e',
        voteInfo: vote,
      );
      repo.fetchedVote = vote;

      await tester.pumpWidget(
        host(
          const DetailPage(statusId: '100', mid: '100', status: mobile),
        ),
      );
      await tester.pumpAndSettle();

      expect(repo.desktopDetailCalls, 1);
      expect(find.byType(VoteCard), findsOneWidget);
      // 投票面板嵌在同一张 StatusCard 里，不再单独拆第二张卡。
      expect(
        find.ancestor(
          of: find.byType(VoteCard),
          matching: find.byType(StatusCard),
        ),
        findsOneWidget,
      );
      expect(find.text('参与投票'), findsNothing);
      expect(find.text('口服螺内酯，以下说法不正确的是？'), findsOneWidget);
      expect(find.text('@皮肤科杨希川教授 创建'), findsOneWidget);
      expect(find.text('可以治疗男性雄激素性脱发'), findsOneWidget);
      expect(find.text('可以治疗女性痤疮'), findsOneWidget);
      expect(find.text('17人参与'), findsOneWidget);
      expect(find.text('还有 6 天结束'), findsOneWidget);
      // 卡片已展示，正文里的「网页链接」投票短链被过滤掉。
      expect(
        find.textContaining('网页链接', findRichText: true),
        findsNothing,
      );

      await tester.tap(find.text('可以治疗女性痤疮'));
      await tester.pumpAndSettle();
      expect(find.byType(VotePage), findsOneWidget);
      expect(repo.fetchedVoteId, '2026_12263366_-_60e43e');
    });

    testWidgets('网页版详情失败时仍显示参与投票入口', (tester) async {
      const mobile = Status(
        id: '100',
        mid: '100',
        textHtml: "投票 <a href='http://t.cn/AXQxNqnS'>网页链接</a>",
        createdAt: '',
        source: '',
        isVote: true,
      );
      repo.detailStatus = mobile;
      repo.desktopDetailStatus = null;

      await tester.pumpWidget(
        host(
          const DetailPage(statusId: '100', mid: '100', status: mobile),
        ),
      );
      await tester.pumpAndSettle();

      expect(repo.desktopDetailCalls, 1);
      expect(find.text('参与投票'), findsOneWidget);
      expect(find.byType(VoteCard), findsNothing);
      // 卡片拿不到时保留正文里的投票短链作为兜底入口。
      expect(
        find.textContaining('网页链接', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('无预填时先显示正文与参与投票入口，网页版详情随后补齐内联卡片', (tester) async {
      const mobile = Status(
        id: '100',
        mid: '100',
        textHtml: '投票正文',
        createdAt: '',
        source: '',
        isVote: true,
      );
      final desktopCompleter = Completer<Status?>();
      repo.detailStatus = mobile;
      repo.desktopDetailCompleter = desktopCompleter;

      await tester.pumpWidget(
        host(const DetailPage(statusId: '100', mid: '100')),
      );
      await tester.pump();
      await tester.pump();

      // 网页版详情还挂着：正文与兜底入口已经显示，不卡在整页 loading。
      expect(
        find.textContaining('投票正文', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('参与投票'), findsOneWidget);
      expect(find.byType(VoteCard), findsNothing);

      desktopCompleter.complete(
        Status(
          id: '100',
          mid: '100',
          textHtml: '投票正文',
          createdAt: '',
          source: '',
          isVote: true,
          voteId: 'v1',
          voteInfo: const VoteInfo(
            id: 'v1',
            title: '补回来的投票',
            partNum: 5,
            options: [VoteOption(id: '1', title: '选项一')],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(VoteCard), findsOneWidget);
      expect(find.text('补回来的投票'), findsOneWidget);
      expect(find.text('参与投票'), findsNothing);
    });

    testWidgets('预填的投票数据在网页版详情失败时不被移动端结果覆盖', (tester) async {
      const vote = VoteInfo(
        id: 'v1',
        title: '预填投票',
        partNum: 9,
        options: [VoteOption(id: '1', title: '选项一')],
      );
      const prefill = Status(
        id: '100',
        mid: '100',
        textHtml: '投票正文',
        createdAt: '',
        source: '',
        isVote: true,
        voteId: 'v1',
        voteInfo: vote,
      );
      const mobile = Status(
        id: '100',
        mid: '100',
        textHtml: '投票正文',
        createdAt: '',
        source: '',
        isVote: true,
      );
      repo.detailStatus = mobile;
      repo.desktopDetailError = Exception('网页版失败');

      await tester.pumpWidget(
        host(const DetailPage(statusId: '100', mid: '100', status: prefill)),
      );
      await tester.pumpAndSettle();

      // 预填不代表新鲜：仍会尝试回源，失败才保留预填数据。
      expect(repo.desktopDetailCalls, 1);
      expect(find.byType(VoteCard), findsOneWidget);
      expect(find.text('预填投票'), findsOneWidget);
      expect(find.text('参与投票'), findsNothing);
    });

    testWidgets('预填的旧投票数据在网页版详情成功后更新', (tester) async {
      const oldVote = VoteInfo(
        id: 'v1',
        title: '旧标题',
        partNum: 17,
        options: [VoteOption(id: '1', title: '选项一')],
      );
      const prefill = Status(
        id: '100',
        mid: '100',
        textHtml: '投票正文',
        createdAt: '',
        source: '',
        isVote: true,
        voteId: 'v1',
        voteInfo: oldVote,
      );
      const mobile = Status(
        id: '100',
        mid: '100',
        textHtml: '投票正文',
        createdAt: '',
        source: '',
        isVote: true,
      );
      repo.detailStatus = mobile;
      repo.desktopDetailStatus = const Status(
        id: '100',
        mid: '100',
        textHtml: '投票正文',
        createdAt: '',
        source: '',
        isVote: true,
        voteId: 'v1',
        voteInfo: VoteInfo(
          id: 'v1',
          title: '新标题',
          partNum: 18,
          options: [VoteOption(id: '1', title: '选项一')],
        ),
      );

      await tester.pumpWidget(
        host(const DetailPage(statusId: '100', mid: '100', status: prefill)),
      );
      await tester.pumpAndSettle();

      expect(repo.desktopDetailCalls, 1);
      expect(find.byType(VoteCard), findsOneWidget);
      expect(find.text('新标题'), findsOneWidget);
      expect(find.text('18人参与'), findsOneWidget);
      expect(find.text('17人参与'), findsNothing);
    });

    testWidgets('投票页回传结果后详情页内联卡片即时更新', (tester) async {
      final expireAt = DateTime.now().add(const Duration(days: 6, hours: 2));
      const author = User(id: 'u1', name: '皮肤科杨希川教授');
      const mobile = Status(
        id: '100',
        mid: '100',
        textHtml: '投票正文',
        createdAt: '',
        source: '',
        user: author,
        isVote: true,
      );
      final vote = VoteInfo(
        id: 'v1',
        title: '投票标题',
        sk: 'sk',
        isMultiSelect: true,
        maxSelect: 2,
        partNum: 17,
        expireAt: expireAt,
        author: author,
        options: const [
          VoteOption(id: '1', title: '选项一'),
          VoteOption(id: '2', title: '选项二'),
        ],
      );
      repo.detailStatus = mobile;
      repo.desktopDetailStatus = Status(
        id: '100',
        mid: '100',
        textHtml: '投票正文',
        createdAt: '',
        source: '',
        user: author,
        isVote: true,
        voteId: 'v1',
        voteInfo: vote,
      );
      repo.fetchedVote = vote;
      repo.castVoteResult = VoteInfo(
        id: 'v1',
        title: '投票标题',
        sk: 'sk',
        isMultiSelect: true,
        maxSelect: 2,
        partNum: 18,
        expireAt: expireAt,
        author: author,
        parted: true,
        options: const [
          VoteOption(id: '1', title: '选项一', partNum: '8', partRatio: 44),
          VoteOption(
            id: '2',
            title: '选项二',
            partNum: '10',
            partRatio: 56,
            selected: true,
          ),
        ],
      );

      await tester.pumpWidget(
        host(const DetailPage(statusId: '100', mid: '100', status: mobile)),
      );
      await tester.pumpAndSettle();
      expect(find.text('17人参与'), findsOneWidget);

      await tester.tap(find.text('选项二'));
      await tester.pumpAndSettle();
      expect(find.byType(VotePage), findsOneWidget);

      await tester.tap(find.text('选项二'));
      await tester.pump();
      await tester.tap(
        find.ancestor(
          of: find.text('投票'),
          matching: find.byType(TextButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(repo.castVoteCalls, 1);
      // 已投票结果态：选项显示比例与票数，且不出现无界宽度布局异常。
      expect(tester.takeException(), isNull);
      expect(find.text('56% · 10'), findsOneWidget);
      final bars = find.byType(FractionallySizedBox);
      expect(bars, findsNWidgets(2));
      final firstBarWidth = tester.getSize(bars.at(0)).width;
      final secondBarWidth = tester.getSize(bars.at(1)).width;
      expect(firstBarWidth, greaterThan(0));
      expect(secondBarWidth / firstBarWidth, closeTo(56 / 44, 0.08));

      Navigator.of(tester.element(find.byType(VotePage))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(VoteCard), findsOneWidget);
      expect(find.text('18人参与'), findsOneWidget);
      expect(find.text('56% · 10'), findsOneWidget);
    });

    testWidgets('投票卡片缺失时正文投票短链仍可进投票页，回传后卡片出现并隐藏链接', (tester) async {
      const author = User(id: 'u1', name: '皮肤科杨希川教授');
      final vote = VoteInfo(
        id: 'v1',
        title: '投票标题',
        sk: 'sk',
        partNum: 17,
        author: author,
        options: const [
          VoteOption(id: '1', title: '选项一'),
          VoteOption(id: '2', title: '选项二'),
        ],
      );
      const status = Status(
        id: '100',
        mid: '100',
        textHtml: "投票正文 <a href='http://t.cn/AXQxNqnS'>网页链接</a>",
        createdAt: '',
        source: '',
        user: author,
        isVote: true,
        voteId: 'v1',
      );
      repo.detailStatus = status;
      repo.desktopDetailStatus = null;
      repo.resolvedShortUrl =
          'https://vote.weibo.com/h5/index/index?vote_id=v1';
      repo.fetchedVote = vote;
      repo.castVoteResult = VoteInfo(
        id: 'v1',
        title: '投票标题',
        sk: 'sk',
        partNum: 18,
        author: author,
        parted: true,
        options: const [
          VoteOption(id: '1', title: '选项一', partNum: '8', partRatio: 44),
          VoteOption(
            id: '2',
            title: '选项二',
            partNum: '10',
            partRatio: 56,
            selected: true,
          ),
        ],
      );

      await tester.pumpWidget(
        host(const DetailPage(statusId: '100', mid: '100', status: status)),
      );
      await tester.pumpAndSettle();
      expect(find.text('参与投票'), findsOneWidget);
      expect(
        find.textContaining('网页链接', findRichText: true),
        findsOneWidget,
      );

      await tester.tapOnText(find.textRange.ofSubstring('网页链接'));
      await tester.pumpAndSettle();
      expect(find.byType(VotePage), findsOneWidget);

      await tester.tap(find.text('选项二'));
      await tester.pump();
      await tester.tap(
        find.ancestor(
          of: find.text('投票'),
          matching: find.byType(TextButton),
        ),
      );
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(VotePage))).pop();
      await tester.pumpAndSettle();

      expect(find.byType(VoteCard), findsOneWidget);
      expect(find.text('18人参与'), findsOneWidget);
      expect(
        find.textContaining('网页链接', findRichText: true),
        findsNothing,
      );
    });

    testWidgets('晚到的网页版投票响应不会覆盖刚投票回传的结果', (tester) async {
      const author = User(id: 'u1', name: '皮肤科杨希川教授');
      final desktopCompleter = Completer<Status?>();
      final vote = VoteInfo(
        id: 'v1',
        title: '投票标题',
        sk: 'sk',
        partNum: 17,
        author: author,
        options: const [
          VoteOption(id: '1', title: '选项一'),
          VoteOption(id: '2', title: '选项二'),
        ],
      );
      const mobile = Status(
        id: '100',
        mid: '100',
        textHtml: '投票正文',
        createdAt: '',
        source: '',
        user: author,
        isVote: true,
        voteId: 'v1',
      );
      repo.detailStatus = mobile;
      repo.desktopDetailCompleter = desktopCompleter;
      repo.fetchedVote = vote;
      repo.castVoteResult = VoteInfo(
        id: 'v1',
        title: '投票标题',
        sk: 'sk',
        partNum: 18,
        author: author,
        parted: true,
        options: const [
          VoteOption(id: '1', title: '选项一'),
          VoteOption(id: '2', title: '选项二', selected: true),
        ],
      );

      await tester.pumpWidget(
        host(const DetailPage(statusId: '100', mid: '100', status: mobile)),
      );
      await tester.pump();
      expect(find.text('参与投票'), findsOneWidget);

      await tester.tap(find.text('参与投票'));
      await tester.pumpAndSettle();
      expect(find.byType(VotePage), findsOneWidget);
      await tester.tap(find.text('选项二'));
      await tester.pump();
      await tester.tap(
        find.ancestor(
          of: find.text('投票'),
          matching: find.byType(TextButton),
        ),
      );
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(VotePage))).pop();
      await tester.pumpAndSettle();
      expect(find.text('18人参与'), findsOneWidget);

      // 投票前发出的网页版响应现在才回来：不得把卡片改回 17 人。
      desktopCompleter.complete(
        Status(
          id: '100',
          mid: '100',
          textHtml: '投票正文',
          createdAt: '',
          source: '',
          user: author,
          isVote: true,
          voteId: 'v1',
          voteInfo: vote,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('18人参与'), findsOneWidget);
      expect(find.text('17人参与'), findsNothing);
    });

    testWidgets('投票后下拉刷新不会回退到旧预填快照', (tester) async {
      const oldVote = VoteInfo(
        id: 'v1',
        title: '投票标题',
        sk: 'sk',
        partNum: 17,
        options: [VoteOption(id: '1', title: '选项一')],
      );
      const prefill = Status(
        id: '100',
        mid: '100',
        textHtml: '投票正文',
        createdAt: '',
        source: '',
        isVote: true,
        voteId: 'v1',
        voteInfo: oldVote,
      );
      const mobile = Status(
        id: '100',
        mid: '100',
        textHtml: '投票正文',
        createdAt: '',
        source: '',
        isVote: true,
      );
      repo.detailStatus = mobile;
      repo.desktopDetailStatus = null;
      repo.fetchedVote = oldVote;
      repo.castVoteResult = const VoteInfo(
        id: 'v1',
        title: '投票标题',
        sk: 'sk',
        partNum: 18,
        options: [VoteOption(id: '1', title: '选项一')],
      );

      await tester.pumpWidget(
        host(const DetailPage(statusId: '100', mid: '100', status: prefill)),
      );
      await tester.pumpAndSettle();
      expect(find.text('17人参与'), findsOneWidget);

      await tester.tap(find.text('选项一'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('选项一'));
      await tester.pump();
      await tester.tap(
        find.ancestor(
          of: find.text('投票'),
          matching: find.byType(TextButton),
        ),
      );
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(VotePage))).pop();
      await tester.pumpAndSettle();
      expect(find.text('18人参与'), findsOneWidget);

      final beforeRefresh = repo.detailCalls;
      await tester.drag(
        find.byType(CustomScrollView).first,
        const Offset(0, 220),
      );
      await tester.pumpAndSettle();
      expect(repo.detailCalls, greaterThan(beforeRefresh));
      expect(find.text('18人参与'), findsOneWidget);
      expect(find.text('17人参与'), findsNothing);
    });

    testWidgets('信息流列表卡片按需补投票数据并把投票面板内嵌在卡片里', (tester) async {
      const author = User(id: 'u1', name: '皮肤科杨希川教授');
      const mobile = Status(
        id: '100',
        mid: '100',
        textHtml:
            "你认为以下哪种食物不会加重痘痘？ <a href='http://t.cn/AXQxNqnS'>网页链接</a>",
        createdAt: '',
        source: '',
        user: author,
        isVote: true,
      );
      final vote = VoteInfo(
        id: 'v1',
        title: '以下哪种食物不会加重痘痘？',
        partNum: 171,
        author: author,
        options: const [
          VoteOption(id: '1', title: '煎牛排'),
          VoteOption(id: '2', title: '重庆火锅'),
        ],
      );
      repo.desktopDetailStatus = Status(
        id: '100',
        mid: '100',
        textHtml: mobile.textHtml,
        createdAt: '',
        source: '',
        user: author,
        isVote: true,
        voteId: 'v1',
        voteInfo: vote,
      );
      repo.fetchedVote = vote;
      final controller = FeedController((cursor, {required force}) async {
        return const FeedPage([], null, hasMore: false);
      });
      addTearDown(controller.dispose);
      controller.restore(const [mobile], atEnd: true);
      var openedDetail = 0;

      await tester.pumpWidget(
        host(
          StatusList(
            controller: controller,
            onOpenStatus: (_) => openedDetail++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(repo.desktopDetailCalls, 1);
      expect(find.byType(VoteCard), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(VoteCard),
          matching: find.byType(StatusCard),
        ),
        findsOneWidget,
      );
      expect(find.text('以下哪种食物不会加重痘痘？'), findsOneWidget);
      expect(find.text('171人参与'), findsOneWidget);
      expect(find.text('煎牛排'), findsOneWidget);
      expect(
        find.textContaining('网页链接', findRichText: true),
        findsNothing,
      );

      await tester.tap(find.text('煎牛排'));
      await tester.pumpAndSettle();
      expect(find.byType(VotePage), findsOneWidget);
      expect(openedDetail, 0);
    });

    testWidgets('信息流补齐只返回 voteId 时只重建一次，不无限请求', (tester) async {
      const mobile = Status(
        id: '100',
        mid: '100',
        textHtml: '投票',
        createdAt: '',
        source: '',
        isVote: true,
      );
      repo.desktopDetailStatus = const Status(
        id: '100',
        mid: '100',
        textHtml: '投票',
        createdAt: '',
        source: '',
        isVote: true,
        voteId: 'v1',
      );
      final controller = FeedController(
        (cursor, {required force}) async =>
            const FeedPage([], null, hasMore: false),
      );
      addTearDown(controller.dispose);
      controller.restore(const [mobile], atEnd: true);

      await tester.pumpWidget(host(StatusList(controller: controller)));
      await tester.pumpAndSettle();

      expect(repo.desktopDetailCalls, 1);
      expect(controller.items.single.voteId, 'v1');
      expect(find.byType(VoteCard), findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
      expect(repo.desktopDetailCalls, 1);
    });

    testWidgets('信息流补齐请求返回前页面销毁不抛异常', (tester) async {
      const mobile = Status(
        id: '100',
        mid: '100',
        textHtml: '投票',
        createdAt: '',
        source: '',
        isVote: true,
      );
      final completer = Completer<Status?>();
      repo.desktopDetailCompleter = completer;
      final controller = FeedController(
        (cursor, {required force}) async =>
            const FeedPage([], null, hasMore: false),
      );
      addTearDown(controller.dispose);
      controller.restore(const [mobile], atEnd: true);

      await tester.pumpWidget(host(StatusList(controller: controller)));
      await tester.pump();
      await tester.pump();
      expect(repo.desktopDetailCalls, 1);

      await tester.pumpWidget(const SizedBox());
      completer.complete(
        const Status(
          id: '100',
          mid: '100',
          textHtml: '投票',
          createdAt: '',
          source: '',
          isVote: true,
          voteId: 'v1',
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('信息流卡片兜底投票链接投票后回写卡片并出现投票面板', (tester) async {
      const author = User(id: 'u1', name: '皮肤科杨希川教授');
      const mobile = Status(
        id: '100',
        mid: '100',
        textHtml: "投票正文 <a href='http://t.cn/AXQxNqnS'>网页链接</a>",
        createdAt: '',
        source: '',
        user: author,
        isVote: true,
      );
      final vote = VoteInfo(
        id: 'v1',
        title: '投票标题',
        partNum: 17,
        author: author,
        options: const [VoteOption(id: '1', title: '选项一')],
      );
      repo.desktopDetailStatus = null;
      repo.resolvedShortUrl =
          'https://vote.weibo.com/h5/index/index?vote_id=v1';
      repo.fetchedVote = vote;
      repo.castVoteResult = const VoteInfo(
        id: 'v1',
        title: '投票标题',
        partNum: 18,
        options: [VoteOption(id: '1', title: '选项一')],
      );
      final controller = FeedController(
        (cursor, {required force}) async =>
            const FeedPage([], null, hasMore: false),
      );
      addTearDown(controller.dispose);
      controller.restore(const [mobile], atEnd: true);
      var openedDetail = 0;

      await tester.pumpWidget(
        host(
          StatusList(
            controller: controller,
            onOpenStatus: (_) => openedDetail++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(VoteCard), findsNothing);
      expect(
        find.textContaining('网页链接', findRichText: true),
        findsOneWidget,
      );

      await tester.tapOnText(find.textRange.ofSubstring('网页链接'));
      await tester.pumpAndSettle();
      expect(find.byType(VotePage), findsOneWidget);
      expect(openedDetail, 0);

      await tester.tap(find.text('选项一'));
      await tester.pump();
      await tester.tap(
        find.ancestor(
          of: find.text('投票'),
          matching: find.byType(TextButton),
        ),
      );
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(VotePage))).pop();
      await tester.pumpAndSettle();

      expect(find.byType(VoteCard), findsOneWidget);
      expect(find.text('18人参与'), findsOneWidget);
      expect(
        find.textContaining('网页链接', findRichText: true),
        findsNothing,
      );
    });

    testWidgets('详情页评论区投票链接投票后不会污染主微博投票卡片', (tester) async {
      final mainVote = VoteInfo(
        id: 'v1',
        title: '主投票',
        partNum: 17,
        options: const [VoteOption(id: '1', title: '主选项')],
      );
      final main = Status(
        id: '100',
        mid: '100',
        textHtml: '主贴正文',
        createdAt: '',
        source: '',
        user: const User(id: 'u1', name: '作者'),
        isVote: true,
        voteId: 'v1',
        voteInfo: mainVote,
      );
      repo.detailStatus = main;
      repo.desktopDetailStatus = main;
      repo.customComment = const Comment(
        id: 'c1',
        textHtml:
            "<a href='https://vote.weibo.com/h5/index/index?vote_id=v2'>"
            '投票链接</a>',
        user: User(id: 'u2', name: '评论者'),
      );
      final voteB = VoteInfo(
        id: 'v2',
        title: '次投票',
        partNum: 5,
        options: const [VoteOption(id: '1', title: '次选项')],
      );
      repo.fetchedVote = voteB;
      repo.castVoteResult = const VoteInfo(
        id: 'v2',
        title: '次投票',
        partNum: 6,
        options: [VoteOption(id: '1', title: '次选项')],
      );

      await tester.pumpWidget(
        host(DetailPage(statusId: '100', mid: '100', status: main)),
      );
      await tester.pumpAndSettle();
      expect(find.text('主投票'), findsOneWidget);
      expect(find.text('17人参与'), findsOneWidget);

      await tester.tapOnText(find.textRange.ofSubstring('投票链接'));
      await tester.pumpAndSettle();
      expect(find.byType(VotePage), findsOneWidget);
      await tester.tap(find.text('次选项'));
      await tester.pump();
      await tester.tap(
        find.ancestor(
          of: find.text('投票'),
          matching: find.byType(TextButton),
        ),
      );
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(VotePage))).pop();
      await tester.pumpAndSettle();

      expect(repo.lastCastVoteId, 'v2');
      expect(find.text('主投票'), findsOneWidget);
      expect(find.text('17人参与'), findsOneWidget);
      expect(find.text('次投票'), findsNothing);
    });

    testWidgets('详情页转发列表投票回写转发卡片而不污染主微博', (tester) async {
      final mainVote = VoteInfo(
        id: 'v1',
        title: '主投票',
        partNum: 17,
        options: const [VoteOption(id: '1', title: '主选项')],
      );
      final main = Status(
        id: '100',
        mid: '100',
        textHtml: '主贴正文',
        createdAt: '',
        source: '',
        user: const User(id: 'u1', name: '作者'),
        reposts: 1,
        isVote: true,
        voteId: 'v1',
        voteInfo: mainVote,
      );
      final repostVote = VoteInfo(
        id: 'vr',
        title: '转发投票',
        partNum: 5,
        options: const [VoteOption(id: '1', title: '转发选项')],
      );
      repo.detailStatus = main;
      repo.desktopDetailStatus = main;
      repo.customRepost = Status(
        id: 'r1',
        mid: 'r1',
        textHtml: '转发正文',
        createdAt: '',
        source: '',
        user: const User(id: 'u3', name: '转发者'),
        isVote: true,
        voteId: 'vr',
        voteInfo: repostVote,
      );
      repo.fetchedVote = repostVote;
      repo.castVoteResult = const VoteInfo(
        id: 'vr',
        title: '转发投票',
        partNum: 6,
        options: [VoteOption(id: '1', title: '转发选项')],
      );

      await tester.pumpWidget(
        host(DetailPage(statusId: '100', mid: '100', status: main)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('转发 1'));
      await tester.pumpAndSettle();
      expect(find.text('转发投票'), findsOneWidget);
      expect(find.text('5人参与'), findsOneWidget);

      await tester.ensureVisible(find.text('转发选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('转发选项'));
      await tester.pumpAndSettle();
      expect(find.byType(VotePage), findsOneWidget);
      await tester.tap(find.text('转发选项'));
      await tester.pump();
      await tester.tap(
        find.ancestor(
          of: find.text('投票'),
          matching: find.byType(TextButton),
        ),
      );
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(VotePage))).pop();
      await tester.pumpAndSettle();

      expect(find.text('主投票'), findsOneWidget);
      expect(find.text('17人参与'), findsOneWidget);
      expect(find.text('转发投票'), findsOneWidget);
      expect(find.text('6人参与'), findsOneWidget);
    });

    testWidgets('VoteCard 跨过截止时间自动切换为已结束并展示结果', (tester) async {
      var now = DateTime(2026, 12, 24, 18, 25, 0);
      final vote = VoteInfo(
        id: 'v-expire',
        title: '到点投票',
        expireAt: DateTime(2026, 12, 24, 18, 25, 47),
        partNum: 3,
        options: const [
          VoteOption(id: '1', title: '选项一', partNum: '2', partRatio: 60),
        ],
      );
      await tester.pumpWidget(
        host(
          Center(
            child: SizedBox(
              width: 320,
              child: VoteCard(vote: vote, clock: () => now),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('即将结束'), findsOneWidget);
      expect(find.text('60% · 2'), findsNothing);

      now = DateTime(2026, 12, 24, 18, 25, 48);
      await tester.pump(const Duration(seconds: 48));
      expect(find.text('投票已结束'), findsOneWidget);
      expect(find.text('60% · 2'), findsOneWidget);
    });

    testWidgets('VoteCard 小时刻度切换与恢复前台时重算', (tester) async {
      var now = DateTime(2026, 12, 24, 18, 0, 0);
      final vote = VoteInfo(
        id: 'v-tick',
        title: '刻度投票',
        expireAt: DateTime(2026, 12, 24, 19, 0, 30),
        partNum: 1,
        options: const [VoteOption(id: '1', title: '选项一')],
      );
      await tester.pumpWidget(
        host(
          Center(
            child: SizedBox(
              width: 320,
              child: VoteCard(vote: vote, clock: () => now),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('还有 1 小时结束'), findsOneWidget);

      now = DateTime(2026, 12, 24, 18, 0, 31);
      await tester.pump(const Duration(seconds: 31));
      expect(find.text('还有 59 分钟结束'), findsOneWidget);

      now = DateTime(2026, 12, 24, 19, 0, 31);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('投票已结束'), findsOneWidget);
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
