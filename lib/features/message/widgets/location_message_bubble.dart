/// 位置消息气泡（计划 U9；R2 / R10）。
///
/// 只展示 POI 级名称与地址；点击优先用高德 App scheme，其次网页搜索，
/// 两者都失败时复制地址，保证阅读不中断。气泡不承载经纬度。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../design_tokens.dart';
import '../message_dto.dart';

/// 外部打开能力（测试可覆写为假实现）。
typedef ExternalLaunch = Future<bool> Function(Uri uri);

/// 默认外部打开：交给系统选择浏览器/地图 App。
final externalLaunchProvider = Provider<ExternalLaunch>(
  (ref) => (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
);

/// 位置消息气泡。
class LocationMessageBubble extends ConsumerWidget {
  /// 构造位置气泡。
  ///
  /// 参数：[location] 位置载荷（名称 / 地址 / 可空 POI ID）；[mine] 是否我方发出；
  ///   [footnote] 气泡下方脚注；[footnoteIsError] 脚注是否错误色；
  ///   [onRetry] 点击脚注重发。
  const LocationMessageBubble({
    super.key,
    required this.location,
    required this.mine,
    this.footnote,
    this.footnoteIsError = false,
    this.onRetry,
  });

  /// 位置载荷。
  final LocationPayload location;

  /// 是否我方发出。
  final bool mine;

  /// 气泡下方脚注。
  final String? footnote;

  /// 脚注是否错误色。
  final bool footnoteIsError;

  /// 点击脚注重发。
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final maxWidth = MediaQuery.sizeOf(context).width * 0.6;
    final bubble = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Material(
        color: mine ? Color(AppColors.primary) : Color(AppColors.surface),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          onTap: () => _open(context, ref),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.place,
                  size: 20,
                  color: mine
                      ? Color(AppColors.surface)
                      : Color(AppColors.primary),
                ),
                const SizedBox(width: AppSpacing.sm),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        location.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppTypeScale.body.size,
                          fontWeight: FontWeight.w600,
                          color: mine
                              ? Color(AppColors.surface)
                              : Color(AppColors.textPrimary),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        location.address,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppTypeScale.caption.size,
                          color: mine
                              ? Color(AppColors.surface).withValues(alpha: 0.8)
                              : Color(AppColors.textSecondary),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final note = footnote;
    final noteWidget = note == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              note,
              style: TextStyle(
                fontSize: AppTypeScale.caption.size,
                color: footnoteIsError
                    ? Color(AppColors.errorText)
                    : Color(AppColors.textPlaceholder),
              ),
            ),
          );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          bubble,
          if (noteWidget != null) InkWell(onTap: onRetry, child: noteWidget),
        ],
      ),
    );
  }

  /// 打开外部地图；失败时复制地址。
  ///
  /// 参数：[context] 上下文；[ref] 组件引用。
  /// 返回：[Future<void>]。
  Future<void> _open(BuildContext context, WidgetRef ref) async {
    final launch = ref.read(externalLaunchProvider);
    final uris = <Uri>[
      if (location.poiId != null && location.poiId!.isNotEmpty)
        Uri.parse(
          'amapuri://poi/detail?poiid=${Uri.encodeComponent(location.poiId!)}',
        ),
      Uri.parse(
        'https://uri.amap.com/search?keyword=${Uri.encodeQueryComponent(location.name)}&src=s2s',
      ),
    ];
    for (final uri in uris) {
      try {
        if (await launch(uri)) return;
      } catch (_) {
        // 该 scheme 不可用：继续尝试下一个
      }
    }
    await Clipboard.setData(
      ClipboardData(text: '${location.name} ${location.address}'),
    );
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('地址已复制')));
    }
  }
}
