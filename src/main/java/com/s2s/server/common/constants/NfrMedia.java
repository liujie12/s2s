package com.s2s.server.common.constants;

import java.util.Set;

/**
 * 媒体域 NFR 常量（[125]；单源真源对齐 openapi 契约与 PRD §13.2）。
 *
 * <p>职责：承载媒体数量/类型/大小阈值，供 ticket 校验引用，禁写死数字。</p>
 */
public final class NfrMedia {

    /**
     * 单帖媒体数量上限（openapi {@code media_ids maxItems: 9}）。
     */
    public static final int MAX_MEDIA_COUNT = 9;

    /**
     * 允许的图片 MIME 白名单（openapi {@code content_type enum}）。
     */
    public static final Set<String> ALLOWED_CONTENT_TYPES =
            Set.of("image/jpeg", "image/png", "image/webp");

    /**
     * 允许的音频 MIME 白名单（B2-4 模式② 语音零键盘；服务端走已备案模型 ASR）。
     *
     * <p>与图片分列而非并入 {@link #ALLOWED_CONTENT_TYPES}：commit 链对音频**不做**
     * EXIF 剥离与 {@code processImage}（音频无 EXIF，OSS 图片处理不适用），列分开
     * 让「是否需图片处理」由所属集合决定（见 {@code MediaService#commit}）。</p>
     */
    public static final Set<String> AUDIO_CONTENT_TYPES =
            Set.of("audio/mpeg", "audio/mp4", "audio/aac", "audio/wav", "audio/x-m4a");

    /**
     * 单文件字节上限（session-settled: user-directed，2026-09-23 定 20MB）。
     *
     * <p>设计文档未覆盖单文件上限（PRD §13.2 仅给「媒体合计 ≤200MB / 图片 ≤9」），
     * 经用户裁定定为 20MB，与合计上限自洽（9 × 20MB = 180MB &lt; 200MB）。</p>
     */
    public static final int MAX_SIZE_BYTES = 20 * 1024 * 1024;

    /**
     * 单条举报的凭证图片上限（openapi {@code POST /posts/{post_id}/report}
     * 与 {@code ConversationReportRequest} 的 {@code evidence maxItems: 3}）。
     *
     * <p>举报凭证只用于人工复核定位问题，不是内容展示位，故与帖子媒体上限
     * {@link #MAX_MEDIA_COUNT} 分开取值；DTO 校验与 service 二次校验共用本常量，
     * 避免两处各写一个数字。</p>
     */
    public static final int REPORT_EVIDENCE_MAX = 3;

    /**
     * 列表卡片封面缩略目标宽度（像素，U-00 批量签名用）。
     *
     * <p>取值依据：列表图位为 358 逻辑 px（I2 规格板），3 倍屏即 1074 物理 px，
     * 故取 1080 单档覆盖 1x/2x/3x —— 再大一档只是徒增流量，再小一档在 3x 屏会糊。
     * 该值只做等比缩放（{@code image/resize,w_1080}），不裁剪：裁剪比例归前端图位
     * {@code BoxFit.cover}，服务端改裁剪会让同一张图在不同图位下互相打架。</p>
     */
    public static final int COVER_THUMB_WIDTH_PX = 1080;

    /**
     * 工具类：禁止实例化。
     */
    private NfrMedia() {
        throw new AssertionError("NfrMedia 是常量类，不可实例化");
    }
}
