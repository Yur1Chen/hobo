import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/api.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/captcha_dialog.dart';
import 'package:prism_ui/prism_ui.dart';

void main() {
  group('parseVerificationRequired', () {
    test('error_type=captcha 的响应解析成需要验证并提取易盾 extra', () {
      final verify = parseVerificationRequired({
        'ok': 0,
        'msg': '本次操作存在异常，请验证后使用',
        'error_type': 'captcha',
        'errno': '105',
        'extra': 'abc123yidunid',
      });
      expect(verify, isA<VerificationRequired>());
      expect(verify, isA<ApiException>());
      expect(verify!.message, '本次操作存在异常，请验证后使用');
      expect(verify.errno, '105');
      expect(verify.captchaId, 'abc123yidunid');
      expect(verify.hasCaptchaId, isTrue);
      expect(verify.validateType, 'yidun');
    });

    test('显式下发 validate_type=geetest 与 btn.url 时完整保留', () {
      final verify = parseVerificationRequired({
        'ok': 0,
        'msg': '请完成验证',
        'error_type': 'captcha',
        'extra': 'gt_id_999',
        'validate_type': 'geetest',
        'btn': {'url': 'https://m.weibo.cn/security/verify'},
      });
      expect(verify, isNotNull);
      expect(verify!.captchaId, 'gt_id_999');
      expect(verify.validateType, 'geetest');
      expect(verify.verifyUrl, 'https://m.weibo.cn/security/verify');
    });

    test('老接口只有「请完成验证」文案也能识别', () {
      final verify = parseVerificationRequired({'ok': 0, 'msg': '请完成验证'});
      expect(verify, isNotNull);
      expect(verify!.message, '请完成验证');
      expect(verify.hasCaptchaId, isFalse);
    });

    test('普通失败不当成验证', () {
      expect(
        parseVerificationRequired({'ok': 0, 'msg': '操作频繁，请稍后再试'}),
        isNull,
      );
    });

    test('成功响应不触发验证', () {
      expect(
        parseVerificationRequired({
          'ok': 1,
          'data': {'following': true},
        }),
        isNull,
      );
    });

    test('只回 data 的成功响应不触发验证', () {
      expect(
        parseVerificationRequired({
          'data': {'following': true},
        }),
        isNull,
      );
    });

    test('error_type=captcha 即使带了 data 也要求验证', () {
      final verify = parseVerificationRequired({
        'ok': 0,
        'msg': '',
        'error_type': 'captcha',
        'data': {'url': 'https://m.weibo.cn/'},
      });
      expect(verify, isNotNull);
      expect(verify!.message, '请完成验证');
      expect(verify.verifyUrl, 'https://m.weibo.cn/');
    });
  });

  group('buildWeiboCaptchaHtml 与无参数兜底弹窗', () {
    test('生成包含官方 validate-loader 与易盾回退脚本的承载页', () {
      final html = buildWeiboCaptchaHtml(
        captchaId: 'demo_captcha_id',
        validateType: 'yidun',
        dark: true,
      );
      expect(html, contains('validate-loader.umd.cjs'));
      expect(html, contains('cstaticdun.126.net/load.min.js'));
      expect(html, contains('demo_captcha_id'));
      expect(html, contains('HoboVerify'));
      expect(html, contains('#1C1C1E'));
    });

    testWidgets('未下发 captchaId 时不再请求已废弃的图片接口，展示网页验证兜底', (tester) async {
      await tester.pumpWidget(
        PrismApp(
          theme: hoboTheme(brightness: Brightness.light, accentArgb: 0xFF007AFF),
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, child) => AdaptiveLayoutScope(
            layout: AdaptiveLayout.phone,
            child: ViewScope(
              size: const Size(412, 915),
              isMobile: true,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
          home: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () {
                  showHoboCaptchaDialog(
                    context,
                    message: '本次操作存在异常，请验证后使用',
                    fallbackUrl: 'https://m.weibo.cn/u/12345',
                  );
                },
                child: const Text('打开验证'),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      await tester.tap(find.text('打开验证'));
      await tester.pumpAndSettle();

      expect(find.text('本次操作存在异常，请验证后使用'), findsOneWidget);
      expect(find.text('前往网页验证'), findsOneWidget);
      expect(find.text('验证码加载失败，请稍后再试'), findsNothing);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('前往网页验证'), findsNothing);
    });
  });
}
