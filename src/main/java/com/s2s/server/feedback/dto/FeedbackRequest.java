package com.s2s.server.feedback.dto;

import com.fasterxml.jackson.databind.PropertyNamingStrategies;
import com.fasterxml.jackson.databind.annotation.JsonNaming;
import com.s2s.server.common.constants.NfrFeedback;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

/**
 * 意见反馈入参（{@code POST /feedback}；方案 §3.1）。
 *
 * <p><b>约束全部用 {@link NfrFeedback} 常量</b>：正文 10–500 字是 2026-12-04 评审
 * 定案，Bean Validation 越界由全局异常处理器映射为 {@code 40001}（参数非法），
 * 不在业务代码里另写一套长度判断。</p>
 *
 * <p>类目合法性不在此校验（{@code @NotBlank} 只挡空值）：契约外取值须在入口按白名单
 * 拒绝（{@code 40001}），否则会落到 MySQL {@code ENUM} 约束变成 {@code 50001}——
 * 该判断归 controller（范式同 {@code ReportRequest#reason}）。</p>
 *
 * @param category   反馈类目（{@code suggestion}/{@code bug}/{@code experience}/{@code other}）
 * @param content    反馈正文（10–500 字）
 * @param appVersion 客户端版本号（可空，最长 32）
 */
@JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
public record FeedbackRequest(
        @NotBlank(message = "category") String category,
        @NotBlank(message = "content")
        @Size(min = NfrFeedback.CONTENT_MIN_CHARS, max = NfrFeedback.CONTENT_MAX_CHARS,
                message = "content") String content,
        @Size(max = 32, message = "app_version") String appVersion) {
}
