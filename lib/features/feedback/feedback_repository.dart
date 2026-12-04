/// feedback 域仓库（2026-12-04）：`POST /feedback`。
///
/// 与其它域同一模式：真网络走 [dioProvider] 生产同款五拦截器链，本层只做
/// 「发请求 + 交 DTO 解析」。写接口的 `Idempotency-Key` 与游客可用的
/// `X-Device-Id` 由 `HeaderInterceptor` 按纪律注入，本层不碰这两个头。
library;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zhaoyazhao/core/network/api_client.dart';

import 'feedback_dto.dart';

/// feedback 域仓库。
class FeedbackRepository {
  /// 构造仓库。
  ///
  /// 参数：[dio] 生产同款五拦截器链 dio（测试经 NetworkChainHarness 注入）。
  FeedbackRepository(this._dio);

  final Dio _dio;

  /// 提交意见反馈（`POST /feedback`，游客亦可调用）。
  ///
  /// 参数：[category] 类目（`suggestion`/`bug`/`experience`/`other`）；
  ///   [content] 正文（10–500 字，前端已按 `NfrFeedback` 校验）；
  ///   [interactionId] X-Interaction-Id；null 由拦截器兜底。
  /// 返回：[FeedbackResultDto]（feedback_id + pending）。
  /// 抛出：[ApiException]（40001 参数非法 / 40901 敏感词 / 42903 日限超限）等。
  Future<FeedbackResultDto> submitFeedback({
    required String category,
    required String content,
    String? interactionId,
  }) async {
    final response = await _dio.post<Object?>(
      '/feedback',
      data: <String, Object?>{'category': category, 'content': content},
      options: _interactionOptions(interactionId),
    );
    return FeedbackResultDto.fromJson(response.data);
  }

  /// 组装携带 X-Interaction-Id 的按请求选项。
  ///
  /// 参数：[interactionId] 交互 ID，null 表示无透传值。
  /// 返回：[Options]；null 时由拦截器兜底生成。
  Options? _interactionOptions(String? interactionId) {
    if (interactionId == null) return null;
    return Options(
      headers: {HeaderInterceptor.interactionIdHeader: interactionId},
    );
  }
}

/// feedback 仓库 Provider（dio 经 [dioProvider] 注入）。
final feedbackRepositoryProvider = Provider<FeedbackRepository>(
  (ref) => FeedbackRepository(ref.watch(dioProvider)),
);
