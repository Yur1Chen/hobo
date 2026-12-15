// 评论翻页去重：热门页之间本来就重叠，按时间翻的列表还会被新评论往下挤。
//
// 详情页与楼中楼都用 models.dart 的 appendUnique 兜底，这里钉住它的行为。
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';

void main() {
  test('没有重复时原样追加', () {
    final list = <String>['a'];
    final added = appendUnique(list, ['b', 'c'], (s) => s);
    expect(added, 2);
    expect(list, ['a', 'b', 'c']);
  });

  test('已经在列表里的不再追加', () {
    final list = <String>['a', 'b'];
    final added = appendUnique(list, ['b', 'c'], (s) => s);
    expect(added, 1, reason: '只有 c 是新的');
    expect(list, ['a', 'b', 'c'], reason: 'b 不能被放第二遍');
  });

  test('同一页里自己重复也只留一条', () {
    final list = <String>[];
    final added = appendUnique(list, ['x', 'x', 'y'], (s) => s);
    expect(added, 2);
    expect(list, ['x', 'y']);
  });

  test('整页都是旧的返回 0（详情页据此判定「这一页没新东西」）', () {
    final list = <String>['a', 'b'];
    final added = appendUnique(list, ['a', 'b'], (s) => s);
    expect(added, 0);
    expect(list, ['a', 'b']);
  });

  test('空页不动列表', () {
    final list = <String>['a'];
    expect(appendUnique(list, const <String>[], (s) => s), 0);
    expect(list, ['a']);
  });

  group('热门评论页收尾', () {
    Map<String, dynamic> hotRoot({
      required Object max,
      required String maxId,
      int maxIdType = 0,
    }) => {
      'ok': 1,
      'data': {
        'data': [
          {'id': 'c1', 'text': '评论一'},
          {'id': 'c2', 'text': '评论二'},
        ],
        'max': max,
        'max_id': maxId,
        'max_id_type': maxIdType,
      },
    };

    test('只有一页（max == 1）时忽略接口多余的非零游标', () {
      final page = parseHotCommentPage(
        hotRoot(max: 1, maxId: '5375683826290186'),
      );
      expect(page.items.length, 2);
      expect(page.maxId, isEmpty, reason: '首屏已经全部展示完，不该再显示加载更多');
    });

    test('max 下发成字符串时也能识别单页', () {
      final page = parseHotCommentPage(
        hotRoot(max: '1', maxId: '5375683826290186'),
      );
      expect(page.maxId, isEmpty);
    });

    test('多页（max > 1）保留游标继续翻页', () {
      final page = parseHotCommentPage(
        hotRoot(max: 2, maxId: '5375683826290186', maxIdType: 1),
      );
      expect(page.maxId, '5375683826290186');
      expect(page.maxIdType, 1);
    });

    test('max_id 为 0、缺失 max 或缺失 data 时按游标判断', () {
      expect(parseHotCommentPage(hotRoot(max: 3, maxId: '0')).maxId, isEmpty);
      final noMax = parseHotCommentPage({
        'data': {
          'data': [
            {'id': 'c1'},
          ],
          'max_id': 'cursor-1',
        },
      });
      expect(noMax.maxId, 'cursor-1');
      final noData = parseHotCommentPage({'ok': 1});
      expect(noData.items, isEmpty);
      expect(noData.maxId, isEmpty);
    });
  });
}
