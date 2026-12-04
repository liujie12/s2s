package com.s2s.server.chat.dto;

import com.fasterxml.jackson.databind.PropertyNamingStrategies;
import com.fasterxml.jackson.databind.annotation.JsonNaming;
import com.s2s.server.common.constants.ChatLimits;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Size;

/**
 * 发送消息入参（V30 / V41；openapi {@code POST /conversations/{id}/messages}）。
 *
 * <p><b>三选一载荷</b>：{@code content}（文本）、{@code media_id}（图片）、
 * {@code location}（位置）恰好一项非空，由服务层判定并路由到对应分支（KTD1）。
 * 「恰好一项」无法用 Bean Validation 表达，故本记录只做字段级长度约束，
 * 互斥校验在 {@code ChatMessageService} 内完成。</p>
 *
 * <p><b>类型仍由服务端派生</b>：客户端不能指定 {@code type} 或 {@code sender_id}，
 * 否则可伪造「联系方式卡」或冒名发言（R3）。</p>
 *
 * @param content  文本正文（可空；长度上限引用 {@link ChatLimits#MESSAGE_CONTENT_MAX_LENGTH}）
 * @param mediaId  图片媒体 ID（可空；须为本人已 commit 的图片）
 * @param location 位置载荷（可空；POI 级，不含经纬度）
 */
@JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
public record MessageSendRequest(
        @Size(max = ChatLimits.MESSAGE_CONTENT_MAX_LENGTH, message = "content")
        String content,

        String mediaId,

        @Valid
        LocationSendPayload location) {
}
