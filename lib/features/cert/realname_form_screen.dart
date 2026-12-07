/// 实名认证表单页（[149]；PRD §4.5 用户旅程步骤 2，路由 `/trust`）。
///
/// 本轮 `trust` 聚焦个人实名（B2-1「实名为主、资质留占位」）：姓名 + 身份证号
/// 二要素 + 协议勾选，提交后调 `POST /cert/realname` 核验。资质二层认证由
/// B2-11「我的页实装」补入，本轮不展开（人工审核未上线）。
library;

import 'package:dio/dio.dart' show DioException, DioExceptionType;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_error_code.dart';
import '../../core/network/api_exception.dart';
import '../../design_tokens.dart';
import '../../router/app_router.dart';
import '../auth/auth_repository.dart';
import 'cert_repository.dart';
import 'realname_agreement_screen.dart';

/// 实名认证表单页。
class RealnameFormScreen extends ConsumerStatefulWidget {
  const RealnameFormScreen({super.key});

  @override
  ConsumerState<RealnameFormScreen> createState() => _RealnameFormScreenState();
}

class _RealnameFormScreenState extends ConsumerState<RealnameFormScreen> {
  /// 身份证号格式（18 位，末位可 X，对齐契约 pattern）。
  static final RegExp _idCardPattern = RegExp(r'^\d{17}[\dXx]$');

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _idCardController = TextEditingController();

  /// 是否已勾选协议（未勾选按钮禁用，PRD §4.5 步骤 2「勾选协议」）。
  bool _agreed = false;

  /// 提交中。
  bool _submitting = false;

  /// 错误提示（核验不通过 / 服务不可用等）。
  String? _error;

  /// 实名状态是否仍在加载（加载期间不渲染表单，避免已通过用户短暂看到可编辑态）。
  bool _statusLoading = true;

  /// 是否已实名通过（通过后整页切为只读结果，不再允许重复认证）。
  bool _alreadyPassed = false;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _idCardController.dispose();
    super.dispose();
  }

  /// 查询实名状态：已通过则整页切换为只读结果，禁止重复认证。
  ///
  /// 未登录不发请求（避免无谓的 40101）；查询失败保持表单可用，
  /// 不因状态接口异常把用户挡在认证流程之外。
  ///
  /// 参数：无。
  /// 返回：[Future] 状态查询完成后完成。
  Future<void> _loadStatus() async {
    if (!ref.read(isLoggedInProvider)) {
      if (mounted) setState(() => _statusLoading = false);
      return;
    }
    try {
      final status = await ref.read(certRepositoryProvider).fetchCertStatus();
      if (!mounted) return;
      setState(() {
        _statusLoading = false;
        _alreadyPassed = status.isRealnamePassed;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _statusLoading = false);
    }
  }

  /// 提交实名认证。
  ///
  /// 客户端先自检格式（姓名非空 + 身份证 18 位），再调服务端二要素核验；
  /// 通过后切为只读结果页，失败按错误码映射 [_error]。
  Future<void> _submit() async {
    // 已通过（含本次提交后状态）直接短路，避免重复调用核验接口。
    if (_alreadyPassed) return;
    final name = _nameController.text.trim();
    final idCard = _idCardController.text.trim();
    if (name.isEmpty || !_idCardPattern.hasMatch(idCard)) {
      setState(() => _error = '请填写姓名与 18 位身份证号');
      return;
    }
    // 未登录先引导登录：无 Token 时请求必得 40101，经「单飞续期失败 →
    // 传输层归一」后只剩一句含糊的「网络异常」，用户无从得知要登录
    // （2026-10-29 真机反馈「也没提示未登录」）。
    if (!ref.read(isLoggedInProvider)) {
      final ok = await GoRouter.of(context).push<bool>(AppRoutes.login);
      if (!mounted || ok != true) {
        setState(() => _error = '请先登录后再提交实名认证');
        return;
      }
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final status = await ref
          .read(certRepositoryProvider)
          .submitRealname(
            realName: name,
            idCard: idCard,
            agreementAccepted: _agreed,
          );
      if (!mounted) return;
      setState(() {
        _submitting = false;
        // 服务端成功态恒为 passed：整页切只读结果，禁止再次提交。
        _alreadyPassed = status == 'passed';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = _messageOf(error);
      });
    }
  }

  /// 把异常映射为面向用户的提示文案。
  ///
  /// 参数：[error] catch 到的对象（ApiException 或传输层异常）。
  /// 返回：[String] 用户可读文案。
  String _messageOf(Object error) {
    // 重试耗尽时 RetryInterceptor 把真实原因装进 DioException.error（ApiException），
    // 只看外层只能看到 type=unknown；先取出内层业务异常，才能显示真实原因与 request_id。
    final api = error is ApiException
        ? error
        : (error is DioException && error.error is ApiException
              ? error.error! as ApiException
              : null);
    if (api == null) {
      // 传输层失败（无响应、无 request_id）：按异常类型给出可执行提示。
      // 一律回「网络异常」会让用户分不清「该重试」还是「该重新登录/换网络」，
      // 2026-10-29 真机反馈即卡在这句含糊文案上。
      if (error is DioException) {
        return switch (error.type) {
          DioExceptionType.connectionTimeout ||
          DioExceptionType.sendTimeout ||
          DioExceptionType.receiveTimeout => '请求超时，请检查网络后重试',
          DioExceptionType.connectionError => '网络连接失败，请检查网络后重试',
          DioExceptionType.badCertificate => '安全连接失败，请检查网络环境',
          _ => '网络异常（${error.type.name}），请稍后重试',
        };
      }
      return '网络异常，请稍后重试';
    }
    final text = switch (api.code) {
      ApiErrorCode.agreementRequired => '请先勾选并同意实名认证相关协议',
      ApiErrorCode.certUnavailable => '认证服务暂时不可用，请稍后重试',
      ApiErrorCode.paramInvalid => '身份信息核验未通过，请检查姓名与身份证号',
      _ => api.message,
    };
    // 统一回显 request_id（§5.3 UI 报错唯一格式 {message}（{request_id}））
    return api.requestId == null ? text : '$text（${api.requestId}）';
  }

  /// 打开《实名认证服务协议》静态页。
  ///
  /// 参数：无。
  /// 返回：[Future] 页面关闭后完成。
  Future<void> _openAgreement() {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const RealnameAgreementScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('实名认证')),
      // 状态查询中先不渲染表单；已通过则整页只读，杜绝重复认证。
      body: _statusLoading
          ? const Center(child: CircularProgressIndicator())
          : (_alreadyPassed ? const _PassedView() : _buildForm()),
    );
  }

  /// 构建未实名时的提交表单。
  ///
  /// 参数：无。
  /// 返回：[Widget] 可编辑表单。
  Widget _buildForm() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Text(
            '完成实名认证后可无限查看详情、发布不再受限',
            style: TextStyle(
              fontSize: AppTypeScale.small.size,
              color: const Color(AppColors.textSecondary),
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          TextField(
            controller: _nameController,
            decoration: const InputDecoration(labelText: '真实姓名'),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _idCardController,
            keyboardType: TextInputType.visiblePassword,
            decoration: const InputDecoration(labelText: '身份证号'),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Checkbox(
                value: _agreed,
                onChanged: (value) => setState(() => _agreed = value ?? false),
              ),
              Expanded(
                child: GestureDetector(
                  onTap: _openAgreement,
                  behavior: HitTestBehavior.opaque,
                  child: Text(
                    '同意《实名认证服务协议》',
                    style: TextStyle(
                      fontSize: AppTypeScale.body.size,
                      color: const Color(AppColors.primary),
                      decoration: TextDecoration.underline,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.md),
            _Text(
              _error!,
              style: const TextStyle(color: Color(AppColors.warningText)),
            ),
          ],
          const SizedBox(height: AppSpacing.xl),
          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: _agreed && !_submitting ? _submit : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(AppColors.primary),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: const StadiumBorder(),
              ),
              child: _submitting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('提交认证'),
            ),
          ),
        ],
      ),
    );
  }
}

/// 已实名通过态：只读结果，不提供任何输入与提交入口。
class _PassedView extends StatelessWidget {
  const _PassedView();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.verified,
              size: 56,
              color: Color(AppColors.success),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              '实名认证已通过',
              style: TextStyle(
                fontSize: AppTypeScale.h3.size,
                fontWeight: FontWeight.w600,
                color: const Color(AppColors.successText),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            _Text(
              '你已完成实名认证，无需重复提交。',
              style: TextStyle(
                fontSize: AppTypeScale.small.size,
                color: const Color(AppColors.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 简化文本组件：包裹 overflow 处理，避免长文案溢出。
class _Text extends StatelessWidget {
  const _Text(this.text, {this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style:
          style ??
          TextStyle(
            fontSize: AppTypeScale.body.size,
            color: const Color(AppColors.textPrimary),
          ),
    );
  }
}
