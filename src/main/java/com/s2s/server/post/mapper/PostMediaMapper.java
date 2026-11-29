package com.s2s.server.post.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.s2s.server.post.entity.PostMediaEntity;
import java.util.List;
import java.util.Map;
import org.apache.ibatis.annotations.Mapper;
import org.apache.ibatis.annotations.Param;

/**
 * 帖子媒体 Mapper（[125]）。
 *
 * <p>继承 {@link BaseMapper}，复用 MyBatis-Plus 通用 CRUD；孤儿 media 清理扫描
 * 由 [129] 定时任务按 {@code idx_audit_status_created} 索引执行。</p>
 */
@Mapper
public interface PostMediaMapper extends BaseMapper<PostMediaEntity> {

    /**
     * 批量取多个帖子的封面媒体（U-00：列表卡片 {@code cover_url} 回填）。
     *
     * <p>口径见 {@code mapper/PostMediaMapper.xml}：只取 <b>{@code audit_status=pass}</b>
     * 的 <b>图片</b>，每帖取 id 最小的一张；一次 IN 查询覆盖整页，避免逐帖查库。</p>
     *
     * @param postIds 帖子 ID 集合（调用方保证非空，且数量为一页上限）
     * @return 每行两列：{@code post_id}（Long）、{@code object_key}（String，原图对象键）
     */
    List<Map<String, Object>> selectPassImageCovers(@Param("postIds") List<Long> postIds);
}
