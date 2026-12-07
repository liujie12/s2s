/// 登录页（PRD §3.4.1，页面 ID：login-screen）。
///
/// 它是三处已有 TODO 的共同前置：列表页收藏、详情页收藏、
/// `contact_repository.dart` 的 [AuthFailure] 兄弟枚举 `ContactFailure.notLoggedIn`。
/// 三处此前都只能显示「请先登录」而无处可跳。
///
/// **§3.4.1 八条要件中本期不做的两条，及原因**：
/// ① **图形验证码**：客户端自绘图形码等于「自己出题自己判卷」，攻击者直接读
///    内存里的答案即可绕过；它必须由服务端生成图片与校验。留位不留假实现 ——
///    假实现会让人以为这道防线已经有了。
/// ② **密码登录折叠区**：§3.4.1 标注它是「次方案」，§12.2 的
///    `/auth/password/login` 同样无服务端。做一个点开后只能报错的折叠区，
///    比暂时不做更糟。
/// 两项均已在说明文档的本轮「不做」清单中写明。
///
/// **2026-11-13 裁定（第一阶段登录方式）**：微信为**唯一**登录/注册入口，
/// 手机号 / QQ / Apple 三种方式从登录页隐藏。手机号表单并未删除 —— 它仅保留在
/// `bindMode`（懒绑定：发布/联系被 40302 拦截后绑定手机号）中使用；
/// QQ / Apple 从未实现，随本次一并不再出现在界面上。
///
/// **协议勾选为什么不预勾**：§3.4.1 明写「默认不勾，必须手动勾」，§3.8 边界表
/// 「协议未勾选 → 登录按钮 Disabled」。这是《个人信息保护法》的单独同意要求，
/// 不是交互偏好 —— 预勾在合规检查中属可判定的违规项。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/ui/footprint_geometry.dart';
import '../../design_tokens.dart';
import '../../router/app_router.dart';
import '../notify/push_service.dart';
import 'auth_repository.dart';
import 'wechat_auth_bridge.dart';

/// 用户协议线上地址（官网静态页，随官网一起部署）。
const String _termsUrl = 'https://zhaoyazhaoapp.com/terms.html';

/// 隐私政策线上地址（同上）。
const String _privacyUrl = 'https://zhaoyazhaoapp.com/privacy.html';

/// 登录 / 注册合并页；`bindMode=true` 时复用为「绑定手机号」页（B2-6a）。
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.bindMode = false});

  /// 是否处于绑定手机号模式（懒绑定：发布/联系被 40302 拦截后进入）。
  ///
  /// 复用本页而非新建页：手机号输入、验证码发送、60s 倒计时、错误横幅
  /// 与协议态完全同构，复制一份会立即违反编码规范 §1.1（第二处即抽取）。
  final bool bindMode;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final TextEditingController _phoneCtrl = TextEditingController();
  final TextEditingController _codeCtrl = TextEditingController();

  /// 协议勾选态。登录模式初值 false 且没有任何代码路径会把它改成 true（§3.4.1）；
  /// 绑定模式复用登录时已同意的协议，初值 true（不再重复弹协议门）。
  late bool _agreed;

  /// 是否已请求过验证码 —— 决定验证码输入框与主按钮是否可用。
  bool _codeSent = false;

  bool _sending = false;
  bool _submitting = false;

  /// 微信授权登录是否进行中（防重复拉起微信客户端）。
  bool _wechatBusy = false;

  /// 当前错误提示。null 表示无错误。
  ///
  /// 存字符串而非 [AuthFailure]：风控锁定的文案需要拼上剩余分钟数，
  /// 剩余次数提示也要拼数字，枚举本身给不出这些。
  String? _error;

  /// 60s 重发倒计时剩余秒数，0 表示可发送。
  int _cooldown = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _agreed = widget.bindMode;
  }

  @override
  void dispose() {
    // 页面销毁仍在跑的 Timer 会在 setState 时报「已 dispose」，
    // 而这个错只在「点了发送后立刻返回」这条路径出现，手测极易漏过。
    _timer?.cancel();
    _phoneCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  /// 发送短信验证码（§12.2 `/auth/sms/send`）。
  ///
  /// 成功后启动 60s 倒计时（§3.5 步骤 2）。倒计时的真源在仓库侧，
  /// 这里每秒向它取剩余值而非自己减 —— 自己减的话，返回重进本页即可清零。
  Future<void> _sendCode() async {
    final phone = _phoneCtrl.text.trim();
    setState(() {
      _sending = true;
      _error = null;
    });

    final repo = ref.read(authRepositoryProvider);
    final failure = await repo.sendCode(
      phone,
      scene: widget.bindMode ? 'bind' : 'login',
    );
    if (!mounted) return;

    setState(() {
      _sending = false;
      if (failure != null) {
        _error = failure.message;
        return;
      }
      _codeSent = true;
      _cooldown = repo.resendCooldownLeft(phone).inSeconds;
    });
    if (failure == null) _startCountdown(phone);
  }

  /// 启动每秒回读仓库冷却值的定时器。
  ///
  /// 参数 [phone] 用于向仓库查询该号码的剩余冷却。
  void _startCountdown(String phone) {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final left = ref.read(authRepositoryProvider).resendCooldownLeft(phone);
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _cooldown = left.inSeconds);
      if (left == Duration.zero) timer.cancel();
    });
  }

  /// 提交验证码：登录模式走 `/auth/sms/login`；绑定模式走 `/auth/phone/bind`。
  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });

    final phone = _phoneCtrl.text.trim();
    final code = _codeCtrl.text.trim();

    if (widget.bindMode) {
      final failure = await ref
          .read(authRepositoryProvider)
          .bindPhone(phone: phone, code: code);
      if (!mounted) return;
      if (failure == null) {
        ref.read(authSessionProvider.notifier).updateIdentityFlags(
          phoneBound: true,
        );
        setState(() => _submitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('手机号绑定成功')),
        );
        final router = GoRouter.of(context);
        router.canPop() ? router.pop(true) : router.go(AppRoutes.home);
        return;
      }
      setState(() {
        _submitting = false;
        _error = failure.message;
      });
      return;
    }

    final result = await ref.read(authRepositoryProvider).loginWithSms(
      phone: phone,
      code: code,
      agreementAccepted: _agreed,
    );
    if (!mounted) return;

    if (result.isSuccess) {
      setState(() => _submitting = false);
      _completeLogin(result.session!);
      return;
    }

    setState(() {
      _submitting = false;
      _error = _errorTextOf(result);
    });
  }

  /// 微信授权登录（B2-6a：拉起微信 SDK → 取一次性 code → 契约登录）。
  ///
  /// 失败处置：用户取消授权视为正常流程（不展示错误）；通道未配置/微信未安装
  /// 给出「暂未开放」明确提示；服务端错误由 `AuthRepository` 映射为具名原因。
  Future<void> _wechatLogin() async {
    if (_wechatBusy) return;
    setState(() {
      _wechatBusy = true;
      _error = null;
    });

    try {
      final code = await ref.read(wechatAuthBridgeProvider).requestCode();
      final result = await ref.read(authRepositoryProvider).loginWithWechat(
        code: code,
        agreementAccepted: _agreed,
      );
      if (!mounted) return;
      if (result.isSuccess) {
        setState(() => _wechatBusy = false);
        _completeLogin(result.session!);
        return;
      }
      setState(() {
        _wechatBusy = false;
        _error = result.failure!.message;
      });
    } on WechatAuthCanceledException {
      // 取消不是失败：静默回到登录页，不弹错误横幅。
      if (!mounted) return;
      setState(() => _wechatBusy = false);
    } on WechatAuthUnavailableException {
      if (!mounted) return;
      setState(() {
        _wechatBusy = false;
        _error = AuthFailure.wechatUnavailable.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _wechatBusy = false;
        _error = AuthFailure.networkError.message;
      });
    }
  }

  /// 主按钮点击：未勾协议先弹确认框，勾了直接发起授权。
  ///
  /// 2026-11-13 口径（参照闲鱼）：按钮不置灰，未勾协议时**必须**经过一次
  /// 明确的弹窗选择才能继续——点「不同意」即中止，点「同意并继续」才发起登录。
  /// 这样既保留了《个人信息保护法》要求的单独同意，又不会让用户对着灰按钮
  /// 猜原因。
  Future<void> _handleWechatTap() async {
    if (_wechatBusy) return;
    if (!_agreed) {
      final accepted = await _confirmAgreement();
      if (!mounted || !accepted) return;
      setState(() => _agreed = true);
    }
    await _wechatLogin();
  }

  /// 未勾协议时的确认弹窗。
  ///
  /// 返回：true = 用户点「同意并继续」；false = 点「不同意」或点遮罩关闭。
  Future<bool> _confirmAgreement() async {
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('阅读并同意'),
        content: Text(
          '请阅读并同意《用户协议》与《隐私政策》后继续使用。',
          style: TextStyle(
            fontSize: AppTypeScale.body.size,
            height: AppTypeScale.body.lineHeight,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('不同意'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('同意并继续'),
          ),
        ],
      ),
    );
    return accepted ?? false;
  }

  /// 登录成功收尾：写入会话并返回来源页（无上一页时回首页）。
  ///
  /// 参数：[session] 登录成功返回的会话。
  /// 返回：void；页面随 pop/go 离开。
  void _completeLogin(AuthSession session) {
    ref.read(authSessionProvider.notifier).signIn(session);
    // 登录成功后补报一次推送 token（详设 §10.2.2）；未配置厂商凭据时静默跳过。
    unawaited(ref.read(pushServiceProvider).registerIfAvailable());
    // 通知权限前移到登录成功（2026-11-01 裁定）：原时机「发布成功后」意味着
    // 从未发过帖的用户永远不会被询问，后台提醒对他们是静默失效的。
    unawaited(ref.read(pushServiceProvider).requestPermission());
    // 用 pop 而非 go(home)：登录多半是从收藏/联系按钮弹上来的，
    // 跳首页会让用户丢失原本正在看的那条信息，还得自己找回去。
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop(true);
    } else {
      router.go(AppRoutes.home);
    }
  }

  /// 把失败结果转成给用户看的一句话。
  ///
  /// 锁定态拼上剩余分钟数、可重试态拼上剩余次数 —— 只说「操作过于频繁」
  /// 会让用户不停重试（每次都撞在同一堵墙上），只说「验证码不正确」
  /// 则会让人在第 5 次时毫无预警地被锁。
  String _errorTextOf(AuthResult result) {
    final failure = result.failure!;
    if (failure == AuthFailure.lockedOut) {
      final until = result.lockedUntil;
      if (until == null) return failure.message;
      final minutes = until.difference(DateTime.now()).inMinutes + 1;
      return '${failure.message}，请在 $minutes 分钟后重试';
    }
    if (failure == AuthFailure.wrongCode && result.remainingAttempts <= 2) {
      return '${failure.message}（还剩 ${result.remainingAttempts} 次机会）';
    }
    return failure.message;
  }

  /// 主按钮是否可点（§3.8「协议未勾选 → 登录按钮 Disabled」）。
  bool get _canSubmit =>
      _agreed &&
      _codeSent &&
      !_submitting &&
      AuthRepository.isValidPhone(_phoneCtrl.text.trim()) &&
      _codeCtrl.text.trim().length >= 4;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(AppColors.background),
      appBar: AppBar(
        backgroundColor: const Color(AppColors.background),
        elevation: 0,
        // 登录页可关闭（与隐私门相反）：§3.8 明确未登录可只读浏览，
        // 把登录做成不可退出的门等于把「先注册后登录」换了个位置又装回来。
        leading: IconButton(
          icon: const Icon(Icons.close, color: Color(AppColors.textSecondary)),
          tooltip: '关闭',
          onPressed: () {
            final router = GoRouter.of(context);
            router.canPop() ? router.pop() : router.go(AppRoutes.home);
          },
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: AppSpacing.lg),
              widget.bindMode ? const _BindHeader() : const _BrandHeader(),
              const SizedBox(height: AppSpacing.xxl),
              // 2026-11-13 裁定：第一阶段**只留微信**，手机号 / QQ / Apple 三种
              // 登录注册方式从入口隐藏。手机号表单并未删除 —— 它仅在
              // `bindMode`（懒绑定：发布/联系被 40302 拦截）下继续使用，
              // 因此下面按模式二选一渲染，而不是复制一份页面。
              if (widget.bindMode) ...[
                _PhoneField(
                  controller: _phoneCtrl,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: AppSpacing.md),
                _CodeField(
                  controller: _codeCtrl,
                  enabled: _codeSent,
                  sending: _sending,
                  cooldown: _cooldown,
                  canSend:
                      !_sending &&
                      _cooldown == 0 &&
                      AuthRepository.isValidPhone(_phoneCtrl.text.trim()),
                  onSend: _sendCode,
                  onChanged: (_) => setState(() {}),
                ),
                // kDebugMode 编译期包裹（规范 §5.9 第①层）：release 下整块
                // 死代码消除，提示条与 debugCode 引用均不进产物（L3 双零兜底）。
                if (kDebugMode && _codeSent) ...[
                  const SizedBox(height: AppSpacing.sm),
                  // 联调提示条：没有短信通道时，不给出这条提示就无法自测登录。
                  // 文案里写明「联调」，避免被误认为正式功能。
                  Text(
                    '联调阶段验证码固定为 ${AuthRepository.debugCode}（接短信服务后移除）',
                    style: TextStyle(
                      fontSize: AppTypeScale.caption.size,
                      height: AppTypeScale.caption.lineHeight,
                      color: const Color(AppColors.textPlaceholder),
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  _ErrorBanner(message: _error!),
                ],
                const SizedBox(height: AppSpacing.lg),
                _SubmitButton(
                  enabled: _canSubmit,
                  busy: _submitting,
                  onPressed: _submit,
                  label: '确认绑定',
                ),
              ] else ...[
                if (_error != null) ...[
                  _ErrorBanner(message: _error!),
                  const SizedBox(height: AppSpacing.lg),
                ],
                // 按钮常开：未勾协议时点它弹确认框（2026-11-13 口径，参照闲鱼），
                // 而不是灰掉——灰按钮不说明原因，用户只会以为登录坏了。
                _SubmitButton(
                  enabled: !_wechatBusy,
                  busy: _wechatBusy,
                  onPressed: _handleWechatTap,
                  label: '微信登录 / 注册',
                ),
                const SizedBox(height: AppSpacing.lg),
                // 协议行放在登录按钮**下方**（2026-11-13 口径）。
                _AgreementRow(
                  agreed: _agreed,
                  onChanged: (v) => setState(() => _agreed = v),
                ),
              ],
              const SizedBox(height: AppSpacing.xl),
            ],
          ),
        ),
      ),
    );
  }
}

/// 绑定手机号模式头部（B2-6a）：说明「为什么现在必须绑定」。
class _BindHeader extends StatelessWidget {
  const _BindHeader();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: const BoxDecoration(
            color: Color(AppColors.primaryLight),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: const Icon(
            Icons.verified_user_outlined,
            size: 36,
            color: Color(AppColors.primary),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          '绑定手机号',
          style: TextStyle(
            fontSize: AppTypeScale.h1.size,
            height: AppTypeScale.h1.lineHeight,
            fontWeight: FontWeight.w700,
            color: const Color(AppColors.textPrimary),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          '发布与联系需要先完成手机号绑定',
          style: TextStyle(
            fontSize: AppTypeScale.body.size,
            height: AppTypeScale.body.lineHeight,
            color: const Color(AppColors.textSecondary),
          ),
        ),
      ],
    );
  }
}

/// 品牌区：Logo + 品牌名 + slogan（§3.4.1 顶部）。
///
/// Logo 采用 A3 方案（2026-11-02 用户选定）：72dp 浅青圆底 + 主色实心脚印。
/// CustomPaint 自绘，不引入 flutter_svg；几何复用 [FootprintGeometry]
/// （fp2 真源），与桌面图标、发布键同一份坐标。原 travel_explore 几何占位
/// 与 TODO(M4-4) 就此关闭。
class _BrandHeader extends StatelessWidget {
  const _BrandHeader();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: const BoxDecoration(
            color: Color(AppColors.primaryLight),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: const CustomPaint(
            size: Size.square(72),
            painter: _BrandFootprintPainter(),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          '找丫找',
          style: TextStyle(
            fontSize: AppTypeScale.h1.size,
            height: AppTypeScale.h1.lineHeight,
            fontWeight: FontWeight.w700,
            color: const Color(AppColors.textPrimary),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          // §3.4.1 slogan，逐字照抄。
          '用就近的资源解决本地的需求',
          style: TextStyle(
            fontSize: AppTypeScale.body.size,
            height: AppTypeScale.body.lineHeight,
            color: const Color(AppColors.textSecondary),
          ),
        ),
      ],
    );
  }
}

/// 登录页品牌脚印绘制器（A3：浅青圆底上的主色实心脚印）。
///
/// 变换与候选预览页 logoA3 同源：translate(36, 36) rotate(14°)
/// scale(0.46) translate(-center)，脚印在 72dp 圆内居中，
/// 与桌面图标 / 发布键 inverse 变体同一手感。
class _BrandFootprintPainter extends CustomPainter {
  const _BrandFootprintPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 72);
    canvas
      ..translate(36, 36)
      ..rotate(14 * math.pi / 180)
      ..scale(0.46)
      ..translate(-FootprintGeometry.center.dx, -FootprintGeometry.center.dy);
    FootprintGeometry.paint(
      canvas,
      Paint()
        ..color = const Color(AppColors.primary)
        ..style = PaintingStyle.fill,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BrandFootprintPainter oldDelegate) => false;
}

/// 手机号输入框（§3.4.1「手机号（唯一主标识）」）。
class _PhoneField extends StatelessWidget {
  const _PhoneField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      keyboardType: TextInputType.phone,
      // 限长 11 位并只收数字：从输入侧挡住非法值，比事后报错少一次往返。
      // 但仓库侧仍然校验（见 AuthRepository.isValidPhone）—— UI 约束不是安全边界。
      maxLength: 11,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: _inputDecoration(
        hint: '请输入手机号',
        icon: Icons.phone_iphone,
      ).copyWith(counterText: ''),
    );
  }
}

/// 验证码输入框 + 获取按钮（§3.5 步骤 2 的 60s 倒计时）。
class _CodeField extends StatelessWidget {
  const _CodeField({
    required this.controller,
    required this.enabled,
    required this.sending,
    required this.cooldown,
    required this.canSend,
    required this.onSend,
    required this.onChanged,
  });

  final TextEditingController controller;
  final bool enabled;
  final bool sending;
  final int cooldown;
  final bool canSend;
  final VoidCallback onSend;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            onChanged: onChanged,
            enabled: enabled,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: _inputDecoration(
              // 未发送时提示语说明「为什么不能填」，而不是只把框灰掉 ——
              // 灰掉的框不解释原因，用户会以为是故障。
              hint: enabled ? '请输入验证码' : '请先获取验证码',
              icon: Icons.sms_outlined,
            ).copyWith(counterText: ''),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        SizedBox(
          // 固定宽度：倒计时文字长度在「获取验证码」与「59s」之间跳变，
          // 不定宽会让输入框宽度随秒数抖动。
          width: 108,
          height: 48,
          child: OutlinedButton(
            onPressed: canSend ? onSend : null,
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(AppColors.primary),
              side: const BorderSide(color: Color(AppColors.primary)),
              padding: EdgeInsets.zero,
            ),
            child: Text(
              sending
                  ? '发送中'
                  : cooldown > 0
                  ? '${cooldown}s 后重发'
                  : '获取验证码',
              style: TextStyle(fontSize: AppTypeScale.small.size),
            ),
          ),
        ),
      ],
    );
  }
}

/// 错误提示条。
///
/// 用常驻横条而非 Toast/SnackBar：验证码类错误需要用户对照着改输入，
/// 而 Toast 会在他抬头看输入框时消失。
class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: const Color(AppColors.error).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.error_outline,
            size: 18,
            // 用 errorText 而非 error：后者压在浅底上仅约 3.7:1，不过 AA。
            color: Color(AppColors.errorText),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: AppTypeScale.small.size,
                height: AppTypeScale.small.lineHeight,
                color: const Color(AppColors.errorText),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 协议勾选行（2026-11-13 口径：放在登录按钮下方，两处链接必须可见可点）。
class _AgreementRow extends StatelessWidget {
  const _AgreementRow({required this.agreed, required this.onChanged});

  /// 是否已勾选。
  final bool agreed;

  /// 勾选态变更回调。
  final ValueChanged<bool> onChanged;

  /// 协议正文样式（次要色，与链接形成对比）。
  TextStyle get _bodyStyle => TextStyle(
    fontSize: AppTypeScale.small.size,
    height: AppTypeScale.small.lineHeight,
    color: const Color(AppColors.textSecondary),
  );

  /// 链接样式：主色 + 下划线。不加下划线时用户看不出这是可点的链接
  /// （2026-11-13 缺陷：协议名与正文同色同重，被判为「不可见」）。
  TextStyle get _linkStyle => TextStyle(
    fontSize: AppTypeScale.small.size,
    height: AppTypeScale.small.lineHeight,
    color: const Color(AppColors.primary),
    decoration: TextDecoration.underline,
    decorationColor: const Color(AppColors.primary),
  );

  /// 打开协议网页（官网静态页，随官网一起部署）。
  ///
  /// 参数 [url] 目标地址。返回 void；无浏览器等异常一律吞掉——协议打不开
  /// 不能把登录流程卡死，用户仍可勾选继续。
  Future<void> _open(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      // 忽略：外部浏览器不可用时不应阻断登录。
    }
  }

  /// 给一段文字套上可点区域。
  ///
  /// 参数 [text] 文字；[style] 样式；[onTap] 点击回调。
  /// 返回：[Widget] 带上下内边距的可点文本。小号字体单行只有约 18dp 高，
  /// 直接让文字本身可点会低于 44dp 触达下限（实测点偏 5px 就没反应）。
  Widget _tapZone(String text, TextStyle style, VoidCallback onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          vertical: AppSpacing.sm,
          horizontal: 2,
        ),
        child: Text(text, style: style),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 24,
          height: 24,
          child: Checkbox(
            value: agreed,
            onChanged: (v) => onChanged(v ?? false),
            activeColor: const Color(AppColors.primary),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        // 用 Wrap + 独立可点文本，而不是 RichText + TapGestureRecognizer：
        // 后者需要手动 dispose 识别器，这里没有必要引入这份生命周期负担。
        Expanded(
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // 空白处点击等价于勾选（24px 勾选框低于 44px 触达下限）。
              _tapZone('我已阅读并同意', _bodyStyle, () => onChanged(!agreed)),
              _tapZone('《用户协议》', _linkStyle, () => _open(_termsUrl)),
              _tapZone('与', _bodyStyle, () => onChanged(!agreed)),
              _tapZone('《隐私政策》', _linkStyle, () => _open(_privacyUrl)),
            ],
          ),
        ),
      ],
    );
  }
}

/// 主按钮：主色胶囊 80% 宽（§3.4.1 末条）。
class _SubmitButton extends StatelessWidget {
  const _SubmitButton({
    required this.enabled,
    required this.busy,
    required this.onPressed,
    this.label,
  });

  final bool enabled;
  final bool busy;
  final VoidCallback onPressed;

  /// 按钮文案；null 时用登录页默认「登录 / 注册」。
  final String? label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FractionallySizedBox(
        // §3.4.1 明写 80% 宽。写成 0.8 而非某个像素值：这是相对宽度，
        // 折算成固定值会在不同屏宽下偏离设计意图。
        widthFactor: 0.8,
        child: ElevatedButton(
          onPressed: enabled && !busy ? onPressed : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(AppColors.primary),
            foregroundColor: Colors.white,
            disabledBackgroundColor: const Color(AppColors.border),
            disabledForegroundColor: const Color(AppColors.textPlaceholder),
            minimumSize: const Size.fromHeight(48),
            shape: const StadiumBorder(),
          ),
          child: busy
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              // §3.4.1 按钮文案「登录 / 注册」—— 两者合并正是这一页的产品意图。
              : Text(label ?? '登录 / 注册'),
        ),
      ),
    );
  }
}

/// 输入框统一装饰（§1 设计系统：R-md 圆角 + md 间距）。
///
/// 参数 [hint] 占位文案；[icon] 前缀图标。
/// 返回统一风格的 [InputDecoration]，避免各输入框各写一套边框。
InputDecoration _inputDecoration({required String hint, required IconData icon}) {
  const border = OutlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
    borderSide: BorderSide(color: Color(AppColors.border)),
  );
  return InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(color: Color(AppColors.textPlaceholder)),
    prefixIcon: Icon(icon, size: 20, color: const Color(AppColors.textSecondary)),
    filled: true,
    fillColor: const Color(AppColors.surface),
    contentPadding: const EdgeInsets.symmetric(
      horizontal: AppSpacing.md,
      vertical: AppSpacing.md,
    ),
    border: border,
    enabledBorder: border,
    disabledBorder: border,
    focusedBorder: const OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
      borderSide: BorderSide(color: Color(AppColors.primary), width: 1.5),
    ),
  );
}
