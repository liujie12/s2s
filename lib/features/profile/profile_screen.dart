/// 个人中心页（PRD §10.1 `profile-screen`；[B2-11]）。
///
/// 结构（对齐设计稿 `buildProfile`）：头部卡（头像 + 昵称/脱敏号 + 实名状态）
/// → 六个入口行（我的发布/我的收藏/通知中心/信任与认证/意见反馈/设置）→ 退出登录。
///
/// 数据两条流：头部取 [myProfileProvider]（`GET /users/me`），入口右侧角标取
/// [myPageBadgesProvider]（并行聚合三路）。角标独立降级：未就绪时不显右值，
/// 入口仍可点——不因角标失败挡住导航。
///
/// 退出登录：二次确认后调 `AuthSessionNotifier.signOut()`（清内存会话 + 持久化
/// Token），不调服务端登出接口（与既有口径一致，见 auth_repository 头注）。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_error_code.dart';
import '../../core/network/api_exception.dart';
import '../../design_tokens.dart';
import '../../router/app_router.dart';
import '../auth/auth_repository.dart';
import 'profile_dto.dart';
import 'profile_provider.dart';

/// 个人中心页。
class ProfileScreen extends ConsumerWidget {
  /// 构造个人中心页。
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loggedIn = ref.watch(isLoggedInProvider);
    final profileAsync = ref.watch(myProfileProvider);
    final badges = ref.watch(myPageBadgesProvider).asData?.value;

    return Scaffold(
      backgroundColor: Color(AppColors.background),
      // 色面资料头（2026-12-06 P2 方向 C）：150dp tint-1 + 4dp 深青压边。
      // 原 48dp 白 AppBar + 白卡资料头整页高饱和色仅 0.3%；改为浅青头部后
      // 约 18.4%，深色只留在压边、实名 chip 与数字上，不给整块深底。
      appBar: AppBar(
        toolbarHeight: 150,
        backgroundColor: Color(AppColors.primaryTint1),
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        centerTitle: false,
        titleSpacing: AppSpacing.lg,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '我的',
              style: TextStyle(
                fontSize: AppTypeScale.small.size,
                fontWeight: FontWeight.w600,
                // tint-1 上正文 12.05:1。
                color: Color(AppColors.textPrimary),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (loggedIn)
              _HeaderCard(
                profileAsync: profileAsync,
                onEdit: () => context.push(AppRoutes.profileEdit),
              )
            else
              _SignedOutHeader(onLogin: () => context.push(AppRoutes.login)),
            const SizedBox(height: AppSpacing.sm),
            if (loggedIn) _HeaderStats(badges: badges),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(4),
          child: Container(height: 4, color: Color(AppColors.primaryDark)),
        ),
      ),
      body: loggedIn
          ? RefreshIndicator(
              onRefresh: () async {
                await Future.wait<void>([
                  ref.read(myProfileProvider.notifier).refresh(),
                  ref.read(myPageBadgesProvider.notifier).refresh(),
                ]);
              },
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  _EntryGroup(
                    badges: badges,
                    realnamePassed:
                        profileAsync.asData?.value.isRealnamePassed ?? false,
                    onTapMyPublish: () => context.push(AppRoutes.myPublish),
                    onTapFavorites: () => context.push(AppRoutes.favorites),
                    onTapNotifications: () =>
                        context.push(AppRoutes.notifications),
                    onTapTrust: () => context.push(AppRoutes.trust),
                    onTapFeedback: () => context.push(AppRoutes.feedback),
                    onTapSettings: () => context.push(AppRoutes.settings),
                  ),
                  _SignOutButton(
                    onPressed: () => _confirmSignOut(context, ref),
                  ),
                ],
              ),
            )
          // 未登录形态已在头部给出登录入口，正文不再重复一张白卡。
          : ListView(padding: EdgeInsets.zero, children: const []),
    );
  }

  /// 退出登录二次确认；确认后清本地会话并回到首页。
  ///
  /// 参数：[context] 构建上下文（用于弹窗与跳转）；[ref] Riverpod 句柄。
  /// 返回：[Future<void>]。
  Future<void> _confirmSignOut(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text('退出后需重新登录才能发布与联系。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              '退出登录',
              style: TextStyle(color: Color(AppColors.errorText)),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    ref.read(authSessionProvider.notifier).signOut();
    if (context.mounted) context.go(AppRoutes.home);
  }
}

/// 头部卡：头像 + 昵称/脱敏号 + 实名状态行。
///
/// 整卡可点进入「编辑资料」（PRD §3.4.2，2026-11-02）；头像右下角相机角标
/// 负责把「可编辑」这件事显性化，避免无图占位圆看起来不可点。
class _HeaderCard extends StatelessWidget {
  /// 构造头部卡。
  ///
  /// 参数：[profileAsync] 本人资料三态；[onEdit] 点击头部进入编辑资料的回调。
  const _HeaderCard({required this.profileAsync, required this.onEdit});

  /// 本人资料三态。
  final AsyncValue<MyProfileDto> profileAsync;

  /// 点击头部进入编辑资料的回调。
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 64,
      child: profileAsync.when(
        loading: () => const _HeaderSkeleton(),
        error: (error, _) => _HeaderError(error: asApiException(error)),
        data: (profile) => InkWell(
          onTap: onEdit,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Row(
            children: [
              _Avatar(url: profile.avatarUrl, showEditBadge: true, size: 64),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            _displayName(profile),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: AppTypeScale.h3.size,
                              fontWeight: FontWeight.w700,
                              color: Color(AppColors.textPrimary),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        _RealnameChip(passed: profile.isRealnamePassed),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '资质认证待完成',
                      style: TextStyle(
                        fontSize: AppTypeScale.small.size,
                        // tint-1 上不用次级灰（3.97:1），统一 primaryDark 6.1:1。
                        color: Color(AppColors.primaryDark),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 头部展示名：**只显昵称**（2026-11-13 裁定）。
  ///
  /// 原来拼的是「昵称 + phone_mask」，微信用户未绑手机时 phone_mask 是一串
  /// 占位（`微信用户R_Jpc8`），拼出来像账号 ID，用户看不懂。手机号属账号
  /// 信息，放「设置 → 账号与安全」展示即可。
  ///
  /// 参数：[profile] 本人资料。
  /// 返回：String 展示名。
  static String _displayName(MyProfileDto profile) => profile.nickname;
}

/// 未登录头部（退出登录后的默认形态）。
///
/// 只呈现「未登录」与一个登录入口，不渲染任何账号数据；登录成功后本页随
/// `isLoggedInProvider` 重建为已登录形态。
class _SignedOutHeader extends StatelessWidget {
  /// 构造未登录头部。
  ///
  /// 参数：[onLogin] 点击「登录 / 注册」的回调。
  const _SignedOutHeader({required this.onLogin});

  /// 登录入口回调。
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 64,
      child: Row(
        children: [
          const _Avatar(url: null, size: 64),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '未登录',
                  style: TextStyle(
                    fontSize: AppTypeScale.h3.size,
                    fontWeight: FontWeight.w700,
                    color: Color(AppColors.textPrimary),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '登录后可发布、收藏与联系',
                  style: TextStyle(
                    fontSize: AppTypeScale.small.size,
                    // tint-1 上统一 primaryDark，不用次级灰。
                    color: Color(AppColors.primaryDark),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          ElevatedButton(
            onPressed: onLogin,
            style: ElevatedButton.styleFrom(
              backgroundColor: Color(AppColors.primary),
              foregroundColor: Colors.white,
              elevation: 0,
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
            ),
            child: Text(
              '登录 / 注册',
              style: TextStyle(
                fontSize: AppTypeScale.small.size,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 头像（无图时纯色占位圆）。
///
/// [showEditBadge] 为 true 时在右下角叠一个相机角标，向用户提示「点头像可编辑」。
class _Avatar extends StatelessWidget {
  /// 构造头像。
  ///
  /// 参数：[url] 头像 URL（可空）；[showEditBadge] 是否显示相机角标；
  ///   [size] 直径（资料头 64，未登录同尺寸）。
  const _Avatar({
    required this.url,
    this.showEditBadge = false,
    this.size = 56,
  });

  /// 头像 URL。
  final String? url;

  /// 是否显示相机角标。
  final bool showEditBadge;

  /// 头像直径。
  final double size;

  @override
  Widget build(BuildContext context) {
    final avatar = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        // tint-1 头部上用 tint-2 圆，避免头像与底色糊在一起。
        color: Color(AppColors.primaryTint2),
        shape: BoxShape.circle,
        border: Border.all(color: Color(AppColors.surface), width: 3),
      ),
      clipBehavior: Clip.antiAlias,
      child: url == null
          ? null
          : Image.network(
              url!,
              fit: BoxFit.cover,
              // 头像加载失败退回占位圆，不显示破图。
              errorBuilder: (context, error, stack) => const SizedBox.shrink(),
            ),
    );
    if (!showEditBadge) return avatar;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          avatar,
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: Color(AppColors.primary),
                shape: BoxShape.circle,
                border: Border.all(color: Color(AppColors.surface), width: 2),
              ),
              child: const Icon(Icons.photo_camera,
                  size: 10, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}

/// 头部骨架（首屏加载态）。
///
/// 色面头上不用灰色骨架块（`border` 在 tint-1 上偏脏），改用 70% 白块，
/// 既是骨架也是亮面，避免加载瞬间头部塌回灰白。
class _HeaderSkeleton extends StatelessWidget {
  /// 构造头部骨架。
  const _HeaderSkeleton();

  @override
  Widget build(BuildContext context) {
    final block = Color(AppColors.surface).withValues(alpha: 0.7);
    return Row(
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(color: block, shape: BoxShape.circle),
        ),
        const SizedBox(width: AppSpacing.md),
        Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 140,
              height: 18,
              decoration: BoxDecoration(
                color: block,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Container(
              width: 96,
              height: 12,
              decoration: BoxDecoration(
                color: block,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 头部错误态（本人资料拉取失败）。
///
/// 未登录 / 登录过期（`40101`）时额外给出「去登录」入口：该态下服务端只会
/// 返回「登录已过期」，若不给入口，新装用户与过期用户都无路可走到 `/login`。
class _HeaderError extends StatelessWidget {
  /// 构造头部错误态。
  ///
  /// 参数：[error] 归一后的 API 异常。
  const _HeaderError({required this.error});

  /// 归一后的 API 异常。
  final ApiException error;

  @override
  Widget build(BuildContext context) {
    final needLogin = error.code == ApiErrorCode.unauthorized;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          error.uiMessage,
          style: TextStyle(fontSize: AppTypeScale.body.size, color: Color(AppColors.textSecondary)),
        ),
        if (needLogin)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: TextButton(
              onPressed: () => context.push(AppRoutes.login),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 44),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                alignment: Alignment.centerLeft,
              ),
              child: const Text('去登录'),
            ),
          ),
      ],
    );
  }
}

/// 资料头下方的三枚数字胶囊（在架 / 收藏 / 未读）。
///
/// 数字取 [myPageBadgesProvider] 的聚合快照；未就绪时显「—」而不是隐藏，
/// 避免头部高度在一帧内跳动（150dp 色面不塌）。
class _HeaderStats extends StatelessWidget {
  /// 构造数字胶囊行。
  ///
  /// 参数：[badges] 角标快照（null＝未就绪）。
  const _HeaderStats({required this.badges});

  /// 角标快照。
  final MyPageBadges? badges;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _StatPill(
            label: '在架',
            value: badges == null ? '—' : '${badges!.activePosts}',
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: _StatPill(
            label: '收藏',
            value: badges == null ? '—' : '${badges!.favorites}',
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: _StatPill(
            label: '未读',
            value: badges == null ? '—' : '${badges!.unread}',
          ),
        ),
      ],
    );
  }
}

/// 单枚数字胶囊（40dp 高，tint-2 底 + primaryDark 字）。
class _StatPill extends StatelessWidget {
  /// 构造数字胶囊。
  ///
  /// 参数：[label] 指标名；[value] 指标值（未就绪为「—」）。
  const _StatPill({required this.label, required this.value});

  /// 指标名。
  final String label;

  /// 指标值。
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      decoration: BoxDecoration(
        color: Color(AppColors.primaryTint2),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: AppTypeScale.body.size,
              fontWeight: FontWeight.w700,
              // tint-2 上 primaryDark 4.99:1。
              color: Color(AppColors.primaryDark),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: AppTypeScale.small.size,
              color: Color(AppColors.primaryDark),
            ),
          ),
        ],
      ),
    );
  }
}

/// 实名状态 chip（已实名深青底白字，未实名白底描边）。
class _RealnameChip extends StatelessWidget {
  /// 构造实名 chip。
  ///
  /// 参数：[passed] 是否已通过实名认证。
  const _RealnameChip({required this.passed});

  /// 是否已通过实名认证。
  final bool passed;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: passed ? Color(AppColors.primaryDark) : Color(AppColors.surface),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: passed
            ? null
            : Border.all(color: Color(AppColors.primaryDark)),
      ),
      child: Text(
        passed ? '已实名' : '未实名',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          // 深青底用白字 7.44:1；白底用深青字 7.44:1。
          color: passed ? Colors.white : Color(AppColors.primaryDark),
        ),
      ),
    );
  }
}

/// 入口行组（六个入口，每行右侧角标 + chevron）。
class _EntryGroup extends StatelessWidget {
  /// 构造入口行组。
  ///
  /// 参数：[badges] 角标快照（null＝未就绪，不显右值）；[realnamePassed] 是否已实名；
  ///   [onTapMyPublish]/[onTapFavorites]/[onTapNotifications]/[onTapTrust]/
  ///   [onTapFeedback]/[onTapSettings] 各入口点击回调。
  const _EntryGroup({
    required this.badges,
    required this.realnamePassed,
    required this.onTapMyPublish,
    required this.onTapFavorites,
    required this.onTapNotifications,
    required this.onTapTrust,
    required this.onTapFeedback,
    required this.onTapSettings,
  });

  /// 角标快照。
  final MyPageBadges? badges;

  /// 是否已实名（决定「信任与认证」是否显示「去完善」）。
  final bool realnamePassed;

  /// 我的发布入口回调。
  final VoidCallback onTapMyPublish;

  /// 我的收藏入口回调。
  final VoidCallback onTapFavorites;

  /// 通知中心入口回调。
  final VoidCallback onTapNotifications;

  /// 信任与认证入口回调。
  final VoidCallback onTapTrust;

  /// 意见反馈入口回调。
  final VoidCallback onTapFeedback;

  /// 设置入口回调。
  final VoidCallback onTapSettings;

  @override
  Widget build(BuildContext context) {
    final badge = badges;
    return _CardShell(
      child: Column(
        children: [
          _EntryRow(
            label: '我的发布',
            value: badge == null ? null : '${badge.activePosts} 在架',
            onTap: onTapMyPublish,
          ),
          _EntryRow(
            label: '我的收藏',
            value: badge == null ? null : '${badge.favorites}',
            onTap: onTapFavorites,
          ),
          _EntryRow(
            label: '通知中心',
            value: badge == null ? null : '${badge.unread} 未读',
            // 设计稿 ②：提醒色只给「未读 / 去完善」，其余右值保持次级灰。
            emphasize: (badge?.unread ?? 0) > 0,
            onTap: onTapNotifications,
          ),
          _EntryRow(
            label: '信任与认证',
            value: realnamePassed ? null : '去完善',
            emphasize: !realnamePassed,
            onTap: onTapTrust,
          ),
          _EntryRow(
            label: '意见反馈',
            value: null,
            onTap: onTapFeedback,
          ),
          _EntryRow(
            label: '设置',
            value: null,
            onTap: onTapSettings,
            showDivider: false,
          ),
        ],
      ),
    );
  }
}

/// 单条入口行（listRow：左标签 + 右值 + 尾部 chevron）。
class _EntryRow extends StatelessWidget {
  /// 构造入口行。
  ///
  /// 参数：[label] 左标签；[value] 右值（null＝不建文本节点，chevron 仍渲染）；
  ///   [onTap] 点击回调；[showDivider] 是否显示行底分隔线（末行不显示）；
  ///   [emphasize] 右值是否用提醒色（仅未读 / 去完善，设计稿 ②）。
  const _EntryRow({
    required this.label,
    required this.value,
    required this.onTap,
    this.showDivider = true,
    this.emphasize = false,
  });

  /// 左标签。
  final String label;

  /// 右值（可空）。
  final String? value;

  /// 点击回调。
  final VoidCallback onTap;

  /// 是否显示行底分隔线。
  final bool showDivider;

  /// 右值是否使用提醒色（设计稿 ②：只给未读/去完善）。
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          border: showDivider
              ? Border(bottom: BorderSide(color: Color(AppColors.border)))
              : null,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: AppTypeScale.body.size,
                  color: Color(AppColors.textPrimary),
                ),
              ),
            ),
            if (value != null)
              Text(
                value!,
                style: TextStyle(
                  fontSize: AppTypeScale.body.size,
                  color: Color(
                    emphasize ? AppColors.accent : AppColors.textSecondary,
                  ),
                  fontWeight: emphasize ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            const SizedBox(width: AppSpacing.xs),
            Icon(Icons.chevron_right, size: 18, color: Color(AppColors.textPlaceholder)),
          ],
        ),
      ),
    );
  }
}

/// 退出登录按钮（danger，独立成段）。
class _SignOutButton extends StatelessWidget {
  /// 构造退出登录按钮。
  ///
  /// 参数：[onPressed] 点击回调（二次确认入口）。
  const _SignOutButton({required this.onPressed});

  /// 点击回调。
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    // 语义弱化（J13）：退出是低频破坏性动作，不再用整宽高饱和红底抢强调位，
    // 改为文字按钮 —— 仍保留 errorText 语义色与 44 高点击区，危险属性不丢。
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xl,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: Center(
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            foregroundColor: Color(AppColors.errorText),
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(
            '退出登录',
            style: TextStyle(
              fontSize: AppTypeScale.body.size,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// 卡片外壳（I7）：白底 + 16 圆角 + `AppElevation.card` 轻阴影。
///
/// 只承载版式，不读任何业务状态；入口行组自行撑满，避免出现两种卡片语言。
class _CardShell extends StatelessWidget {
  /// 构造卡片外壳。
  ///
  /// 参数：[child] 卡片内容。
  const _CardShell({required this.child});

  /// 卡片内容。
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppRadius.xl);
    return Container(
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        0,
      ),
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Color(
              AppElevation.card.argb,
            ).withValues(alpha: AppElevation.card.opacity),
            offset: Offset(AppElevation.card.dx, AppElevation.card.dy),
            blurRadius: AppElevation.card.blur,
          ),
        ],
      ),
      child: Material(
        color: Color(AppColors.surface),
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}
