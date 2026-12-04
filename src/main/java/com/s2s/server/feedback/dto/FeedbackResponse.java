package com.s2s.server.feedback.dto;

import com.fasterxml.jackson.databind.PropertyNamingStrategies;
import com.fasterxml.jackson.databind.annotation.JsonNaming;

/**
 * 意见反馈受理结果（{@code POST /feedback} 响应 {@code data}）。
 *
 * <p>{@code status} 恒为 {@code pending}（DDL 默认值），处理进度由运营侧流转，
 * 本接口不回传——字段保留是为了与 openapi schema 逐字一致（客户端按 schema 解析）。</p>
 *
 * @param feedbackId 反馈记录 ID（{@code feedback.id}）
 * @param status     处理状态（新建恒 {@code pending}）
 */
@JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
public record FeedbackResponse(
        Long feedbackId,
        String status) {
}
