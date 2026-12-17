import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _Responder = _FakeResponse Function(
  String method,
  Uri uri,
  Map<String, String> headers,
  String body,
);

_Responder _responder = (method, uri, headers, body) =>
    _FakeResponse('{"ok":0}', 404);

class _FakeHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeHttpClient();
}

class _FakeHeaders implements HttpHeaders {
  _FakeHeaders([Map<String, List<String>>? initial]) {
    initial?.forEach((key, values) {
      _values[key.toLowerCase()] = List<String>.from(values);
    });
  }

  final Map<String, List<String>> _values = {};

  Map<String, String> get flat => {
    for (final entry in _values.entries) entry.key: entry.value.join('; '),
  };

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name.toLowerCase()] = ['$value'];
  }

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _values.forEach(action);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClient implements HttpClient {
  @override
  Duration idleTimeout = const Duration(seconds: 15);

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeHttpClientRequest(method, url);

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientRequest implements HttpClientRequest {
  _FakeHttpClientRequest(this.method, this.uri);

  @override
  final String method;

  @override
  final Uri uri;

  final _FakeHeaders _headers = _FakeHeaders();
  final List<int> _body = [];

  @override
  HttpHeaders get headers => _headers;

  @override
  bool followRedirects = true;

  @override
  int maxRedirects = 5;

  @override
  bool persistentConnection = false;

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      _body.addAll(chunk);
    }
  }

  @override
  Future<HttpClientResponse> close() async {
    final body = utf8.decode(_body, allowMalformed: true);
    return _responder(method, uri, _headers.flat, body);
  }

  @override
  void abort([Object? exception, StackTrace? stackTrace]) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeResponse(
    this.body,
    this.statusCode, [
    Map<String, List<String>>? headers,
  ]) : _headers = headers ?? const {};

  final String body;

  @override
  final int statusCode;

  final Map<String, List<String>> _headers;

  @override
  HttpHeaders get headers => _FakeHeaders(_headers);

  @override
  bool get isRedirect => false;

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  String get reasonPhrase => 'OK';

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(Uint8List.fromList(utf8.encode(body))).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _validStatusJson =
    '{"id":"9001","mid":"9001","created_at":"Wed Dec 17 10:00:00 +0800 2026",'
    '"text":"同城新内容","user":{"id":"1","screen_name":"博主"}}';

void main() {
  HttpOverrides? previousOverrides;

  setUpAll(() {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = _FakeHttpOverrides();
  });

  tearDownAll(() {
    HttpOverrides.global = previousOverrides;
  });

  group('访客失效响应的识别', () {
    Map<String, dynamic> json(String text) {
      final decoded = jsonDecode(text);
      return {
        for (final e in (decoded as Map).entries) e.key.toString(): e.value,
      };
    }

    test('ok:1 但 statuses 为 false / 非列表时判定为失效', () {
      expect(
        isGuestStatusesRejected(
          json('{"ok":1,"data":{"statuses":false,"page":2}}'),
        ),
        isTrue,
      );
      expect(
        isGuestStatusesRejected(json('{"ok":1,"data":{"statuses":null}}')),
        isTrue,
      );
    });

    test('正常空列表、正常数组、其它容器响应与错误包不误判', () {
      expect(
        isGuestStatusesRejected(json('{"ok":1,"data":{"statuses":[]}}')),
        isFalse,
      );
      expect(
        isGuestStatusesRejected(
          json('{"ok":1,"data":{"statuses":[$_validStatusJson]}}'),
        ),
        isFalse,
      );
      expect(
        isGuestStatusesRejected(json('{"ok":1,"data":{"cards":[]}}')),
        isFalse,
      );
      expect(
        isGuestStatusesRejected(json('{"ok":-100,"data":{"statuses":false}}')),
        isFalse,
      );
    });
  });

  group('访客 cookie 失效时附近流自动重领', () {
    late Directory dir;
    late Store store;
    late Repo repo;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('hobo_guest_nearby_');
      store = await Store.open(dir);
      SharedPreferences.setMockInitialValues({});
      final settings = Settings(await SharedPreferences.getInstance());
      store.saveVisitorCookie('SUB=stale; SUBP=stalep');
      repo = Repo(
        store: store,
        settings: settings,
        followTags: FollowTags(store),
      );
    });

    tearDown(() async {
      repo.dispose();
      await store.flushWrites();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('trendtop 返回 statuses:false 时重领访客身份并重试一次', () async {
      final trendtopCookies = <String>[];
      var visitorCalls = 0;
      _responder = (method, uri, headers, body) {
        if (uri.host == 'visitor.passport.weibo.cn') {
          visitorCalls++;
          return _FakeResponse(
            'window.visitor_gray_callback && visitor_gray_callback('
            '{"retcode":20000000,"msg":"succ","data":'
            '{"sub":"fresh","subp":"freshp"}});',
            200,
          );
        }
        if (uri.path == '/api/feed/trendtop') {
          final cookie = headers['cookie'] ?? '';
          trendtopCookies.add(cookie);
          if (cookie.contains('SUB=stale')) {
            return _FakeResponse(
              '{"ok":1,"data":{"statuses":false,"page":2}}',
              200,
            );
          }
          return _FakeResponse(
            '{"ok":1,"data":{"statuses":[$_validStatusJson]}}',
            200,
          );
        }
        return _FakeResponse('{"ok":0}', 404);
      };

      final page = await repo.nearby('31.23', '121.47', force: true);

      expect(page.items.map((s) => s.id), ['9001']);
      expect(visitorCalls, 1);
      expect(trendtopCookies, hasLength(2));
      expect(trendtopCookies.first, contains('SUB=stale'));
      expect(trendtopCookies.last, contains('SUB=fresh'));
      expect(repo.visitorCookie, contains('SUB=fresh'));
    });

    test('被拒响应自带 Set-Cookie 时仍会真正重领访客身份', () async {
      final trendtopCookies = <String>[];
      var visitorCalls = 0;
      _responder = (method, uri, headers, body) {
        if (uri.host == 'visitor.passport.weibo.cn') {
          visitorCalls++;
          return _FakeResponse(
            'window.visitor_gray_callback && visitor_gray_callback('
            '{"retcode":20000000,"msg":"succ","data":'
            '{"sub":"fresh","subp":"freshp"}});',
            200,
          );
        }
        if (uri.path == '/api/feed/trendtop') {
          final cookie = headers['cookie'] ?? '';
          trendtopCookies.add(cookie);
          if (cookie.contains('SUB=stale')) {
            // 真实被拒响应会带一组无关 Set-Cookie（_T_WM / XSRF-TOKEN 等），
            // 会被 _absorbCookies 先合进 visitorCookie。
            return _FakeResponse(
              '{"ok":1,"data":{"statuses":false,"page":2}}',
              200,
              {
                'set-cookie': [
                  '_T_WM=refreshed; Path=/; Domain=.weibo.cn',
                  'XSRF-TOKEN=abc; Path=/; Domain=m.weibo.cn',
                ],
              },
            );
          }
          return _FakeResponse(
            '{"ok":1,"data":{"statuses":[$_validStatusJson]}}',
            200,
          );
        }
        return _FakeResponse('{"ok":0}', 404);
      };

      final page = await repo.nearby('31.23', '121.47', force: true);

      expect(page.items.map((s) => s.id), ['9001']);
      expect(visitorCalls, 1);
      expect(trendtopCookies, hasLength(2));
      expect(trendtopCookies.first, contains('SUB=stale'));
      expect(trendtopCookies.last, contains('SUB=fresh'));
      expect(trendtopCookies.last, isNot(contains('SUB=stale')));
      expect(repo.visitorCookie, contains('SUB=fresh'));
    });

    test('重领后仍被拒时只重试一次并返回空列表', () async {
      final trendtopCookies = <String>[];
      var visitorCalls = 0;
      _responder = (method, uri, headers, body) {
        if (uri.host == 'visitor.passport.weibo.cn') {
          visitorCalls++;
          return _FakeResponse(
            'window.visitor_gray_callback && visitor_gray_callback('
            '{"retcode":20000000,"msg":"succ","data":'
            '{"sub":"fresh","subp":"freshp"}});',
            200,
          );
        }
        if (uri.path == '/api/feed/trendtop') {
          trendtopCookies.add(headers['cookie'] ?? '');
          return _FakeResponse(
            '{"ok":1,"data":{"statuses":false,"page":2}}',
            200,
          );
        }
        return _FakeResponse('{"ok":0}', 404);
      };

      final page = await repo.nearby('31.23', '121.47', force: true);

      expect(page.items, isEmpty);
      expect(visitorCalls, 1);
      expect(trendtopCookies, hasLength(2));
      expect(trendtopCookies.last, contains('SUB=fresh'));
    });

    test('正常的 statuses:[] 空列表不触发访客重领', () async {
      var visitorCalls = 0;
      final trendtopCookies = <String>[];
      _responder = (method, uri, headers, body) {
        if (uri.host == 'visitor.passport.weibo.cn') {
          visitorCalls++;
          return _FakeResponse('{"ok":0}', 500);
        }
        if (uri.path == '/api/feed/trendtop') {
          trendtopCookies.add(headers['cookie'] ?? '');
          return _FakeResponse('{"ok":1,"data":{"statuses":[]}}', 200);
        }
        return _FakeResponse('{"ok":0}', 404);
      };

      final page = await repo.nearby('31.23', '121.47', force: true);

      expect(page.items, isEmpty);
      expect(visitorCalls, 0);
      expect(trendtopCookies, hasLength(1));
      expect(repo.visitorCookie, contains('SUB=stale'));
    });
  });
}
