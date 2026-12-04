/// 意见反馈页（PRD §3.4.3 / §10.1 `feedback-screen`，2026-12-04）。
///
/// 入口：设置页「关于」组（版本号与用户协议之间），个人中心不重复。
/// 游客可提交：不弹登录、不做「我的反馈」入口（本期无进度查询）。
///
/// 交互：类目单选 + 多行正文 + 实时字数 + 提交；成功后 toast 并返回，
/// 失败保留输入（含命中敏感词 40901 与日限 42903）。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_exception.dart';
import '../../design_tokens.dart';
import '../../nfr_constants.dart';
import 'feedback_repository.dart';

/// 反馈类目选项（契约四值；文案仅供展示）。
const List<(String, String)> _categories = [
  ('suggestion', '功能建议'),
  ('bug', '问题反馈'),
  ('experience', '体验问题'),
  ('other', '其他'),
];

/// 意见反馈页。
class FeedbackScreen extends ConsumerStatefulWidget {
  /// 构造意见反馈页。
  const FeedbackScreen({super.key});

  @override
  ConsumerState<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends ConsumerState<FeedbackScreen> {
  /// 正文输入控制器。
  final TextEditingController _contentController = TextEditingController();

  /// 当前选中类目；null 表示尚未选择（提交按钮保持禁用）。
  String? _category;

  /// 提交中标志（防重复点击与二次请求）。
  bool _submitting = false;

  @override
  void dispose() {
    _contentController.dispose();
    super.dispose();
  }

  /// 提交按钮是否可用：已选类目、正文达到下限、且不在提交中。
  ///
  /// 参数：无。
  /// 返回：bool。
  bool get _canSubmit =>
      _category != null &&
      _contentController.text.trim().length >= NfrFeedback.contentMinChars &&
      !_submitting;

  /// 提交反馈。
  ///
  /// 参数：无。
  /// 返回：[Future<void>]；成功 toast 后返回上一页，失败保留输入并提示。
  Future<void> _submit() async {
    if (!_canSubmit) return;
    setState(() => _submitting = true);
    try {
      await ref.read(feedbackRepositoryProvider).submitFeedback(
            category: _category!,
            content: _contentController.text.trim(),
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('感谢你的反馈，我们会尽快处理')),
      );
      context.pop();
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(asApiException(error).uiMessage)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Color(AppColors.background),
      appBar: AppBar(
        toolbarHeight: 48,
        backgroundColor: Color(AppColors.surface),
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new,
              size: 18, color: Color(AppColors.textPrimary)),
          onPressed: () => context.pop(),
        ),
        title: Text(
          '意见反馈',
          style: TextStyle(
            fontSize: AppTypeScale.h3.size,
            fontWeight: FontWeight.w600,
            color: Color(AppColors.textPrimary),
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                _buildCategorySection(),
                _buildContentSection(),
              ],
            ),
          ),
          _buildSubmitBar(),
        ],
      ),
    );
  }

  /// 类目选择区（单选 chips）。
  ///
  /// 参数：无。
  /// 返回：Widget。
  Widget _buildCategorySection() {
    return Container(
      color: Color(AppColors.surface),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '反馈类型',
            style: TextStyle(
              fontSize: AppTypeScale.small.size,
              color: Color(AppColors.textSecondary),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final (value, label) in _categories)
                ChoiceChip(
                  label: Text(label),
                  selected: _category == value,
                  onSelected: (_) => setState(() => _category = value),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// 正文输入区（10–500 字，实时字数）。
  ///
  /// 参数：无。
  /// 返回：Widget。
  Widget _buildContentSection() {
    return Container(
      color: Color(AppColors.surface),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '反馈内容',
            style: TextStyle(
              fontSize: AppTypeScale.small.size,
              color: Color(AppColors.textSecondary),
            ),
          ),
          TextField(
            controller: _contentController,
            maxLength: NfrFeedback.contentMaxChars,
            minLines: 4,
            maxLines: 8,
            style: TextStyle(
              fontSize: AppTypeScale.body.size,
              color: Color(AppColors.textPrimary),
            ),
            decoration: InputDecoration(
              hintText:
                  '请描述你遇到的问题或建议（${NfrFeedback.contentMinChars}–'
                  '${NfrFeedback.contentMaxChars} 字）',
              hintStyle: TextStyle(color: Color(AppColors.textPlaceholder)),
              counterStyle: TextStyle(
                fontSize: AppTypeScale.small.size,
                color: Color(AppColors.textSecondary),
              ),
              border: InputBorder.none,
              isDense: true,
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
    );
  }

  /// 底部提交按钮（未达下限/未选类目时禁用，提交中显示进度）。
  ///
  /// 参数：无。
  /// 返回：Widget。
  Widget _buildSubmitBar() {
    return SafeArea(
      top: false,
      child: Container(
        color: Color(AppColors.surface),
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _canSubmit ? _submit : null,
            style: ElevatedButton.styleFrom(
              backgroundColor: Color(AppColors.primary),
              disabledBackgroundColor: Color(AppColors.border),
              foregroundColor: Colors.white,
              elevation: 0,
              minimumSize: const Size(0, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
            ),
            child: _submitting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('提交'),
          ),
        ),
      ),
    );
  }
}
