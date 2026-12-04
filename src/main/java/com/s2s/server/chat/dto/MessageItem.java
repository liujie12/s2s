package com.s2s.server.chat.dto;

import com.fasterxml.jackson.databind.PropertyNamingStrategies;
import com.fasterxml.jackson.databind.annotation.JsonNaming;
import java.time.Instant;

/**
 * 单条消息（V30 / V41；openapi {@code GET /conversations/{id}/messages} 的 {@code items[]}）。
 *
 * <p><b>联系方式卡不承载号码</b>：{@code type=contact} 时 {@code content} 恒为 null，
 * 完整号码仍只由取号接口返回（R22）。非目标用户根本查不到该行（{@code visible_to} 过滤）。</p>
 *
 * <p><b>图片与位置</b>：{@code type=image} 时 {@code content} 为 null、{@code mediaUrl}
 * 为服务端现签的只读 URL；{@code type=location} 时 {@code content} 为 null、
 * {@code location} 为结构化对象（仅名称 / 地址 / POI ID，无坐标）。两者都不进入
 * {@code required}，旧客户端可忽略。</p>
 *
 * @param messageId 消息 ID
 * @param seq       会话内序号（增量游标与已读水位）
 * @param senderId  发送者 user_id（客户端据此判断左右气泡）
 * @param type      消息类型（text/apply/contact/image/location）
 * @param content   文本正文；卡片类、图片与位置为 null
 * @param createdAt 发送时刻（UTC）
 * @param mediaUrl  图片只读签名 URL（仅图片消息；媒体缺失时 null）
 * @param location  位置载荷（仅位置消息）
 */
@JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
public record MessageItem(
        Long messageId,
        Integer seq,
        Long senderId,
        String type,
        String content,
        Instant createdAt,
        String mediaUrl,
        LocationSendPayload location) {
}
