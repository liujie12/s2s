/// 图片消息气泡（计划 U6；R1 / R5 / R8）。
///
/// 三种形态：
///   - 本地待上传：显示本地字节（上传中）；
///   - 已发送且有签名 URL：网络图，加载失败显示可点击占位；
///   - 媒体缺失：占位块，由调用方决定是否提供刷新入口。
///
/// 气泡不读 Provider、不做发送判定；脚注与点击行为都由调用方传入。
library;

import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../design_tokens.dart';

/// 全屏图片预览（可缩放）。
class ImagePreviewScreen extends StatelessWidget {
  /// 构造全屏预览。
  ///
  /// 参数：[imageUrl] 已签名只读 URL。
  const ImagePreviewScreen({super.key, required this.imageUrl});

  /// 图片地址。
  final String imageUrl;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 1,
          maxScale: 4,
          child: CachedNetworkImage(
            imageUrl: imageUrl,
            fit: BoxFit.contain,
            placeholder: (_, _) => const CircularProgressIndicator(),
            errorWidget: (_, _, _) => const Icon(
              Icons.broken_image_outlined,
              color: Colors.white54,
              size: 48,
            ),
          ),
        ),
      ),
    );
  }
}

/// 图片消息气泡。
class ImageMessageBubble extends StatelessWidget {
  /// 构造图片气泡。
  ///
  /// 参数：[mine] 是否我方发出；[imageUrl] 已签名的只读 URL（可空）；
  ///   [localBytes] 本地待上传字节（可空，优先于 [imageUrl]）；
  ///   [loading] 是否上传中；[footnote] 气泡下方脚注（可空）；
  ///   [footnoteIsError] 脚注是否错误色；[onRetry] 点击脚注重发；
  ///   [onTap] 点击图片（通常打开全屏）；[onReload] 加载失败时的刷新入口。
  const ImageMessageBubble({
    super.key,
    required this.mine,
    this.imageUrl,
    this.localBytes,
    this.loading = false,
    this.footnote,
    this.footnoteIsError = false,
    this.onRetry,
    this.onTap,
    this.onReload,
  });

  /// 是否我方发出。
  final bool mine;

  /// 已签名只读 URL。
  final String? imageUrl;

  /// 本地待上传字节。
  final Uint8List? localBytes;

  /// 是否上传中（显示不定式进度）。
  final bool loading;

  /// 气泡下方脚注。
  final String? footnote;

  /// 脚注是否错误色。
  final bool footnoteIsError;

  /// 点击脚注重发。
  final VoidCallback? onRetry;

  /// 点击图片。
  final VoidCallback? onTap;

  /// 加载失败时刷新。
  final VoidCallback? onReload;

  @override
  Widget build(BuildContext context) {
    final maxWidth = MediaQuery.sizeOf(context).width * 0.6;
    final image = _buildImage(maxWidth);
    final bubble = GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: image,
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

  /// 组装图片主体（本地 > 网络 > 占位）。
  ///
  /// 参数：[maxWidth] 气泡最大宽度。
  /// 返回：Widget。
  Widget _buildImage(double maxWidth) {
    if (localBytes != null) {
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth,
          maxHeight: maxWidth * 1.4,
        ),
        child: Image.memory(localBytes!, fit: BoxFit.contain),
      );
    }
    final url = imageUrl;
    if (url != null && url.isNotEmpty) {
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth,
          maxHeight: maxWidth * 1.4,
        ),
        child: CachedNetworkImage(
          imageUrl: url,
          fit: BoxFit.contain,
          placeholder: (_, _) => _placeholder(maxWidth, loading: true),
          errorWidget: (_, _, _) => _placeholder(maxWidth, onTap: onReload),
        ),
      );
    }
    return _placeholder(maxWidth, onTap: onReload);
  }

  /// 占位块（加载中或失败）。
  ///
  /// 参数：[maxWidth] 宽度；[loading] 是否显示进度；[onTap] 点击刷新。
  /// 返回：Widget。
  Widget _placeholder(
    double maxWidth, {
    bool loading = false,
    VoidCallback? onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: maxWidth * 0.6,
        height: maxWidth * 0.6,
        color: Color(AppColors.background),
        alignment: Alignment.center,
        child: loading
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.broken_image_outlined,
                    size: 24,
                    color: Color(AppColors.textPlaceholder),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    '图片加载失败，点击重试',
                    style: TextStyle(
                      fontSize: AppTypeScale.caption.size,
                      color: Color(AppColors.textPlaceholder),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
