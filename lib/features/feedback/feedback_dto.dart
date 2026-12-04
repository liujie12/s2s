/// feedback 域契约 DTO（2026-12-04）：openapi `POST /feedback` 响应 `data` 的逐字段映射。
library;

import 'package:zhaoyazhao/core/contract_json.dart';

/// 意见反馈受理结果（openapi `FeedbackResult`）。
class FeedbackResultDto {
  /// 构造受理结果。
  ///
  /// 参数：[feedbackId] 反馈记录 ID；[status] 处理状态（新建恒 `pending`）。
  const FeedbackResultDto({required this.feedbackId, required this.status});

  /// 由信封 data 构造。
  ///
  /// 参数：[json] `POST /feedback` 的 data。
  /// 返回：[FeedbackResultDto]。
  /// 抛出：[ApiException.parse] 字段缺失/类型不符时（含实际值）。
  factory FeedbackResultDto.fromJson(Object? json) {
    final map = requireMap(json, 'FeedbackResult');
    return FeedbackResultDto(
      feedbackId: requireInt(map, 'feedback_id', 'FeedbackResult'),
      status: requireString(map, 'status', 'FeedbackResult'),
    );
  }

  /// 反馈记录 ID。
  final int feedbackId;

  /// 处理状态（新建恒 `pending`）。
  final String status;
}
