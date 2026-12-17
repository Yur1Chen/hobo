// Issue #19 回归测试：
// 1. 来源草稿按 draftTime 精确删除，发布普通新微博不误删旧草稿；
// 2. 纯图片草稿与图文草稿正确落盘并清理孤立图片；
// 3. 空内容不写入草稿并返回 false，避免界面误报「已存为草稿」；
// 4. Store 原子写入不丢失正式文件。
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/pages/compose_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePublishRepo extends Repo {
  _FakePublishRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  int publishCalls = 0;

  @override
  bool hasSession() => true;

  @override
  Future<bool> publish(
    String text,
    List<String> picIds, {
    int visible = 0,
  }) async {
    publishCalls++;
    return true;
  }
}

void main() {
  group('Store 草稿与图片持久化', () {
    late Directory dir;
    late Store store;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('hobo_drafts_');
      store = await Store.open(dir);
    });

    tearDown(() async {
      await store.flushWrites();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('纯文字、纯图片、图文草稿写入与按 time 精确删除及孤立图片清理', () async {
      expect(store.addDraft('   '), isFalse);
      expect(store.drafts(), isEmpty);

      // 保存一条纯文字草稿。
      expect(store.addDraft('草稿一'), isTrue);
      final textDraft = store.drafts().first;
      expect(textDraft.text, '草稿一');
      expect(textDraft.images, isEmpty);

      // 传入不存在的 0 不应删除任何草稿，传入真实 time 才删除。
      store.removeDraft(0);
      expect(store.drafts().length, 1);

      // 保存一条纯图片草稿。
      final savedPaths = await store.persistDraftImages([
        (bytes: [1, 2, 3, 4], sourcePath: null, mime: 'image/png'),
      ]);
      expect(savedPaths.length, 1);
      expect(File(savedPaths.first).existsSync(), isTrue);

      expect(store.addDraft('', images: savedPaths), isTrue);
      expect(store.drafts().length, 2);
      final imageDraft = store.drafts().first;
      expect(imageDraft.text, isEmpty);
      expect(imageDraft.images, savedPaths);

      // 重新打开 Store 验证原子落盘完整可读。
      await store.flushWrites();
      final reopened = await Store.open(dir);
      expect(reopened.drafts().length, 2);
      expect(reopened.drafts().first.images, savedPaths);
      expect(File('${dir.path}/drafts.json.tmp').existsSync(), isFalse);

      // 删除纯图片草稿后，孤立图片文件也会自动清理。
      store.removeDraft(imageDraft.time);
      await store.flushWrites();
      expect(store.drafts().length, 1);
      expect(store.drafts().first.time, textDraft.time);
      expect(File(savedPaths.first).existsSync(), isFalse);

      // 按 replaceTime 更新来源草稿不会产生重复条目。
      expect(store.addDraft('草稿一改写', replaceTime: textDraft.time), isTrue);
      expect(store.drafts().length, 1);
      expect(store.drafts().first.text, '草稿一改写');
    });
  });

  testWidgets('ComposePage 从草稿箱发布成功后精确删除来源草稿，保留其他草稿', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('hobo_compose_draft_');
    final store = await tester.runAsync(() => Store.open(dir));
    addTearDown(() {
      if (dir.existsSync()) {
        try {
          dir.deleteSync(recursive: true);
        } on Object {
          // 忽略 Windows 句柄延迟释放。
        }
      }
    });
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance());
    final repo = _FakePublishRepo(
      store: store!,
      settings: settings,
      followTags: FollowTags(store),
    );
    addTearDown(repo.dispose);

    store.addDraft('保留的另一条草稿');
    store.addDraft('即将发布的来源草稿');
    final drafts = store.drafts();
    expect(drafts.length, 2);
    final source = drafts.firstWhere((d) => d.text == '即将发布的来源草稿');

    late BuildContext hostContext;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<Settings>.value(value: settings),
          ChangeNotifierProvider<Repo>.value(value: repo),
          Provider<Store>.value(value: store),
        ],
        child: PrismApp(
          theme: hoboTheme(brightness: Brightness.light, accentArgb: 0xFF007AFF),
          builder: (context, child) => AdaptiveLayoutScope(
            layout: AdaptiveLayout.phone,
            child: ViewScope(
              size: const Size(412, 915),
              isMobile: true,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
          home: Builder(
            builder: (context) {
              hostContext = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pump();

    Navigator.of(hostContext).push<bool>(
      PageRouteBuilder<bool>(
        pageBuilder: (_, _, _) => ComposePage(
          initialText: source.text,
          draftTime: source.time,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byTooltip('发布'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(repo.publishCalls, 1);
    final remaining = store.drafts();
    expect(remaining.length, 1);
    expect(remaining.first.text, '保留的另一条草稿');
  });
}
