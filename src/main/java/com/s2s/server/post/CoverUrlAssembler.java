package com.s2s.server.post;

import com.s2s.server.common.constants.NfrMedia;
import com.s2s.server.post.mapper.PostMediaMapper;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import org.springframework.stereotype.Component;

/**
 * 列表卡片封面 URL 组装器（U-00，2026-11-29）。
 *
 * <p>职责：把「一批帖子」的封面对象键<b>批量</b>现签为可访问 URL，供
 * {@code MapService#searchPosts} 回填 {@code PostCard.cover_url}。与
 * {@link AvatarUrlAssembler} 同口径（读时现签、不落库），差别有两点：</p>
 * <ul>
 *   <li>封面必须走 {@code post_media} 查表 —— 帖子表没有封面列，「哪张图是封面」
 *       是 {@code audit_status=pass} 图片里 id 最小的一张（口径在 mapper XML 里）；</li>
 *   <li>分批而非逐条 —— 列表一页 20 张卡，逐帖查库会成 N+1；本类一次 IN 查询
 *       取回整页封面，再逐张签名。</li>
 * </ul>
 *
 * <p>签名一律带 OSS 图片处理参数（等比缩到
 * {@link NfrMedia#COVER_THUMB_WIDTH_PX}）：列表图位只有 358 逻辑 px，下发原图
 * 是纯浪费流量。处理串必须经 {@link OssClient#signAccessUrl(String, String)}
 * 参与签名，禁止拼在已签 URL 后面，否则 OSS 回 {@code 403 SignatureDoesNotMatch}。</p>
 */
@Component
public class CoverUrlAssembler {

    private final PostMediaMapper mediaMapper;
    private final OssClient ossClient;

    /**
     * 构造封面 URL 组装器。
     *
     * @param mediaMapper 帖子媒体 Mapper（批量取 pass 图片对象键）
     * @param ossClient   OSS 客户端（带图片处理参数的签名访问 URL）
     */
    public CoverUrlAssembler(PostMediaMapper mediaMapper, OssClient ossClient) {
        this.mediaMapper = mediaMapper;
        this.ossClient = ossClient;
    }

    /**
     * 批量解析帖子的封面 URL。
     *
     * <p>无封面（无 pass 图片、或只有音频）的帖子<b>不出现在返回 Map 里</b>，
     * 调用方保持 {@code cover_url=null}，前端自然落到无图占位块。</p>
     *
     * @param postIds 帖子 ID 集合；null/空集合返回空 Map（不打库）
     * @return 帖子 ID → 带签名的缩略封面 URL；无封面的帖子不出现
     */
    public Map<Long, String> coverUrls(List<Long> postIds) {
        if (postIds == null || postIds.isEmpty()) {
            return Map.of();
        }
        List<Map<String, Object>> rows = mediaMapper.selectPassImageCovers(postIds);
        if (rows == null || rows.isEmpty()) {
            return Map.of();
        }
        Map<Long, String> urls = new HashMap<>(rows.size());
        for (Map<String, Object> row : rows) {
            Object postId = row.get("post_id");
            String objectKey = (String) row.get("object_key");
            if (postId == null || objectKey == null || objectKey.isBlank()) {
                continue;
            }
            // pass 图片的原图已在 commit 时删除，可读对象是 display/ 展示副本；
            // 该推导的唯一出处见 MediaService#readableKeyOf 与 OssClient#displayKeyOf。
            urls.put(
                    ((Number) postId).longValue(),
                    ossClient.signAccessUrl(
                            OssClient.displayKeyOf(objectKey),
                            OssClient.imageResizeProcess(NfrMedia.COVER_THUMB_WIDTH_PX)));
        }
        return urls;
    }
}
