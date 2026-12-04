package com.s2s.server.analytics.mapper;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.time.LocalDateTime;
import org.apache.ibatis.annotations.Mapper;
import org.apache.ibatis.annotations.Param;

/**
 * 上架指标持久层（设备日活 + 指标快照）。
 *
 * <p><b>注册方式</b>：由启动类 {@code @MapperScan("com.s2s.server.**.mapper")} 扫描注册。</p>
 *
 * <p><b>时间口径</b>：所有「业务日」由调用方按 {@code Asia/Shanghai} 算好后传入，
 * 本层不做时区转换（{@code DATETIME} 无时区，SQL 内 {@code CONVERT_TZ} 会静默错位）。
 * 日界统一采用左闭右开 {@code [start, end)}。</p>
 */
@Mapper
public interface AnalyticsMapper {

    /**
     * 取设备首次出现的业务日（留存 cohort 起点）。
     *
     * @param deviceHash 设备指纹 HMAC 十六进制串
     * @return {@link LocalDate} 首次出现日；设备从未出现时为 {@code null}
     */
    LocalDate selectFirstSeenDay(@Param("deviceHash") String deviceHash);

    /**
     * 写入或更新一条设备日活。
     *
     * <p>幂等：主键 {@code (day, device_hash)}；重复写只回填 {@code user_id_at_day}，
     * 且用 {@code COALESCE} 保证「当日首次登录值」不被后续请求覆盖（历史不回溯）。</p>
     *
     * @param day          业务日（Asia/Shanghai）
     * @param deviceHash   设备指纹 HMAC 十六进制串
     * @param userId       当日首次登录用户；游客为 {@code null}
     * @param firstSeenDay 该设备首次出现日（写入后不变）
     * @return int 受影响行数
     */
    int upsertDailyActivity(@Param("day") LocalDate day,
            @Param("deviceHash") String deviceHash,
            @Param("userId") Long userId,
            @Param("firstSeenDay") LocalDate firstSeenDay);

    /**
     * 统计业务日内新增注册用户数。
     *
     * @param start 日界起点（含）
     * @param end   日界终点（不含）
     * @return int 新增用户数
     */
    int countRegisteredUsers(@Param("start") LocalDateTime start, @Param("end") LocalDateTime end);

    /**
     * 统计业务日内未登录设备数（游客设备数）。
     *
     * @param day 业务日
     * @return int 游客设备数
     */
    int countGuestDevices(@Param("day") LocalDate day);

    /**
     * 统计业务日内登录用户去重数（活跃用户数）。
     *
     * @param day 业务日
     * @return int 活跃用户数
     */
    int countActiveUsers(@Param("day") LocalDate day);

    /**
     * 统计业务区间内登录用户去重数（滚动 7 日分母）。
     *
     * @param start 起始业务日（含）
     * @param end   结束业务日（含）
     * @return int 去重活跃用户数
     */
    int countActiveUsersBetween(@Param("start") LocalDate start, @Param("end") LocalDate end);

    /**
     * 统计业务日内设备去重数（活跃设备数）。
     *
     * @param day 业务日
     * @return int 活跃设备数
     */
    int countActiveDevices(@Param("day") LocalDate day);

    /**
     * 统计业务区间内发起会话的去重用户数（渠道 conversation / apply）。
     *
     * @param start 日界起点（含）
     * @param end   日界终点（不含）
     * @return int 去重用户数
     */
    int countConversationUsers(@Param("start") LocalDateTime start,
            @Param("end") LocalDateTime end);

    /**
     * 统计业务区间内获取联系方式的次数（渠道 phone / wechat）。
     *
     * @param start 日界起点（含）
     * @param end   日界终点（不含）
     * @return int 取号次数
     */
    int countContactReveals(@Param("start") LocalDateTime start,
            @Param("end") LocalDateTime end);

    /**
     * 统计业务区间内提交的意见反馈数。
     *
     * @param start 日界起点（含）
     * @param end   日界终点（不含）
     * @return int 反馈数
     */
    int countFeedback(@Param("start") LocalDateTime start, @Param("end") LocalDateTime end);

    /**
     * 游客留存 cohort 基数：首次出现日即 cohort 日、且首日为游客的设备数。
     *
     * @param cohortDay cohort 业务日
     * @return int cohort 设备数
     */
    int countGuestCohort(@Param("cohortDay") LocalDate cohortDay);

    /**
     * 游客留存回访数：cohort 设备在指定回访日再次出现的数量。
     *
     * @param cohortDay cohort 业务日
     * @param visitDay  回访业务日（cohort 日 +1 / +7）
     * @return int 回访设备数
     */
    int countGuestRetained(@Param("cohortDay") LocalDate cohortDay,
            @Param("visitDay") LocalDate visitDay);

    /**
     * 注册用户 cohort 基数：注册日落在业务区间内的用户数。
     *
     * @param start 日界起点（含）
     * @param end   日界终点（不含）
     * @return int cohort 用户数
     */
    int countUserCohort(@Param("start") LocalDateTime start, @Param("end") LocalDateTime end);

    /**
     * 注册用户留存回访数：cohort 用户在指定回访日有设备活跃记录的去重用户数。
     *
     * @param start    注册日界起点（含）
     * @param end      注册日界终点（不含）
     * @param visitDay 回访业务日（注册日 +1 / +7）
     * @return int 回访用户数
     */
    int countUserRetained(@Param("start") LocalDateTime start,
            @Param("end") LocalDateTime end,
            @Param("visitDay") LocalDate visitDay);

    /**
     * 写入或更新一条指标日快照（主键 {@code day + metric_key}）。
     *
     * @param day         业务日；留存类写 cohort 日
     * @param metricKey   指标键（见 {@code NfrAnalytics}）
     * @param metricValue 指标值；比率类为 0–1 小数
     * @param calcAt      计算时刻
     * @return int 受影响行数
     */
    int upsertMetric(@Param("day") LocalDate day,
            @Param("metricKey") String metricKey,
            @Param("metricValue") BigDecimal metricValue,
            @Param("calcAt") LocalDateTime calcAt);
}
