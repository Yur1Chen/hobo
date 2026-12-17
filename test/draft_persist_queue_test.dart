import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/store.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  late Store store;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hobo_draft_queue_');
    store = await Store.open(dir);
  });

  tearDown(() async {
    await store.flushWrites();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('先排队孤立图清理后立刻保存草稿图片，新图片不会被旧清理任务误删', () async {
    store.addDraft('旧文字草稿'); // 排队一次 keep 为空的孤立图清理
    final paths = await store.persistDraftImages([
      (bytes: [1, 2, 3, 4], sourcePath: null, mime: 'image/png'),
    ]);
    expect(paths, hasLength(1));
    expect(File(paths.first).existsSync(), isTrue);
    expect(store.addDraft('', images: paths), isTrue);
    await store.flushWrites();
    expect(File(paths.first).existsSync(), isTrue);
    expect(store.drafts().first.images, paths);
  });

  test('草稿图片写入失败时 persistDraftImages 向调用方抛错', () async {
    final blocker = File(p.join(dir.path, 'draft_images'));
    await blocker.writeAsString('not a directory');
    await expectLater(
      store.persistDraftImages([
        (bytes: [1, 2, 3], sourcePath: null, mime: 'image/jpeg'),
      ]),
      throwsA(isA<FileSystemException>()),
    );
  });
}
