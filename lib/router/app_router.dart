/// 路由表（PRD §10.1 页面清单）。
///
/// 用 go_router 而非 Navigator 1.0：声明式路由表能把「有哪些页面」这件事
/// 收在一个文件里，接棒人一眼看全；且深链与返回栈行为由路由表统一定义，
/// 不散落在各页的 push 调用里。
///
/// M4 范围 = PRD §10.1 中 P0 且属五大闭环的 12 项（说明文档 §2.7）。
/// [127] 前端段补入 `my-publish-screen`（我的模块降级实现：列表 + 基础操作，
/// 说明文档 §2.7「🔶 降级实现」），故现为 13 项。
/// 其余页面（收藏 / 设置等）不在 M4，本表**刻意不注册**——
/// 注册空壳会让人误以为已实现。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'home_shell.dart';
import '../domain/category_tree.dart';
import '../domain/route_pair.dart';
import '../features/auth/login_screen.dart';
import '../features/cert/cert_models.dart';
import '../features/cert/qualification_form_screen.dart';
import '../features/cert/realname_form_screen.dart';
import '../features/cert/trust_screen.dart';
import '../features/contact/contact_screen.dart';
import '../features/detail/detail_screen.dart';
import '../features/discovery/list_screen.dart';
import '../features/favorite/favorite_screen.dart';
import '../features/feedback/feedback_screen.dart';
import '../features/map/map_screen.dart';
import '../features/message/conversation_screen.dart';
import '../features/message/message_dto.dart';
import '../features/message/message_list_screen.dart';
import '../features/notify/notification_screen.dart';
import '../features/post/my_publish_screen.dart';
import '../features/privacy/privacy_consent.dart';
import '../features/privacy/privacy_gate_screen.dart';
import '../features/profile/profile_edit_screen.dart';
import '../features/profile/profile_screen.dart';
import '../features/publish/ai_confirm_args.dart';
import '../features/publish/ai_confirm_screen.dart';
import '../features/publish/ai_dialog_screen.dart';
import '../features/publish/category_selector_screen.dart';
import '../features/publish/cert_modal_screen.dart';
import '../features/publish/map_selector_screen.dart';
import '../features/publish/publish_form_state.dart';
import '../features/publish/publish_screen.dart';
import '../features/publish/publish_screen_args.dart';
import '../features/publish/publish_success_screen.dart';
import '../features/publish/route_pair_picker_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/splash/splash_screen.dart';

/// 路由路径常量。
///
/// 为什么用常量而非字面量：路径要在跳转处、路由表、埋点三个地方出现，
/// 写错字面量只会在运行时白屏，用常量则编译期就报错。
class AppRoutes {
  const AppRoutes._();

  // ── 准入 ──
  /// 冷启动品牌启动页（PRD §10.1 splash-screen）：无交互，播完即分流。
  static const String splash = '/splash';
  static const String privacyGate = '/privacy-gate';
  static const String login = '/login';

  /// 绑定手机号（B2-6a 懒绑定；复用 [LoginScreen] 的 bindMode）。
  static const String bindPhone = '/auth/bind-phone';

  // ── 底部 Tab ──
  static const String home = '/';
  static const String messages = '/messages';
  static const String profile = '/profile';

  /// 编辑资料（个人中心头部卡进入；顶层全屏页，不带底部导航）。
  static const String profileEdit = '/profile/edit';

  /// 会话详情（挂在「消息」分支下，切 Tab 不丢会话栈）。
  static const String messageDetail = '/messages/:id';

  /// 会话详情（从详情页 / 中转页进入的**顶层**全屏页，不带底部导航）。
  ///
  /// 与 [messageDetail] 是同一个页面的两条路由：设计稿 §03 的会话详情没有底部
  /// 导航；且从顶层路由（详情页）push 一条 shell 分支路径会构造出第二套 shell，
  /// 真机表现为「有底栏、内容全白」。故入口侧走顶层路由，Tab 侧仍留在分支内。
  static const String chatDetail = '/chat/:id';

  // ── 首页内视图（不占底部 Tab，与地图共享筛选态，见 PRD §10.1）──
  static const String list = '/list';

  // ── 核心闭环 ──
  static const String detail = '/detail/:id';
  static const String publish = '/publish';
  static const String aiConfirm = '/publish/ai-confirm';
  static const String aiDialog = '/publish/ai-dialog';
  static const String publishSuccess = '/publish/success';
  static const String contact = '/contact/:id';

  // ── 我的模块（Batch1 降级实现：只做列表与基础操作）[127] 前端段 ──
  static const String myPublish = '/my-publish';

  // ── 我的模块（B2-11 实装：收藏 / 通知 / 设置）──
  static const String favorites = '/favorites';
  static const String notifications = '/notifications';
  static const String settings = '/settings';

  /// 意见反馈（2026-12-04）：设置页「关于」组入口。
  static const String feedback = '/settings/feedback';

  // ── 认证 ──
  static const String trust = '/trust';
  static const String trustRealname = '/trust/realname';
  static const String trustQualification = '/trust/qualification';

  // ── 模态（PRD §10.1 三个模态）──
  static const String categorySelector = '/modal/category';
  static const String mapSelector = '/modal/map-picker';

  /// 起终点选择页（发布侧专用，R2）。
  static const String routePairPicker = '/publish/route-pair';
  static const String certModal = '/modal/cert';
}

/// 应用路由表。
///
/// 做成 Provider 而非全局常量的原因：路由需要读隐私同意状态来决定是否
/// 强制跳转协议门（PRD §6.5.1）。这层拦截必须放在路由，而不是各页自查——
/// 各页自查等于每加一页就多一个可能漏判的地方，而漏判的后果是上架驳回。
final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: AppRoutes.splash,

    // 同意状态一变就重算重定向。没有它，用户在协议门点「同意」后仍会停在门内。
    refreshListenable: _ConsentListenable(ref),

    /// 隐私协议门守卫。
    ///
    /// 返回：需要跳转时返回目标路径，无需跳转返回 null。
    redirect: (context, state) {
      // 启动页自行决定去向（需等首帧动效与同意态读盘完成）；此处放行，
      // 否则刚进启动页就会被守卫改写，品牌首帧一闪而过。
      if (state.matchedLocation == AppRoutes.splash) return null;

      final status = ref.read(privacyConsentProvider);
      final atGate = state.matchedLocation == AppRoutes.privacyGate;

      // unknown 表示本地存储还没读完。此时不跳转，避免已同意的用户
      // 在冷启动瞬间闪一下协议门（PRD §6.5.1 三态设计的用意）。
      if (status == PrivacyConsentStatus.unknown) return null;

      if (status != PrivacyConsentStatus.agreed) {
        return atGate ? null : AppRoutes.privacyGate;
      }
      // 已同意却还停在门上，放回首页
      return atGate ? AppRoutes.home : null;
    },
    routes: _routes,
  );
});

/// 把 Riverpod 的状态变化转成 go_router 能听的 Listenable。
///
/// go_router 的 refreshListenable 只认 Listenable，而 Riverpod 用的是
/// listen 回调，二者需要这层适配。
class _ConsentListenable extends ChangeNotifier {
  _ConsentListenable(Ref ref) {
    ref.listen(privacyConsentProvider, (_, _) => notifyListeners());
  }
}

/// 路由定义。
///
/// 路由表分两层：
/// - [StatefulShellRoute] 承载底部四 Tab 壳（PRD §10.2）的三个持久分支
///   「丫圈（地图/列表）」「消息（会话列表）」「我的」。中间的「发布」键由
///   HomeShell 直接 push `/publish` 覆盖整个壳（发布页无底部 Tab，见
///   home_shell.dart 头注）。
/// - 其余页面（登录/详情/发布流程/联系/我的发布/信任/模态）为顶层路由，
///   由壳内 push 后覆盖底部导航，属标准「全屏页」语义。
final List<RouteBase> _routes = [
  GoRoute(
    path: AppRoutes.splash,
    builder: (context, state) => const SplashScreen(),
  ),
  GoRoute(
    path: AppRoutes.privacyGate,
    builder: (context, state) => const PrivacyGateScreen(),
  ),
  StatefulShellRoute.indexedStack(
    builder: (context, state, navigationShell) =>
        HomeShell(navigationShell: navigationShell),
    branches: [
      // 丫圈：地图（/）与列表（/list）是同层级两视图，靠 context.go 互切。
      StatefulShellBranch(
        routes: [
          GoRoute(
            path: AppRoutes.home,
            builder: (context, state) => const MapScreen(),
          ),
          GoRoute(
            path: AppRoutes.list,
            builder: (context, state) => const ListScreen(),
          ),
        ],
      ),
      // 消息：会话列表（服务号 + 会话行）。会话详情作为子路由挂在本分支，
      // 使切 Tab 不丢会话栈（R33 / 计划 U11 测试场景）。
      StatefulShellBranch(
        routes: [
          GoRoute(
            path: AppRoutes.messages,
            builder: (context, state) => const MessageListScreen(),
            routes: [
              GoRoute(
                // 子路由用相对路径（go_router 约定），对外路径为 [AppRoutes.messageDetail]。
                path: ':id',
                builder: (context, state) => ConversationScreen(
                  conversationId:
                      int.tryParse(state.pathParameters['id'] ?? '') ?? -1,
                  // extra 传 [ConversationDto]（列表行），供标题、头像与取号跳转；
                  // 深链/推送允许为空，此时只缺帖子上下文，消息主链照常可用。
                  peer: state.extra is ConversationDto
                      ? state.extra! as ConversationDto
                      : null,
                ),
              ),
            ],
          ),
        ],
      ),
      // 我的：个人中心。
      StatefulShellBranch(
        routes: [
          GoRoute(
            path: AppRoutes.profile,
            // [B2-11]：profile-screen 由占位屏转为真页（头部 + 五入口 + 退出登录）。
            builder: (context, state) => const ProfileScreen(),
          ),
        ],
      ),
    ],
  ),
  GoRoute(
    path: AppRoutes.login,
    builder: (context, state) => const LoginScreen(),
  ),
  GoRoute(
    path: AppRoutes.bindPhone,
    builder: (context, state) => const LoginScreen(bindMode: true),
  ),
  GoRoute(
    path: AppRoutes.detail,
    // 路径参数是 URL 字符串，帖子 ID 的域内类型为 int（契约 PostIdPath 为
    // int64，详细设计 §10.4.3），故解析收敛在路由这一处。
    // 解析失败取 -1 而不是抛异常：非法深链（如 /detail/abc）在语义上等于
    // 「这条信息不存在」，走 provider 返回 null → 页面显示「信息不存在」，
    // 与「已下架」是同一种用户可理解的结果；抛异常只会白屏。
    builder: (context, state) => DetailScreen(
      listingId: int.tryParse(state.pathParameters['id'] ?? '') ?? -1,
      // extra 传 [DetailScreenArgs]（是否来自「我的收藏」+ 列表已加载的收藏态，
      // KTD4）；允许为空是为了让深链可被直接访问，空即「未知来源」。
      args: state.extra is DetailScreenArgs
          ? state.extra as DetailScreenArgs
          : const DetailScreenArgs(),
    ),
  ),
  GoRoute(
    path: AppRoutes.publish,
    // extra 传 [PublishScreenArgs]（初始表单 + 编辑态信息，[B2-8]）；
    // 允许为空是为了让路由可被直接访问时不崩，空则退化为空白新建表单。
    builder: (context, state) => PublishScreen(
      args: state.extra is PublishScreenArgs
          ? state.extra as PublishScreenArgs
          : const PublishScreenArgs(),
    ),
  ),
  GoRoute(
    path: AppRoutes.aiConfirm,
    // extra 传 [AiConfirmArgs] —— 含表单快照（§5.10 Step 2 的 scope）、模式①
    // 的一句话、图片媒体 ID、是否抢发。允许为空是为了让路由可被直接访问时
    // 不崩，空则退化为空白表单（同 publish 路由的取向）。
    builder: (context, state) => AiConfirmScreen(
      args: state.extra is AiConfirmArgs
          ? state.extra as AiConfirmArgs
          : const AiConfirmArgs(),
    ),
  ),
  GoRoute(
    path: AppRoutes.aiDialog,
    // 模式③ 对话式一问一答（PRD §5.9）：每屏 1 问，无入参（从头开始问）。
    builder: (context, state) => const AiDialogScreen(),
  ),
  GoRoute(
    path: AppRoutes.publishSuccess,
    // extra 为提交时的表单快照（`PublishFormState?`），用于算 §9.8 档位；
    // 为空时按 🔴 档展示。
    builder: (context, state) =>
        PublishSuccessScreen(form: state.extra as PublishFormState?),
  ),
  GoRoute(
    path: AppRoutes.contact,
    // 解析口径同 detail 路由（详细设计 §10.4.3）。
    builder: (context, state) => ContactScreen(
      listingId: int.tryParse(state.pathParameters['id'] ?? '') ?? -1,
    ),
  ),
  GoRoute(
    path: AppRoutes.chatDetail,
    // 从详情页 / 中转页进入会话（R2 / R34）：顶层全屏，设计与「不带底部导航」
    // 对齐；extra 口径与 [AppRoutes.messageDetail] 相同（可空，只缺标题上下文）。
    builder: (context, state) => ConversationScreen(
      conversationId: int.tryParse(state.pathParameters['id'] ?? '') ?? -1,
      peer: state.extra is ConversationDto
          ? state.extra! as ConversationDto
          : null,
    ),
  ),
  GoRoute(
    path: AppRoutes.myPublish,
    // [127] 前端段：my-publish-screen 落地（此前「我的发布」无此路由，
    // 发布成功页第二出口只能临时降级到 profile，见 publish_success_screen 注释）。
    builder: (context, state) => const MyPublishScreen(),
  ),
  GoRoute(
    path: AppRoutes.favorites,
    // [B2-11]：我的收藏（my-favorite-screen）。
    builder: (context, state) => const FavoriteScreen(),
  ),
  GoRoute(
    path: AppRoutes.notifications,
    // [B2-11]：通知中心（notification-screen）。
    builder: (context, state) => const NotificationScreen(),
  ),
  GoRoute(
    path: AppRoutes.settings,
    // [B2-11]：设置（settings-screen）。
    builder: (context, state) => const SettingsScreen(),
  ),
  GoRoute(
    path: AppRoutes.feedback,
    // 2026-12-04：意见反馈（feedback-screen）；2026-12-07 起入口迁到「我的」页，
    // 与「设置」并列（设置页不再重复）。
    builder: (context, state) => const FeedbackScreen(),
  ),
  GoRoute(
    path: AppRoutes.profileEdit,
    // 2026-11-02：编辑资料（profile-edit-screen），入口在个人中心头部卡。
    builder: (context, state) => const ProfileEditScreen(),
  ),
  GoRoute(
    path: AppRoutes.trust,
    // [B2-11]：按设计稿 `trust-screen` 转真为「信任与认证」状态总览
    // （第一层实名 + 第二层资质 + 我的信任指标）；原实名表单下移为二级路由
    // [AppRoutes.trustRealname]（`/trust/realname`）。
    builder: (context, state) => const TrustScreen(),
  ),
  GoRoute(
    path: AppRoutes.trustRealname,
    builder: (context, state) => const RealnameFormScreen(),
  ),
  GoRoute(
    path: AppRoutes.trustQualification,
    // 资质添加 / 编辑共用本页：`extra` 传 `CertQualification` 即编辑态（回填），
    // 传空为添加态（2026-10-28 起没有证件类型，不再需要 `?type=` 预选）。
    builder: (context, state) => QualificationFormScreen(
      initialQualification: state.extra is CertQualification
          ? state.extra! as CertQualification
          : null,
    ),
  ),
  // ── 模态：用 fullscreenDialog 语义，返回栈行为与页面不同 ──
  GoRoute(
    path: AppRoutes.categorySelector,
    // extra 传入已选叶子 ID（可空），用于打开时展开到该分支。
    // 用 extra 而非 query 参数：它是一个 int? 而非字符串，
    // 走 query 要在两侧各做一次解析，而解析失败的表现是静默不回填。
    pageBuilder: (context, state) => MaterialPage(
      fullscreenDialog: true,
      child: CategorySelectorScreen(initialLeafId: state.extra as int?),
    ),
  ),
  GoRoute(
    path: AppRoutes.mapSelector,
    // extra 传入已选坐标与门牌（可空），用于打开时把准星定位到当前位置。
    // 回传 [MapPickResult]；取消/返回时为 null。
    pageBuilder: (context, state) {
      final args = state.extra as MapSelectorArgs?;
      return MaterialPage(
        fullscreenDialog: true,
        child: MapSelectorScreen(
          initialLat: args?.lat,
          initialLng: args?.lng,
          initialDoorNumber: args?.doorNumber ?? '',
          purpose: args?.purpose ?? MapSelectorPurpose.publish,
          initialRadius: args?.radius ?? '5',
        ),
      );
    },
  ),
  GoRoute(
    path: AppRoutes.routePairPicker,
    // extra 传入进入前的起终点（可空），用于回填两行；回传 [RoutePair]，
    // 取消/返回时为 null（表单保留进入前的值，R14）。
    pageBuilder: (context, state) => MaterialPage(
      fullscreenDialog: true,
      child: RoutePairPickerScreen(initial: state.extra as RoutePair?),
    ),
  ),
  GoRoute(
    path: AppRoutes.certModal,
    // 用 CustomTransitionPage 而非 MaterialPage：抽屉是半透明的，
    // 需要透出下层的发布页，而 MaterialPage 没有 opaque 开关。
    pageBuilder: (context, state) => CustomTransitionPage<bool>(
      opaque: false,
      barrierDismissible: false,
      transitionsBuilder: (context, animation, secondary, child) =>
          FadeTransition(opacity: animation, child: child),
      child: CertModalScreen(
        // 直达此路由（深链、误跳）时没有 extra，退到「个人资质」——
        // 断言崩掉比显示一个略泛化的资质名更糟。
        cert:
            state.extra as RequiredCert? ?? RequiredCert.personalQualification,
      ),
    ),
  ),
];
