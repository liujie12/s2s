package com.s2s.server.chat.dto;

import com.fasterxml.jackson.databind.PropertyNamingStrategies;
import com.fasterxml.jackson.databind.annotation.JsonNaming;
import com.s2s.server.common.constants.ChatLimits;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

/**
 * 位置消息载荷（openapi {@code LocationSendPayload}；计划 U1 / U8）。
 *
 * <p><b>只收 POI 级信息</b>：名称、地址与可空 POI ID，不含经纬度——与项目
 * 剥离 EXIF GPS 的隐私口径一致（R10）。即使客户端多传 {@code lat}/{@code lng}，
 * 服务端反序列化后也不会保留（Jackson 丢弃未知字段），落库前按本记录重新序列化。</p>
 *
 * @param name    位置名称（必填；长度上限引用 {@link ChatLimits#LOCATION_NAME_MAX_LENGTH}）
 * @param address 详细地址（必填；长度上限引用 {@link ChatLimits#LOCATION_ADDRESS_MAX_LENGTH}）
 * @param poiId   高德 POI ID（可空；长度上限引用 {@link ChatLimits#LOCATION_POI_ID_MAX_LENGTH}）
 */
@JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
public record LocationSendPayload(
        @NotBlank(message = "location.name")
        @Size(max = ChatLimits.LOCATION_NAME_MAX_LENGTH, message = "location.name")
        String name,

        @NotBlank(message = "location.address")
        @Size(max = ChatLimits.LOCATION_ADDRESS_MAX_LENGTH, message = "location.address")
        String address,

        @Size(max = ChatLimits.LOCATION_POI_ID_MAX_LENGTH, message = "location.poi_id")
        String poiId) {
}
