package com.s2s.server.city;

import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.s2s.server.city.dto.CitiesResponse;
import com.s2s.server.city.dto.CityItem;
import java.io.IOException;
import java.io.InputStream;
import java.util.List;
import org.springframework.core.io.ClassPathResource;
import org.springframework.stereotype.Service;

/**
 * 城市服务（[132]；PRD §6.4.4「手动选择城市」数据源）。
 *
 * <p>职责：返回可选城市列表（{@code GET /cities}）。城市表为静态资源
 * {@code city/cities.json}（按高德行政区划数据生成，覆盖 34 个省级行政区下
 * 372 个地级及以上城市，坐标为 GCJ-02）。选中城市仅用于确定地图中心与
 * {@code radius=city} 请求入参，不在客户端做行政区过滤（DEC-24 裁定
 * 「后端补 /cities 接口」）。</p>
 *
 * <p>后续若引入真实行政区划数据源（城市表或第三方逆地理），替换点集中在本类的
 * [CITIES_RESOURCE]，对外契约与调用方不变。</p>
 */
@Service
public class CityService {

    /** 城市表资源路径（classpath 相对路径）。 */
    private static final String CITIES_RESOURCE = "city/cities.json";

    /** 城市列表（启动时一次性加载，只读）。 */
    private final List<CityItem> cities;

    /**
     * 构造城市服务并加载城市表。
     *
     * @param objectMapper JSON 序列化器（Spring 容器注入）
     */
    public CityService(ObjectMapper objectMapper) {
        this.cities = loadCities(objectMapper);
    }

    /**
     * 返回可选城市列表。
     *
     * @return {@link CitiesResponse} 城市列表
     */
    public CitiesResponse listCities() {
        return new CitiesResponse(cities);
    }

    /**
     * 从 classpath 加载城市表。
     *
     * @param objectMapper JSON 序列化器
     * @return 不可变城市列表
     * @throws IllegalStateException 资源缺失或解析失败（启动期即失败，不留空列表）
     */
    private static List<CityItem> loadCities(ObjectMapper objectMapper) {
        try (InputStream input = new ClassPathResource(CITIES_RESOURCE).getInputStream()) {
            List<CityItem> parsed =
                    objectMapper.readValue(input, new TypeReference<List<CityItem>>() {});
            return List.copyOf(parsed);
        } catch (IOException e) {
            throw new IllegalStateException("加载城市表失败: " + CITIES_RESOURCE, e);
        }
    }
}
