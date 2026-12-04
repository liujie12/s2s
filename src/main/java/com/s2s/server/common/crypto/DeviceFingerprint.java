package com.s2s.server.common.crypto;

import java.util.HexFormat;
import java.util.List;

/**
 * 设备指纹（{@code X-Device-Id} → 不可逆哈希）的<b>唯一实现处</b>。
 *
 * <p><b>为什么需要它</b>：设备日活（{@code active_daily_device}）与意见反馈
 * （{@code feedback}）都要写 {@code device_hash CHAR(64)}，且两处必须产出<b>同一串</b>
 * ——否则同一设备在两张表里会是两个身份，留存与设备日限都会失真。此前算法内联在
 * {@code DeviceActivityService} 里，反馈落库是第二处消费，故按编码规范 §1.1 上浮。</p>
 *
 * <p><b>输出形态</b>：{@link BlindIndex} 返回 32 字节原始 HMAC（对应其它表的
 * {@code BINARY(32)} 列）；本类按 V40 的 {@code CHAR(64)} 列转十六进制串，转换
 * 只在此处发生，避免各调用方各写一遍 {@code HexFormat}。</p>
 *
 * <p><b>隐私</b>：设备标识不可逆，库中与日志中都不出现原始 UUID。</p>
 */
public final class DeviceFingerprint {

    /**
     * 工具类：禁止实例化。
     */
    private DeviceFingerprint() {
        throw new AssertionError("DeviceFingerprint 是工具类，不可实例化");
    }

    /**
     * 计算设备指纹的十六进制串（HMAC-SHA256 + 最新版本 pepper）。
     *
     * @param deviceId 原始设备标识（{@code X-Device-Id}，调用方已按 UUID v4 校验）
     * @param peppers  HMAC pepper 列表（非空）
     * @return {@link String} 64 位十六进制串，直接落 {@code device_hash CHAR(64)}
     * @throws IllegalArgumentException peppers 为空时抛出
     * @throws IllegalStateException    HMAC 初始化失败时抛出（JCE 环境异常，不应发生）
     */
    public static String hashHex(String deviceId, List<Pepper> peppers) {
        return HexFormat.of().formatHex(BlindIndex.hmac(deviceId, peppers));
    }
}
