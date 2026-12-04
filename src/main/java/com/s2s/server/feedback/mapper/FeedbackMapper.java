package com.s2s.server.feedback.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.s2s.server.feedback.entity.FeedbackEntity;
import org.apache.ibatis.annotations.Mapper;

/**
 * 意见反馈 Mapper（映射表 {@code feedback}；V40）。
 *
 * <p>本功能只有「提交一条反馈」一条写路径，{@link BaseMapper#insert} 即完整表达；
 * 列表与处理流转归运营侧（后续工单功能），本期不预置查询方法。</p>
 *
 * <p><b>注册方式</b>：包名以 {@code .mapper} 结尾，由启动类
 * {@code @MapperScan("com.s2s.server.**.mapper")} 扫描注册（装配门禁
 * {@code MapperScanCoverageTest} 会校验）。</p>
 */
@Mapper
public interface FeedbackMapper extends BaseMapper<FeedbackEntity> {
}
