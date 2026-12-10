/// 启动页 widget 测试。
///
/// 覆盖三件事：① 首帧是品牌底色且含字标；② 已同意 → 播完进首页；
/// ③ 未同意 → 播完进隐私协议门。用真实 [PrivacyConsentNotifier] 走
/// SharedPreferences mock，顺带锁住「读盘未完成不得提前分流」的时序。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhaoyazhao/core/ui/brand_mark.dart';
import 'package:zhaoyazhao/design_tokens.dart';
import 'package:zhaoyazhao/features/privacy/privacy_consent.dart';
import 'package:zhaoyazhao/features/splash/splash_screen.dart';
import 'package:zhaoyazhao/router/app_router.dart';

/// 隐私同意记录键（与 privacy_consent.dart 的私有键同名）。
const String _agreedVersionKey = 's2s.privacy.agreedVersion';

void main() {
  /// 构造只含启动页与两个落点页的最小路由表。
  ///
  /// 参数：无。
  /// 返回：[GoRouter] 实例，起点为 /splash。
  GoRouter buildRouter() {
    return GoRouter(
      initialLocation: AppRoutes.splash,
      routes: [
        GoRoute(
          path: AppRoutes.splash,
          builder: (context, state) => const SplashScreen(),
        ),
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('home'))),
        ),
        GoRoute(
          path: AppRoutes.privacyGate,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('privacy-gate'))),
        ),
      ],
    );
  }

  /// 挂载启动页。
  ///
  /// 参数：[tester] 测试器。
  /// 返回：[Future<GoRouter>] 挂载完成后的路由实例。
  Future<GoRouter> pumpSplash(WidgetTester tester) async {
    final router = buildRouter();
    await tester.pumpWidget(
      ProviderScope(child: MaterialApp.router(routerConfig: router)),
    );
    await tester.pump();
    return router;
  }

  testWidgets('首帧为品牌底色，含品牌符号、字标与双行宣传语', (tester) async {
    SharedPreferences.setMockInitialValues(const <String, Object>{});

    await pumpSplash(tester);

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, const Color(AppColors.primary));
    expect(find.text('找丫找'), findsOneWidget);
    expect(find.text(kSplashSloganLead), findsOneWidget);
    expect(find.text(kSplashSloganPunch), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter is BrandMarkPainter,
      ),
      findsOneWidget,
      reason: '品牌符号必须由共用 BrandMarkPainter 绘制',
    );

    // 推进到分流完成，避免留下未完成的动画与定时器。
    await tester.pump(const Duration(milliseconds: kSplashMinVisibleMs));
    await tester.pumpAndSettle();
  });

  testWidgets('未同意：启动页播完后进隐私协议门', (tester) async {
    SharedPreferences.setMockInitialValues(const <String, Object>{});

    await pumpSplash(tester);
    await tester.pump(const Duration(milliseconds: kSplashMinVisibleMs));
    await tester.pumpAndSettle();

    expect(find.text('privacy-gate'), findsOneWidget);
    expect(find.text('home'), findsNothing);
  });

  testWidgets('已同意：启动页播完后进首页', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      _agreedVersionKey: kCurrentPrivacyPolicyVersion,
    });

    await pumpSplash(tester);
    await tester.pump(const Duration(milliseconds: kSplashMinVisibleMs));
    await tester.pumpAndSettle();

    expect(find.text('home'), findsOneWidget);
    expect(find.text('privacy-gate'), findsNothing);
  });
}
