package com.s2s.server.post;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

import com.s2s.server.common.constants.NfrMedia;
import com.s2s.server.post.mapper.PostMediaMapper;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

/**
 * 列表封面组装器单测（U-00）。
 *
 * <p>锁三条口径：① 只有 pass 图片进入候选（SQL 侧过滤，这里验服务层不越权补图）；
 * ② 签名对象是 {@code display/} 展示副本且带等比缩放处理参数；③ 空 ID 集合不打库 ——
 * 空 {@code IN ()} 在部分 MySQL 版本直接语法错，且完全没必要发。</p>
 */
class CoverUrlAssemblerTest {

    private PostMediaMapper mediaMapper;
    private OssClient ossClient;
    private CoverUrlAssembler assembler;

    /**
     * 每测前置：mock Mapper 与 OSS，装配被测组装器。
     */
    @BeforeEach
    void setUp() {
        mediaMapper = mock(PostMediaMapper.class);
        ossClient = mock(OssClient.class);
        assembler = new CoverUrlAssembler(mediaMapper, ossClient);
    }

    /**
     * 场景：两条有封面的帖子 → 各得一条签名 URL，键为原图对象键的展示副本。
     */
    @Test
    void 批量签封面走展示副本并带缩略参数() {
        when(mediaMapper.selectPassImageCovers(anyList())).thenReturn(List.of(
                coverRow(11L, "posts/u1/a.jpg"),
                coverRow(12L, "posts/u1/b.jpg")));
        when(ossClient.signAccessUrl(anyString(), anyString()))
                .thenReturn("https://oss.example/signed");

        Map<Long, String> urls = assembler.coverUrls(List.of(11L, 12L));

        assertEquals(2, urls.size());
        assertEquals("https://oss.example/signed", urls.get(11L));
        verify(ossClient).signAccessUrl(
                eq(OssClient.displayKeyOf("posts/u1/a.jpg")),
                eq(OssClient.imageResizeProcess(NfrMedia.COVER_THUMB_WIDTH_PX)));
    }

    /**
     * 场景：空集合 / null → 返回空 Map 且完全不触碰持久层。
     */
    @Test
    void 空集合不打库() {
        assertTrue(assembler.coverUrls(List.of()).isEmpty());
        assertTrue(assembler.coverUrls(null).isEmpty());
        verifyNoInteractions(mediaMapper);
    }

    /**
     * 场景：SQL 未命中有审封面 → 空 Map（调用方保持 cover_url=null）。
     */
    @Test
    void 无有审封面返回空Map() {
        when(mediaMapper.selectPassImageCovers(anyList())).thenReturn(List.of());

        assertTrue(assembler.coverUrls(List.of(99L)).isEmpty());
        verify(mediaMapper, times(1)).selectPassImageCovers(List.of(99L));
        verifyNoInteractions(ossClient);
    }

    /**
     * 场景：行里 object_key 为空（脏数据）→ 跳过该帖，不签无效键。
     */
    @Test
    void 空对象键跳过() {
        when(mediaMapper.selectPassImageCovers(anyList()))
                .thenReturn(List.of(coverRow(21L, "  ")));

        assertTrue(assembler.coverUrls(List.of(21L)).isEmpty());
    }

    /**
     * 构造一行 Mapper 返回（列名与 `selectPassImageCovers` 对齐）。
     *
     * @param postId    帖子 ID
     * @param objectKey 原图对象键
     * @return 模拟 DB 行
     */
    private Map<String, Object> coverRow(long postId, String objectKey) {
        Map<String, Object> row = new HashMap<>();
        row.put("post_id", postId);
        row.put("object_key", objectKey);
        return row;
    }
}
