package com.s2s.server.feedback.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import java.time.LocalDateTime;

/**
 * 意见反馈实体（映射表 {@code feedback}；V40）。
 *
 * <p>字段与 V40 DDL 逐列对齐。只声明本功能<b>写入</b>的列：提交时恒为
 * {@code pending}、处理人与处理时间由运营侧后续写入，故 {@code handler_id} /
 * {@code handled_at} 不在本实体（避免出现「字段存在但永远写 null」的假契约）。</p>
 *
 * <p><b>隐私</b>：{@code device_hash} 只存设备指纹十六进制串（不可逆），不存原始
 * {@code X-Device-Id}；{@code content} 在写入前已过敏感词检测，命中即不落库。</p>
 */
@TableName("feedback")
public class FeedbackEntity {

    /** 反馈 ID（主键，自增）。 */
    @TableId(value = "id", type = IdType.AUTO)
    private Long id;

    /** 提交者 user_id；游客为 {@code null}。 */
    private Long userId;

    /** 设备指纹（HMAC-SHA256 十六进制串，64 位）。 */
    private String deviceHash;

    /** 反馈类目（{@link com.s2s.server.feedback.FeedbackCategory} 的库内值）。 */
    private String category;

    /** 反馈正文（10–500 字，已过敏感词检测）。 */
    private String content;

    /** 客户端版本号（可空，最长 32）。 */
    private String appVersion;

    /** 处理状态（新建恒 {@code pending}）。 */
    private String status;

    /** 提交时刻（服务端时钟写入，便于测试注入固定时钟）。 */
    private LocalDateTime createdAt;

    public Long getId() {
        return id;
    }

    public void setId(Long id) {
        this.id = id;
    }

    public Long getUserId() {
        return userId;
    }

    public void setUserId(Long userId) {
        this.userId = userId;
    }

    public String getDeviceHash() {
        return deviceHash;
    }

    public void setDeviceHash(String deviceHash) {
        this.deviceHash = deviceHash;
    }

    public String getCategory() {
        return category;
    }

    public void setCategory(String category) {
        this.category = category;
    }

    public String getContent() {
        return content;
    }

    public void setContent(String content) {
        this.content = content;
    }

    public String getAppVersion() {
        return appVersion;
    }

    public void setAppVersion(String appVersion) {
        this.appVersion = appVersion;
    }

    public String getStatus() {
        return status;
    }

    public void setStatus(String status) {
        this.status = status;
    }

    public LocalDateTime getCreatedAt() {
        return createdAt;
    }

    public void setCreatedAt(LocalDateTime createdAt) {
        this.createdAt = createdAt;
    }
}
