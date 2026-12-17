import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../data/api.dart';
import '../../data/cookie_vault.dart';
import '../../data/repo.dart';
import '../routes.dart';

/// 人机验证弹窗的返回结果：
/// - [fields] 非空：用户已完成官方易盾 / 极验人机验证，直接合并进原 POST 请求重发；
/// - [completedInWeb] 为 true：用户在内置微博网页里完成了安全验证，调用方刷新/重试即可。
class HoboVerificationResult {
  const HoboVerificationResult({
    this.fields = const {},
    this.completedInWeb = false,
  });

  final Map<String, String> fields;
  final bool completedInWeb;

  bool get hasFields => fields.isNotEmpty;
}

/// 构造在 `https://m.weibo.cn/` 域下运行的官方验证承载页：
/// 加载微博官方 `validate-loader.umd.cjs`（失败时直连网易易盾 / 极验脚本），
/// 由用户在内嵌 WebView 中手动完成验证，再把官方返回的 `validate` / `captcha_id` /
/// `validate_type` 透传回 Flutter。
String buildWeiboCaptchaHtml({
  required String captchaId,
  String validateType = 'yidun',
  bool dark = false,
}) {
  final normalizedType = validateType.trim().toLowerCase() == 'geetest'
      ? 'geetest'
      : 'yidun';
  final idJson = jsonEncode(captchaId.trim());
  final typeJson = jsonEncode(normalizedType);
  final bg = dark ? '#1C1C1E' : '#F5F5F7';
  final fg = dark ? '#E5E5EA' : '#3C3C43';

  return '''
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
<style>
  html, body {
    margin: 0;
    padding: 0;
    width: 100%;
    height: 100%;
    background: $bg;
    color: $fg;
    font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", sans-serif;
    overflow: hidden;
  }
  #stage {
    position: fixed;
    inset: 0;
    display: flex;
    align-items: center;
    justify-content: center;
  }
</style>
</head>
<body>
<div id="stage"></div>
<script>
(function() {
  var captchaId = $idJson;
  var captchaType = $typeJson;
  var settled = false;

  function emit(payload) {
    try {
      if (window.HoboVerify && typeof window.HoboVerify.postMessage === 'function') {
        window.HoboVerify.postMessage(JSON.stringify(payload));
      }
    } catch (_) {}
  }

  function loadScript(src) {
    return new Promise(function(resolve, reject) {
      var s = document.createElement('script');
      s.src = src;
      s.async = true;
      s.onload = function() { resolve(); };
      s.onerror = function() { reject(new Error('脚本加载失败: ' + src)); };
      document.head.appendChild(s);
    });
  }

  function emitSuccess(data) {
    if (settled) return;
    settled = true;
    var out = {};
    if (data && typeof data === 'object') {
      Object.keys(data).forEach(function(k) {
        var v = data[k];
        if (v !== null && v !== undefined && String(v).length > 0) {
          out[k] = String(v);
        }
      });
    }
    if (!out.captcha_id) out.captcha_id = captchaId;
    if (!out.validate_type) out.validate_type = captchaType;
    emit({ status: 'success', data: out });
  }

  function runFallbackDirect() {
    if (captchaType === 'geetest') {
      return loadScript('https://static.geetest.com/v4/gt4.js').then(function() {
        if (typeof window.initGeetest !== 'function') {
          throw new Error('极验组件初始化失败');
        }
        window.initGeetest(
          { captcha_id: captchaId, product: 'bind' },
          function(t) {
            t.onReady(function() {
              emit({ status: 'ready' });
              t.verify();
            });
            t.onSuccess(function() {
              var v = t.getValidate() || {};
              emitSuccess(Object.assign({}, v, {
                captcha_id: captchaId,
                validate_type: 'geetest'
              }));
              try { t.destroy(); } catch (_) {}
            });
            t.onError(function(err) {
              emit({ status: 'error', message: (err && err.msg) || '验证加载失败' });
            });
            t.onClose(function() {
              if (!settled) emit({ status: 'close' });
              try { t.destroy(); } catch (_) {}
            });
          }
        );
      });
    }
    return loadScript('https://cstaticdun.126.net/load.min.js').then(function() {
      if (typeof window.initNECaptcha !== 'function') {
        throw new Error('易盾组件初始化失败');
      }
      var instance = null;
      window.initNECaptcha(
        {
          captchaId: captchaId,
          mode: 'popup',
          element: '#stage',
          apiVersion: 2,
          popupStyles: { position: 'fixed' },
          onVerify: function(err, data) {
            if (!err && data) {
              if (instance) {
                try { instance.destroy(); } catch (_) {}
                instance = null;
              }
              emitSuccess(Object.assign({}, data, {
                captcha_id: captchaId,
                validate_type: 'yidun'
              }));
            }
          },
          onClose: function() {
            if (instance) {
              try { instance.destroy(); } catch (_) {}
              instance = null;
            }
            if (!settled) emit({ status: 'close' });
          }
        },
        function(ins) {
          instance = ins;
          emit({ status: 'ready' });
          ins.verify();
        },
        function(err) {
          emit({ status: 'error', message: (err && err.message) || '验证组件加载失败' });
        }
      );
    });
  }

  function start() {
    loadScript('https://js.t.sinajs.cn/static/validate-loader.umd.cjs')
      .then(function() {
        var loader = window.ValidateLoader;
        if (!loader || !loader.dynamicLoader || !loader.handleCaptchaVerification) {
          return runFallbackDirect();
        }
        return loader.dynamicLoader.load(captchaType).then(function() {
          emit({ status: 'ready' });
          return loader.handleCaptchaVerification(captchaType, {
            captcha_id: captchaId,
            element: document.body
          }).then(function(res) {
            if (!res) return;
            if (res.status === 'success') {
              emitSuccess(res.data || {});
            } else if (res.status === 'close') {
              if (!settled) emit({ status: 'close' });
            } else {
              var msg = (res.data && res.data.message) || '验证加载失败，请重试';
              emit({ status: 'error', message: String(msg) });
            }
          });
        });
      })
      .catch(function() {
        runFallbackDirect().catch(function(err) {
          emit({ status: 'error', message: (err && err.message) || '验证码加载失败，请稍后再试' });
        });
      });
  }

  start();
})();
</script>
</body>
</html>
''';
}

/// 关注等写操作触发微博风控验证（`ok:0` + `error_type:captcha`）时弹出的人机验证框。
///
/// 微博旧的 `/api/captcha/show` 图片验证码接口已下线（固定返回 404）；
/// 现代 `m.weibo.cn` 通过响应里的 `extra` 下发易盾 / 极验 `captcha_id`，
/// 这里在 `https://m.weibo.cn/` 上下文中加载官方验证组件让用户交互完成；
/// 若接口未下发 `captcha_id` 或组件加载受阻，则提供一键前往内置微博网页验证兜底。
Future<HoboVerificationResult?> showHoboCaptchaDialog(
  BuildContext context, {
  String message = '请完成验证',
  String captchaId = '',
  String validateType = '',
  String verifyUrl = '',
  String fallbackUrl = '',
}) {
  final title = message.trim();
  return showFloatingDialog<HoboVerificationResult>(
    context: context,
    child: _CaptchaDialog(
      title: title.isEmpty ? '请完成验证' : title,
      captchaId: captchaId.trim(),
      validateType: validateType.trim(),
      verifyUrl: verifyUrl.trim(),
      fallbackUrl: fallbackUrl.trim(),
    ),
  );
}

class _CaptchaDialog extends StatefulWidget {
  const _CaptchaDialog({
    required this.title,
    required this.captchaId,
    required this.validateType,
    required this.verifyUrl,
    required this.fallbackUrl,
  });

  final String title;
  final String captchaId;
  final String validateType;
  final String verifyUrl;
  final String fallbackUrl;

  @override
  State<_CaptchaDialog> createState() => _CaptchaDialogState();
}

class _CaptchaDialogState extends State<_CaptchaDialog> {
  WebViewController? _web;
  bool _loading = true;
  bool _closedByUser = false;
  String? _error;
  Timer? _timeout;
  int _attempt = 0;

  bool get _hasCaptchaId => widget.captchaId.isNotEmpty;

  String get _webFallbackTarget {
    if (widget.verifyUrl.isNotEmpty) return widget.verifyUrl;
    if (widget.fallbackUrl.isNotEmpty) return widget.fallbackUrl;
    return 'https://m.weibo.cn/';
  }

  @override
  void initState() {
    super.initState();
    if (_hasCaptchaId) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadWidget());
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _timeout?.cancel();
    super.dispose();
  }

  Future<void> _loadWidget() async {
    final token = ++_attempt;
    _timeout?.cancel();
    setState(() {
      _loading = true;
      _closedByUser = false;
      _error = null;
    });
    final dark = Theme.of(context).brightness == Brightness.dark;
    try {
      final repo = context.read<Repo>();
      final cookies = repo.session?.cookies ?? const <String, String>{};
      if (cookies.isNotEmpty) {
        try {
          await CookieVault.plant(cookies);
        } on Object {
          // 测试环境或平台未就绪时不阻断。
        }
      }
      if (!mounted || token != _attempt) return;
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setUserAgent(Api.webUa)
        ..addJavaScriptChannel(
          'HoboVerify',
          onMessageReceived: (msg) => _onChannelMessage(token, msg.message),
        )
        ..setNavigationDelegate(
          NavigationDelegate(
            onWebResourceError: (err) {
              if (!mounted || token != _attempt) return;
              if (err.isForMainFrame == true) {
                _timeout?.cancel();
                setState(() {
                  _loading = false;
                  _error = '验证组件加载失败（${err.description}）';
                });
              }
            },
          ),
        );
      final html = buildWeiboCaptchaHtml(
        captchaId: widget.captchaId,
        validateType: widget.validateType,
        dark: dark,
      );
      await controller.loadHtmlString(html, baseUrl: 'https://m.weibo.cn/');
      if (!mounted || token != _attempt) return;
      setState(() => _web = controller);
      _timeout = Timer(const Duration(seconds: 15), () {
        if (!mounted || token != _attempt || !_loading) return;
        setState(() {
          _loading = false;
          _error = '验证组件加载超时，请重试或前往网页完成验证';
        });
      });
    } on Object catch (e) {
      if (!mounted || token != _attempt) return;
      _timeout?.cancel();
      setState(() {
        _loading = false;
        _error = '无法初始化验证组件：$e';
      });
    }
  }

  void _onChannelMessage(int token, String raw) {
    if (!mounted || token != _attempt) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final status = decoded['status']?.toString() ?? '';
      switch (status) {
        case 'ready':
          _timeout?.cancel();
          setState(() {
            _loading = false;
            _closedByUser = false;
            _error = null;
          });
        case 'success':
          _timeout?.cancel();
          final dataRaw = decoded['data'];
          final fields = <String, String>{};
          if (dataRaw is Map) {
            for (final entry in dataRaw.entries) {
              final k = entry.key.toString().trim();
              final v = entry.value?.toString().trim() ?? '';
              if (k.isNotEmpty && v.isNotEmpty) fields[k] = v;
            }
          }
          if (fields.isNotEmpty) {
            Navigator.of(context).pop(HoboVerificationResult(fields: fields));
          } else {
            setState(() {
              _loading = false;
              _error = '验证结果为空，请重试';
            });
          }
        case 'close':
          _timeout?.cancel();
          setState(() {
            _loading = false;
            _closedByUser = true;
          });
        case 'error':
          _timeout?.cancel();
          final message = decoded['message']?.toString().trim() ?? '';
          setState(() {
            _loading = false;
            _error = message.isEmpty ? '验证码加载失败，请重试或前往网页验证' : message;
          });
      }
    } on Object {
      // 忽略无法解析的通道消息。
    }
  }

  Future<void> _openWebFallback() async {
    final target = _webFallbackTarget;
    final navigator = Navigator.of(context);
    await openWeb(context, target, title: '安全验证');
    if (!mounted) return;
    navigator.pop(const HoboVerificationResult(completedInWeb: true));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final webHeight = math.min(380.0, math.max(280.0, screenHeight * 0.48));

    if (!_hasCaptchaId) {
      return AlertDialog(
        title: widget.title,
        showRim: false,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: _openWebFallback,
            child: const Text('前往网页验证'),
          ),
        ],
        child: Text(
          '微博当前未下发客户端内验证参数，请前往内置微博网页完成安全验证后返回重试。',
          style: AppTextStyle.footnote.of(context).copyWith(
            color: scheme.onSurfaceVariant,
            height: 1.45,
          ),
        ),
      );
    }

    return AlertDialog(
      title: widget.title,
      showRim: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: _openWebFallback,
          child: const Text('网页验证'),
        ),
        TextButton(
          onPressed: _loading ? null : _loadWidget,
          child: const Text('重新加载'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: webHeight,
              color: scheme.surfaceContainerHighest,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_web != null && _error == null && !_closedByUser)
                    WebViewWidget(controller: _web!),
                  if (_loading)
                    Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const ActivityIndicator(size: 22),
                          const SizedBox(height: 10),
                          Text(
                            '正在加载人机验证…',
                            style: AppTextStyle.caption1.of(context).copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (_closedByUser && !_loading)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '验证窗口已关闭',
                              style: AppTextStyle.footnote.of(context).copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextButton(
                              onPressed: _loadWidget,
                              child: const Text('重新打开验证'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (_error != null && !_loading)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: AppTextStyle.footnote.of(context).copyWith(
                            color: scheme.error,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '请按提示完成安全验证；如无法显示，可点下方「网页验证」',
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
