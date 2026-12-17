/// 微博接口层：dio + 统一请求头 + `Set-Cookie` 回收 + GET 磁盘缓存。
///
/// 对应 Kotlin 版 `data/Api.kt`（OkHttp）。签名、UA、Referer、XSRF 令牌的用法逐项照抄，
/// 这些是微博接口最容易「莫名其妙 403」的地方。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'cache_store.dart';
import 'cookie_vault.dart';
import 'json.dart';

/// 超过 32 KB 的 JSON 交给后台 Isolate 解析，避免滚动翻页时掉帧。
const _isolateDecodeThreshold = 32 * 1024;

Map<String, dynamic>? _decodeJsonObject(String text) {
  final decoded = jsonDecode(text);
  if (decoded is Map<String, dynamic>) return decoded;
  if (decoded is Map) {
    return {for (final e in decoded.entries) e.key.toString(): e.value};
  }
  return null;
}

class ApiException implements Exception {
  ApiException(this.message, [this.errno]);

  final String message;
  final String? errno;

  @override
  String toString() => message;
}

/// 非 2xx 响应。微博的 CSRF 校验失败就是 `HTTP 403` + `errno:100006 请求非法`，
/// 调用方要据此判断是否该刷新 st 重试。
class ApiHttpException implements Exception {
  ApiHttpException(this.code, this.body);

  final int code;
  final String body;

  @override
  String toString() => 'HTTP $code';
}

class Api {
  Api._();

  static const webUa =
      'Mozilla/5.0 (Linux; Android 13; MI 9) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36';

  static const desktopUa =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  /// 每收到一次微博响应，就把里面的 `Set-Cookie` 交出去，由 [Repo] 收进 cookie 表。
  static void Function(
    Uri url,
    List<String> setCookies,
    String? requestCookie,
  )?
  cookieSink;

  static CacheStore? cache;

  static final Dio _dio = _build(followRedirects: true);
  static final Dio _noRedirect = _build(followRedirects: false);

  static Dio _build({required bool followRedirects}) {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 25),
        sendTimeout: const Duration(seconds: 60),
        followRedirects: followRedirects,
        validateStatus: (_) => true,
        responseType: ResponseType.plain,
        headers: const {'Accept-Encoding': 'gzip'},
      ),
    );
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient()..idleTimeout = const Duration(seconds: 30);
        return client;
      },
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onResponse: (response, handler) {
          final request = response.requestOptions;
          final setCookies = response.headers['set-cookie'] ?? const <String>[];
          final host = Uri.tryParse(request.uri.toString())?.host ?? '';
          final sink = cookieSink;
          if (setCookies.isNotEmpty && sink != null && CookieVault.isWeibo(host)) {
            final uri = Uri.tryParse(request.uri.toString());
            if (uri != null) {
              try {
                final requestCookie =
                    request.headers['Cookie']?.toString() ??
                    request.headers['cookie']?.toString();
                sink(uri, setCookies, requestCookie);
              } on Object {
                // 回收失败不影响这次请求。
              }
            }
          }
          handler.next(response);
        },
      ),
    );
    return dio;
  }

  static String url(String base, [Map<String, String?> params = const {}]) {
    final uri = Uri.parse(base);
    // 保留 base 里原本带的查询参数（例如 trendtop?containerid=102803_2222），
    // 再用 params 覆盖或追加，避免把原有参数静默清空。
    final merged = Map<String, String>.from(uri.queryParameters);
    for (final entry in params.entries) {
      final value = entry.value;
      if (value != null) merged[entry.key] = value;
    }
    return uri.replace(queryParameters: merged.isEmpty ? null : merged).toString();
  }

  /// 只读缓存（不发起网络请求）；命中错误包时丢弃并视为未命中。
  static Future<Map<String, dynamic>?> cachedGet(
    String target,
    String? cookie,
  ) async {
    final store = cache;
    if (store == null) return null;
    final cached = await store.readAsync(target, cookie);
    if (cached == null) return null;
    // 旧版本可能把业务错误包（ok:0 / -100）写进缓存，命中时不能直接复用。
    if (cached.intOf('ok', 1) == 1) return cached;
    store.invalidate(target, cookie);
    return null;
  }

  static Future<Map<String, dynamic>> get(
    String target,
    String? cookie, {
    bool force = false,
  }) async {
    final store = cache;
    if (!force) {
      final cached = await cachedGet(target, cookie);
      if (cached != null) return cached;
    }
    final (:raw, :json) = await _requestRaw(
      target,
      cookie: cookie,
      headers: _weiboHeaders(cookie),
    );
    // 业务失败（如 ok:-100 / ok:0）不落缓存，避免后续请求一直读到错误包。
    if (json.intOf('ok', 1) == 1) store?.writeRaw(target, cookie, raw);
    return json;
  }

  /// 带 XSRF 令牌的读请求，且不进缓存（搜索联想这类结果随输入变化）。
  static Future<Map<String, dynamic>> getWithSt(
    String target,
    String? cookie,
    String? st,
  ) {
    return _request(target, cookie: cookie, headers: _weiboHeaders(cookie, st));
  }

  /// 部分 weibo.com 的 ajax 接口拒绝移动端 Referer，这里按桌面浏览器的方式签名。
  static Future<Map<String, dynamic>> getDesktop(
    String target,
    String? cookie, {
    String referer = 'https://weibo.com/',
    String? xsrfToken,
    String? origin,
  }) {
    return _request(
      target,
      cookie: cookie,
      headers: {
        'User-Agent': desktopUa,
        'Accept': 'application/json, text/plain, */*',
        'Referer': referer,
        if (origin != null && origin.isNotEmpty) 'Origin': origin,
        'X-Requested-With': 'XMLHttpRequest',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
        if (xsrfToken != null && xsrfToken.isNotEmpty) 'X-XSRF-TOKEN': xsrfToken,
      },
    );
  }

  static Future<Map<String, dynamic>> postDesktopJson(
    String target,
    String body, {
    String? cookie,
    String? xsrfToken,
    /// 收藏这类接口按来源页校验，`weibo.com/` 不够，得是 `weibo.com/fav`。
    String referer = 'https://weibo.com/',
  }) {
    return _request(
      target,
      method: 'POST',
      cookie: cookie,
      body: body,
      headers: {
        'User-Agent': desktopUa,
        'Accept': 'application/json, text/plain, */*',
        'Referer': referer,
        'Origin': 'https://weibo.com',
        'X-Requested-With': 'XMLHttpRequest',
        'Content-Type': 'application/json; charset=utf-8',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
        if (xsrfToken != null && xsrfToken.isNotEmpty) 'X-XSRF-TOKEN': xsrfToken,
      },
    );
  }

  static Future<Map<String, dynamic>> post(
    String target,
    Map<String, String> form, {
    String? cookie,
    String? st,
  }) {
    return _request(
      target,
      method: 'POST',
      cookie: cookie,
      form: form,
      // Dio 对 Map 会做 urlEncode，但不会自动补 Content-Type；不写这一行时
      // `comment/like` 这类接口会直接回 `{"ok":0}`（正文当成空表单）。
      headers: {
        ..._weiboHeaders(cookie, st),
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
      },
    );
  }

  static Future<Map<String, dynamic>> postVote(
    String target,
    Map<String, String> form, {
    String? cookie,
    required String referer,
  }) {
    return _request(
      target,
      method: 'POST',
      cookie: cookie,
      form: form,
      headers: {
        'User-Agent': webUa,
        'Referer': referer,
        'X-Requested-With': 'XMLHttpRequest',
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
      },
    );
  }

  static Future<String> getHtml(String target, String? cookie) async {
    final response = await _send(
      target,
      headers: {
        'User-Agent': webUa,
        'Referer': 'https://m.weibo.cn/',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
      },
    );
    final body = response.data?.toString() ?? '';
    if (response.statusCode == null ||
        response.statusCode! < 200 ||
        response.statusCode! >= 300) {
      throw ApiHttpException(response.statusCode ?? 0, body);
    }
    return body;
  }

  /// 下载图片这类小文件：微博 CDN 只认带 Referer 的请求，不带就是 403。
  static Future<List<int>> downloadBytes(
    String target, {
    String? cookie,
    String referer = 'https://m.weibo.cn/',
  }) async {
    final response = await _send(
      target,
      headers: _mediaHeaders(cookie, referer),
      responseType: ResponseType.bytes,
    );
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      throw ApiHttpException(status, '');
    }
    final data = response.data;
    if (data is List<int>) return data;
    if (data is List) return data.cast<int>();
    throw ApiException('下载失败');
  }

  /// 微博的图片验证码（`error_type:captcha` 且没有走易盾弹层时用）。
  /// 必须和触发风控的那次请求共用同一份登录 Cookie，服务端按会话认这张图；
  /// 输入结果后作为 `_code` 随原请求一起重发。
  static Future<List<int>> captchaImage(String? cookie) async {
    final target =
        'https://m.weibo.cn/api/captcha/show?t=${DateTime.now().millisecondsSinceEpoch}';
    final response = await _send(
      target,
      headers: {
        ..._weiboHeaders(cookie),
        'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
      },
      responseType: ResponseType.bytes,
    );
    final status = response.statusCode ?? 0;
    final contentType = response.headers.value('content-type') ?? '';
    final data = response.data;
    final bytes = data is List<int>
        ? data
        : (data is List ? data.cast<int>() : const <int>[]);
    if (status < 200 || status >= 300) {
      throw ApiHttpException(status, '');
    }
    // 会话里没有待验证的请求时接口回的是 JSON（ok:0），别把报错当图片画。
    var first = 0;
    while (first < bytes.length &&
        (bytes[first] == 0x20 || bytes[first] == 0x0A || bytes[first] == 0x0D)) {
      first++;
    }
    final jsonBody = first + 1 < bytes.length &&
        bytes[first] == 0x7B &&
        bytes[first + 1] == 0x22;
    if (bytes.isEmpty ||
        contentType.toLowerCase().contains('json') ||
        jsonBody) {
      throw ApiException('验证码加载失败，请稍后再试');
    }
    return bytes;
  }

  /// 下载视频到本地临时文件：大文件走流式写盘，不整段进内存。
  static Future<int> downloadToFile(
    String target,
    File file, {
    String? cookie,
    String referer = 'https://m.weibo.cn/',
    String userAgent = webUa,
    void Function(int received, int total)? onProgress,
  }) async {
    final response = await _dio.download(
      target,
      file.path,
      options: Options(headers: _mediaHeaders(cookie, referer, userAgent)),
      onReceiveProgress: onProgress,
    );
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      if (file.existsSync()) file.deleteSync();
      throw ApiHttpException(status, '');
    }
    return file.existsSync() ? file.lengthSync() : 0;
  }

  static Map<String, String> _mediaHeaders(
    String? cookie,
    String referer, [
    String userAgent = webUa,
  ]) => {
    'User-Agent': userAgent,
    'Referer': referer,
    if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
  };

  static Future<String> resolveRedirect(String target, String? cookie) async {    var current = unwrapSinaUrlStatic(target) ?? target;
    for (var hop = 0; hop < 6; hop++) {
      if (!current.toLowerCase().startsWith('http://') &&
          !current.toLowerCase().startsWith('https://')) {
        return current;
      }
      try {
        final uri = Uri.parse(current);
        final response = await _send(
          current,
          headers: {
            'User-Agent': webUa,
            if (cookie != null &&
                cookie.isNotEmpty &&
                CookieVault.isWeibo(uri.host))
              'Cookie': cookie,
          },
          noRedirect: true,
        );
        final location = response.headers.value('location')?.trim() ?? '';
        if (location.isEmpty) return current;
        final resolved = location.toLowerCase().startsWith('http://') ||
                location.toLowerCase().startsWith('https://') ||
                location.contains('://')
            ? location
            : uri.resolve(location).toString();
        final next = unwrapSinaUrlStatic(resolved) ?? resolved;
        if (next == current) return current;
        current = next;
      } on Object {
        return current;
      }
    }
    return current;
  }

  /// 上传图片。发微博图字段是 `pic`，私信图是 `file`。
  static Future<Map<String, dynamic>> upload(
    String target, {
    required List<int> bytes,
    required String fileName,
    required String mime,
    String? cookie,
    String? st,
    String field = 'pic',
    Map<String, String> extra = const {},
  }) async {
    final form = FormData();
    form.fields.add(MapEntry('st', st ?? ''));
    for (final entry in extra.entries) {
      form.fields.add(MapEntry(entry.key, entry.value));
    }
    DioMediaType? contentType;
    try {
      if (mime.contains('/')) contentType = DioMediaType.parse(mime);
    } on Object {
      contentType = null;
    }
    form.files.add(
      MapEntry(
        field,
        MultipartFile.fromBytes(
          bytes,
          filename: fileName,
          contentType: contentType,
        ),
      ),
    );
    return _request(
      target,
      method: 'POST',
      cookie: cookie,
      formData: form,
      headers: _weiboHeaders(cookie, st),
    );
  }

  /// 向微博领一个访客身份，返回可直接塞进 `Cookie` 头的 `SUB=…; SUBP=…`。
  /// m.weibo.cn 的只读接口不带 cookie 一律 HTTP 432，带上它就能像未登录网页版一样读。
  static Future<String> genVisitor() async {
    final response = await _send(
      'https://visitor.passport.weibo.cn/visitor/genvisitor2',
      method: 'POST',
      form: {'cb': 'visitor_gray_callback', 'tid': '', 'from': 'weibo'},
      headers: {
        'User-Agent': webUa,
        'Referer': 'https://m.weibo.cn/',
        // 不补这行时 Dio 会把 Map 按 JSON 发出（ImplyContentTypeInterceptor），
        // 微博这个接口对 JSON 请求回 200 空包，解析不到 sub 就报「领取访客身份失败」。
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
      },
    );
    final text = response.data?.toString() ?? '';
    if (response.statusCode == null ||
        response.statusCode! < 200 ||
        response.statusCode! >= 300) {
      throw ApiHttpException(response.statusCode ?? 0, text);
    }
    final open = text.indexOf('(');
    final close = text.lastIndexOf(')');
    final jsonText = open >= 0 && close > open
        ? text.substring(open + 1, close)
        : text;
    Map<String, dynamic>? data;
    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is Map) {
        final raw = decoded['data'];
        if (raw is Map) {
          data = {for (final e in raw.entries) e.key.toString(): e.value};
        }
      }
    } on Object {
      data = null;
    }
    final sub = data?['sub']?.toString() ?? '';
    final subp = data?['subp']?.toString() ?? '';
    if (sub.isEmpty) throw ApiException('领取访客身份失败');
    return subp.isEmpty ? 'SUB=$sub' : 'SUB=$sub; SUBP=$subp';
  }

  static Map<String, String> _weiboHeaders(
    String? cookie, [
    String? st,
  ]) {
    return {
      'User-Agent': webUa,
      'Accept': 'application/json',
      'Referer': 'https://m.weibo.cn/',
      'X-Requested-With': 'XMLHttpRequest',
      'MWeibo-Pwa': '1',
      if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
      if (st != null && st.isNotEmpty) 'X-XSRF-TOKEN': st,
    };
  }

  static Future<Map<String, dynamic>> _request(
    String target, {
    String method = 'GET',
    String? cookie,
    Map<String, String> headers = const {},
    Map<String, String>? form,
    FormData? formData,
    String? body,
  }) async {
    final result = await _requestRaw(
      target,
      method: method,
      cookie: cookie,
      headers: headers,
      form: form,
      formData: formData,
      body: body,
    );
    return result.json;
  }

  static Future<({String raw, Map<String, dynamic> json})> _requestRaw(
    String target, {
    String method = 'GET',
    String? cookie,
    Map<String, String> headers = const {},
    Map<String, String>? form,
    FormData? formData,
    String? body,
  }) async {
    final response = await _send(
      target,
      method: method,
      headers: headers,
      form: form,
      formData: formData,
      body: body,
    );
    final text = response.data?.toString() ?? '';
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      throw ApiHttpException(status, text);
    }
    if (text.trim().isEmpty) throw ApiException('空响应');
    try {
      final decoded = text.length > _isolateDecodeThreshold
          ? await Isolate.run(() => _decodeJsonObject(text))
          : _decodeJsonObject(text);
      if (decoded != null) return (raw: text, json: decoded);
      throw ApiException('响应不是 JSON');
    } on FormatException {
      throw ApiException('响应不是 JSON');
    }
  }

  static Future<Response<dynamic>> _send(
    String target, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Map<String, String>? form,
    FormData? formData,
    String? body,
    bool noRedirect = false,
    ResponseType? responseType,
  }) {
    final client = noRedirect ? _noRedirect : _dio;
    return client.request<dynamic>(
      target,
      data: formData ?? body ?? form,
      options: Options(
        method: method,
        headers: headers,
        responseType: responseType,
      ),
    );
  }

  /// 拆 `sinaurl?u=` 包装：评论配图、@ 链接都靠它拿到真实地址。
  static String? unwrapSinaUrlStatic(String raw) {
    var url = raw.trim();
    var changed = false;
    for (var i = 0; i < 3; i++) {
      final at = url.toLowerCase().indexOf('sinaurl?');
      if (at < 0) break;
      final query = url.substring(at + 'sinaurl?'.length);
      String? target;
      for (final part in query.split('&')) {
        final index = part.indexOf('=');
        final key = index < 0 ? part : part.substring(0, index);
        if (key == 'u') {
          target = index < 0 ? '' : part.substring(index + 1);
          break;
        }
      }
      if (target == null || target.isEmpty) break;
      String decoded;
      try {
        decoded = Uri.decodeComponent(target);
      } on Object {
        decoded = target;
      }
      if (decoded.trim().isEmpty || decoded == url) break;
      url = decoded;
      changed = true;
    }
    return changed ? url : null;
  }
}
