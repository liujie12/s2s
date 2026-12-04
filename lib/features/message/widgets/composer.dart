/// 会话输入区（计划 U13 / U6；R1 / R26 / R28 / R30）。
///
/// 三态由调用方经 [disabled] + [hintText] 表达：
///   1. 正常：可输入、可发送；
///   2. 未回复达上限：整体禁用，提示「等待对方回复后可继续发送」；
///   3. 维护只读：整体禁用，顶部横幅由页面负责，这里提示暂不可发送。
///
/// 「+」面板（U6）：相册 / 拍摄 / 发送位置三项；展开时收起键盘，禁用时整体置灰。
///
/// 敏感词拒发后的行内提示也在这里呈现：**只给结论、不展示命中词**，
/// 并附「误拦反馈」入口（R28）。输入框原文由调用方决定是否清空。
library;

import 'package:flutter/material.dart';

import '../../../design_tokens.dart';
import '../../../nfr_constants.dart';

/// 会话输入区。
class Composer extends StatefulWidget {
  /// 构造输入区。
  ///
  /// 参数：[controller] 文本控制器（由页面持有，便于拒发时保留原文）；
  ///   [disabled] 是否整体禁用；[hintText] 占位/禁用提示；
  ///   [onSend] 发送回调（参数为当前原文）；[inlineError] 行内提示（可空）；
  ///   [onMisblockFeedback] 「误拦反馈」回调（null 时不渲染该入口）；
  ///   [onPickImage] 相册选图回调；[onTakePhoto] 拍摄回调；
  ///   [onSendLocation] 发送位置回调（null 时该项不可点）。
  const Composer({
    super.key,
    required this.controller,
    required this.disabled,
    required this.hintText,
    required this.onSend,
    this.inlineError,
    this.onMisblockFeedback,
    this.onPickImage,
    this.onTakePhoto,
    this.onSendLocation,
  });

  /// 文本控制器。
  final TextEditingController controller;

  /// 是否整体禁用。
  final bool disabled;

  /// 占位/禁用提示。
  final String hintText;

  /// 发送回调。
  final ValueChanged<String> onSend;

  /// 行内提示。
  final String? inlineError;

  /// 误拦反馈回调。
  final VoidCallback? onMisblockFeedback;

  /// 相册选图回调。
  final VoidCallback? onPickImage;

  /// 拍摄回调。
  final VoidCallback? onTakePhoto;

  /// 发送位置回调。
  final VoidCallback? onSendLocation;

  @override
  State<Composer> createState() => _ComposerState();
}

/// 输入区状态（仅维护「+」面板开合）。
class _ComposerState extends State<Composer> {
  /// 「+」面板是否展开。
  bool _panelOpen = false;

  /// 切换面板开合；展开时收起键盘。
  void _togglePanel() {
    if (widget.disabled) return;
    setState(() => _panelOpen = !_panelOpen);
    if (_panelOpen) {
      FocusScope.of(context).unfocus();
    }
  }

  /// 执行面板动作并收起面板。
  ///
  /// 参数：[action] 动作回调（可空）。
  void _runAction(VoidCallback? action) {
    setState(() => _panelOpen = false);
    action?.call();
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.inlineError;
    return Container(
      decoration: BoxDecoration(
        color: Color(AppColors.surface),
        border: Border(top: BorderSide(color: Color(AppColors.border))),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (error != null)
                Padding(
                  key: const ValueKey<String>('composer-inline-error'),
                  padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                  child: Row(
                    children: [
                      Icon(
                        Icons.error_outline,
                        size: 14,
                        color: Color(AppColors.errorText),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Expanded(
                        child: Text(
                          error,
                          style: TextStyle(
                            fontSize: AppTypeScale.caption.size,
                            color: Color(AppColors.errorText),
                          ),
                        ),
                      ),
                      if (widget.onMisblockFeedback != null)
                        TextButton(
                          key: const ValueKey<String>('composer-misblock'),
                          onPressed: widget.onMisblockFeedback,
                          child: const Text('误拦反馈'),
                        ),
                    ],
                  ),
                ),
              if (_panelOpen)
                Padding(
                  key: const ValueKey<String>('composer-panel'),
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _ComposerAction(
                        actionKey: 'composer-action-gallery',
                        icon: Icons.photo_outlined,
                        label: '相册',
                        onTap: () => _runAction(widget.onPickImage),
                      ),
                      _ComposerAction(
                        actionKey: 'composer-action-camera',
                        icon: Icons.photo_camera_outlined,
                        label: '拍摄',
                        onTap: () => _runAction(widget.onTakePhoto),
                      ),
                      _ComposerAction(
                        actionKey: 'composer-action-location',
                        icon: Icons.place_outlined,
                        label: '位置',
                        onTap: () => _runAction(widget.onSendLocation),
                      ),
                    ],
                  ),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    key: const ValueKey<String>('composer-plus'),
                    onPressed: widget.disabled ? null : _togglePanel,
                    icon: Icon(
                      _panelOpen ? Icons.close : Icons.add_circle_outline,
                      size: 22,
                      color: widget.disabled
                          ? Color(AppColors.textPlaceholder)
                          : Color(AppColors.primary),
                    ),
                    tooltip: _panelOpen ? '收起' : '更多',
                  ),
                  Expanded(
                    child: TextField(
                      key: const ValueKey<String>('composer-field'),
                      controller: widget.controller,
                      enabled: !widget.disabled,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: NfrChat.messageContentMaxLength,
                      textInputAction: TextInputAction.newline,
                      style: TextStyle(
                        fontSize: AppTypeScale.body.size,
                        color: Color(AppColors.textPrimary),
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        counterText: '',
                        hintText: widget.hintText,
                        hintStyle: TextStyle(
                          fontSize: AppTypeScale.body.size,
                          color: Color(AppColors.textPlaceholder),
                        ),
                        filled: true,
                        fillColor: Color(AppColors.background),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                          vertical: AppSpacing.sm,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.lg),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: widget.controller,
                    builder: (context, value, _) {
                      final canSend =
                          !widget.disabled && value.text.trim().isNotEmpty;
                      return IconButton(
                        key: const ValueKey<String>('composer-send'),
                        onPressed: canSend
                            ? () => widget.onSend(widget.controller.text)
                            : null,
                        icon: Icon(
                          Icons.send,
                          size: 22,
                          color: canSend
                              ? Color(AppColors.primary)
                              : Color(AppColors.textPlaceholder),
                        ),
                        tooltip: '发送',
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 「+」面板中的单个动作。
class _ComposerAction extends StatelessWidget {
  /// 构造面板动作。
  ///
  /// 参数：[actionKey] 测试定位键；[icon] 图标；[label] 文案；[onTap] 点击回调。
  const _ComposerAction({
    required this.actionKey,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final String actionKey;
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: ValueKey<String>(actionKey),
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 24, color: Color(AppColors.textPrimary)),
            const SizedBox(height: AppSpacing.xs),
            Text(
              label,
              style: TextStyle(
                fontSize: AppTypeScale.caption.size,
                color: Color(AppColors.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
