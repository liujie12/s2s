/// 应用入口。
///
/// 三件事在此汇合（M4-2 脚手架范围）：
///   1. Riverpod 作用域（PRD §6.7 状态管理定案）；
///   2. go_router 路由表（PRD §10.1 页面清单）；
///   3. Design Token 主题（I2 产物 lib/design_tokens.dart，43 项）。
///
/// 注意：**此处刻意不初始化高德地图 SDK**。PRD §6.5.1 规定必须先获得隐私协议
/// 同意才能写入合规声明，未同意不得构建地图组件。在 main() 里图省事初始化
/// 会直接导致上架驳回（🔴）。同意后的写入点在 features/map/amap_init_guard.dart，
/// 由隐私协议门（features/privacy/privacy_gate_screen.dart）调用。
library;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_motion.dart';
import 'core/network/api_client.dart';
import 'design_tokens.dart';
import 'features/auth/auth_network_wiring.dart';
import 'features/auth/fluwx_wechat_auth_bridge.dart';
import 'features/auth/wechat_auth_bridge.dart';
import 'features/message/realtime_wiring.dart';
import 'features/track/track_wiring.dart';
import 'router/app_router.dart';

/// 微信开放平台移动应用 AppID（编译期注入）。
///
/// 只经 `--dart-define=WECHAT_APP_ID=...` 提供，不写死在源码里；AppSecret 仅存服务端。
/// 缺省为空串时 [FluwxWechatAuthBridge.isAvailable] 为 false，微信登录按
/// 「暂未开放」提示处理，与接入前的行为一致。
const String _wechatAppId = String.fromEnvironment('WECHAT_APP_ID');

void main() {
  runApp(
    ProviderScope(
      // 组装根接线（KTD5）：把 features 侧的会话态/隐私态/设备标识/UUID
      // 焊接为 core 的 NetworkHooks。core 的 networkHooksProvider 默认抛
      // StateError，必须在此 override，否则首个经 dioProvider 的请求即失败。
      overrides: [
        networkHooksProvider.overrideWith(
          (ref) => ref.watch(wiredNetworkHooksProvider),
        ),
        // 微信授权桥：默认实现是「通道未配置」桩，此处换成 fluwx 真实实现。
        // 注入空 AppID 时桥自身判定不可用，登录页仍给出「暂未开放」。
        wechatAuthBridgeProvider.overrideWith((ref) {
          final bridge = FluwxWechatAuthBridge(appId: _wechatAppId);
          ref.onDispose(bridge.dispose);
          return bridge;
        }),
      ],
      child: const ZhaoYaZhaoApp(),
    ),
  );
}

/// 应用根组件。
///
/// 用 ConsumerStatefulWidget 而非 StatelessWidget：除路由表需读取隐私同意
/// 状态外，还须在生命周期内挂载埋点链观察者（[TrackLifecycleObserver]），
/// 把「进后台」「联网恢复」两个触发源接到埋点上报器（[130]）。
class ZhaoYaZhaoApp extends ConsumerStatefulWidget {
  const ZhaoYaZhaoApp({super.key});

  @override
  ConsumerState<ZhaoYaZhaoApp> createState() => _ZhaoYaZhaoAppState();
}

class _ZhaoYaZhaoAppState extends ConsumerState<ZhaoYaZhaoApp> {
  /// 埋点链生命周期观察者（进后台/联网恢复触发上报）。
  TrackLifecycleObserver? _trackObserver;

  /// 实时消息通道装配（登录连接、后台断开、事件合并刷新）。
  RealtimeWiring? _realtimeWiring;

  @override
  void initState() {
    super.initState();
    _trackObserver = TrackLifecycleObserver(
      readController: () => ref.read(trackControllerProvider),
    )..start();
    _realtimeWiring = RealtimeWiring(ref: ref)..start();
  }

  @override
  void dispose() {
    _realtimeWiring?.stop();
    _trackObserver?.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 上报器（FutureProvider）就绪、控制器首次可用时启动 30s 周期触发。
    // 用 listen 而非在 initState 里读：控制器依赖 path_provider 异步落盘，
    // initState 时点尚未就绪。
    ref.listen(trackControllerProvider, (previous, next) {
      if (previous == null && next != null) {
        next.startPeriodicFlush();
      }
    });

    return MaterialApp.router(
      title: '找丫找',
      routerConfig: ref.watch(routerProvider),
      theme: _buildTheme(),
      // 中文本地化（2026-10-30 新增）：出发时间滚轮用的 CupertinoDatePicker
      // 依赖 CupertinoLocalizations，缺配置时日期段显示英文「Oct 30」。
      // 只做中文，不开放语言切换（PRD 多语言本期不做）。
      locale: const Locale('zh'),
      supportedLocales: const [Locale('zh')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // 暗色模式与多语言本期不做（PRD §14.6 附近条目已明确）
      debugShowCheckedModeBanner: false,
    );
  }
}

/// 由 Design Token 构建 Material 主题。
///
/// 为什么集中在这里而非各页自己取 Token：颜色与字号一旦散落到各页，
/// Token 改动就无法一处生效，等于白做 Token 层。
/// 页面只在 Token 语义无法映射到 ThemeData 时才直接引用 AppColors。
///
/// 返回：配置好色板、字号与圆角的 ThemeData。
ThemeData _buildTheme() {
  const primary = Color(AppColors.primary);

  return ThemeData(
    useMaterial3: true,
    // 页面转场统一走 I4 的 motion/page（260ms，前进右侧滑入 / 返回左侧滑出）。
    // 时长由 PageTransitionsBuilder 提供，不必逐条路由改 pageBuilder。
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: AppPageTransitionsBuilder(),
        TargetPlatform.iOS: AppPageTransitionsBuilder(),
        TargetPlatform.macOS: AppPageTransitionsBuilder(),
        TargetPlatform.windows: AppPageTransitionsBuilder(),
        TargetPlatform.linux: AppPageTransitionsBuilder(),
        TargetPlatform.fuchsia: AppPageTransitionsBuilder(),
      },
    ),
    colorScheme: ColorScheme.fromSeed(
      seedColor: primary,
      primary: primary,
      // 显式指定而非让 fromSeed 推导：推导值与设计稿定稿色板会有偏差，
      // 而这些色值是经 WCAG 实测定稿的（条目 [43]），不能被算法改写
      surface: const Color(AppColors.surface),
      error: const Color(AppColors.error),
    ),
    scaffoldBackgroundColor: const Color(AppColors.background),
    dividerColor: const Color(AppColors.border),
    // 刻意不加 const：AppTypeScale.h1 等是自定义类 AppTextStyleToken 的实例，
    // Dart 的常量表达式不允许访问自定义类的属性（const_eval_property_access），
    // 若要加 const 就得把字号字面量抄进来，那会让 Token 失去单一真源。
    textTheme: TextTheme(
      headlineLarge: TextStyle(
        fontSize: AppTypeScale.h1.size,
        height: AppTypeScale.h1.lineHeight,
        color: Color(AppColors.textPrimary),
      ),
      titleLarge: TextStyle(
        fontSize: AppTypeScale.h2.size,
        height: AppTypeScale.h2.lineHeight,
        color: Color(AppColors.textPrimary),
      ),
      titleMedium: TextStyle(
        fontSize: AppTypeScale.h3.size,
        height: AppTypeScale.h3.lineHeight,
        color: Color(AppColors.textPrimary),
      ),
      bodyMedium: TextStyle(
        fontSize: AppTypeScale.body.size,
        height: AppTypeScale.body.lineHeight,
        color: Color(AppColors.textPrimary),
      ),
      bodySmall: TextStyle(
        fontSize: AppTypeScale.small.size,
        height: AppTypeScale.small.lineHeight,
        color: Color(AppColors.textSecondary),
      ),
      labelSmall: TextStyle(
        fontSize: AppTypeScale.caption.size,
        height: AppTypeScale.caption.lineHeight,
        color: Color(AppColors.textSecondary),
      ),
    ),
    cardTheme: CardThemeData(
      color: const Color(AppColors.surface),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: primary,
        foregroundColor: const Color(AppColors.surface),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),
    ),
  );
}
