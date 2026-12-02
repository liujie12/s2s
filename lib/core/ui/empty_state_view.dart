/// 空态统一渲染件（I5）：Storyset 插画带 + 标题 + 说明 + 动作区。
///
/// 6 个空态共用同一结构，避免各页自己拼 Icon + 文案导致插画尺寸、间距、
/// 标题层级不一致。插画来自 `assets/illustrations/storyset/`（Rafiki 风格，
/// 已统一替换为品牌青）；许可要求「关于」页署名 `Illustrations by Storyset`，
/// 见 `settings_screen.dart` 的关于分组。
library;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../design_tokens.dart';

/// 空态插画带：浅青底 + Storyset SVG，统一 342×242 比例。
///
/// 单独抽出供已有页面（如列表空态、权限引导）只替换插画、不改原有按钮布局。
class EmptyIllustration extends StatelessWidget {
  /// 构造插画带。
  ///
  /// 参数：[asset] SVG 资产路径；[maxWidth] 最大宽度，默认 342。
  const EmptyIllustration({super.key, required this.asset, this.maxWidth = 342});

  /// SVG 资产路径。
  final String asset;

  /// 最大宽度。
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: AspectRatio(
        aspectRatio: 342 / 242,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(AppColors.primaryLight),
            borderRadius: BorderRadius.circular(AppRadius.xl),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.xl),
            child: SvgPicture.asset(asset, fit: BoxFit.contain),
          ),
        ),
      ),
    );
  }
}

/// 空态视图。
class EmptyStateView extends StatelessWidget {
  /// 构造空态。
  ///
  /// 参数：[asset] SVG 资产路径；[title] 主标题；[description] 可选说明；
  ///   [actions] 底部动作按钮（可为空）。
  const EmptyStateView({
    super.key,
    required this.asset,
    required this.title,
    this.description,
    this.actions = const <Widget>[],
  });

  /// SVG 资产路径，例如 `assets/illustrations/storyset/empty-list.svg`。
  final String asset;

  /// 主标题，如「这一带还没有信息」。
  final String title;

  /// 可选说明，承接「为什么空」与「下一步」。
  final String? description;

  /// 底部动作区；按 44px 命中区由调用方保证。
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xl,
          vertical: AppSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            EmptyIllustration(asset: asset),
            const SizedBox(height: AppSpacing.lg),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppTypeScale.h2.size,
                fontWeight: FontWeight.w600,
                color: const Color(AppColors.textPrimary),
              ),
            ),
            if (description != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                description!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: AppTypeScale.body.size,
                  height: 1.5385,
                  color: const Color(AppColors.textSecondary),
                ),
              ),
            ],
            if (actions.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.lg),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                alignment: WrapAlignment.center,
                children: actions,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
