/// 手动选择城市底部弹层（PRD §6.4.4「手动选择城市」出口，DEC-24）。
///
/// 城市列表来自 `/cities`（[citiesProvider]），选中城市用于确定地图中心与
/// `radius=city` 请求入参，不在客户端做行政区过滤。弹层内提供名称搜索，
/// 覆盖后端返回的全部城市。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design_tokens.dart';
import 'city.dart';
import 'city_provider.dart';

/// 弹出城市选择弹层。
///
/// 参数：[context] 当前构建上下文。
/// 返回：[Future]<[CityItem]?> 用户选中的城市；取消（下滑/点遮罩）返回 null。
Future<CityItem?> showCitySelectorSheet(BuildContext context) {
  return showModalBottomSheet<CityItem>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const _CitySelectorSheet(),
  );
}

/// 城市选择弹层内容（含搜索框与结果列表）。
class _CitySelectorSheet extends ConsumerStatefulWidget {
  const _CitySelectorSheet();

  @override
  ConsumerState<_CitySelectorSheet> createState() => _CitySelectorSheetState();
}

/// 城市选择弹层状态。
class _CitySelectorSheetState extends ConsumerState<_CitySelectorSheet> {
  /// 搜索输入控制器。
  final TextEditingController _searchController = TextEditingController();

  /// 当前搜索关键词（空串表示展示全部城市）。
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// 按名称过滤城市。
  ///
  /// 兼容用户输入行政区全称（如「杭州市」「北京市」）：先按原词匹配，未命中时
  /// 去掉「市/省/特别行政区」后缀再匹配；纯数字关键词按 adcode 精确匹配。
  ///
  /// 参数：[cities] 后端返回的完整城市列表。
  /// 返回：命中的城市；关键词为空时返回原列表。
  List<CityItem> _filter(List<CityItem> cities) {
    final keyword = _query.trim();
    if (keyword.isEmpty) return cities;
    final normalized = _stripAdministrativeSuffix(keyword);
    final isAdcode = RegExp(r'^\d{6}$').hasMatch(keyword);
    return cities
        .where((city) {
          if (city.name.contains(keyword) || city.name.contains(normalized)) {
            return true;
          }
          return isAdcode && city.adcode == keyword;
        })
        .toList(growable: false);
  }

  /// 去掉行政区划全称后缀，便于「杭州市」命中「杭州」。
  ///
  /// 参数：[keyword] 用户原始关键词。
  /// 返回：去掉一个后缀后的关键词；无后缀或去掉后为空时返回原词。
  String _stripAdministrativeSuffix(String keyword) {
    for (final suffix in const ['特别行政区', '省', '市']) {
      if (keyword.endsWith(suffix) && keyword.length > suffix.length) {
        return keyword.substring(0, keyword.length - suffix.length);
      }
    }
    return keyword;
  }

  /// 清空搜索关键词并刷新列表。
  ///
  /// 参数：无。
  /// 返回：void。
  void _clearSearch() {
    _searchController.clear();
    setState(() => _query = '');
  }

  @override
  Widget build(BuildContext context) {
    final citiesAsync = ref.watch(citiesProvider);
    // 键盘弹起时给底部留出空间，避免搜索框与首屏结果被遮挡。
    final keyboardInset = MediaQuery.of(context).viewInsets.bottom;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.md + keyboardInset,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '手动选择城市',
              style: TextStyle(
                fontSize: AppTypeScale.h2.size,
                height: AppTypeScale.h2.lineHeight,
                fontWeight: FontWeight.w600,
                color: const Color(AppColors.textPrimary),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '用于确定地图中心，全城范围口径以所选城市为准',
              style: TextStyle(
                fontSize: AppTypeScale.small.size,
                color: const Color(AppColors.textSecondary),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              autocorrect: false,
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                hintText: '搜索城市名称',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清空',
                        icon: const Icon(Icons.clear),
                        onPressed: _clearSearch,
                      ),
                isDense: true,
                filled: true,
                fillColor: const Color(AppColors.surface),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.sm,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  borderSide: const BorderSide(color: Color(AppColors.border)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  borderSide: const BorderSide(color: Color(AppColors.border)),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Flexible(
              child: citiesAsync.when(
                loading: () => const _CityListLoading(),
                error: (error, _) => _CityListError(
                  onRetry: () => ref.invalidate(citiesProvider),
                ),
                data: (cities) {
                  final filtered = _filter(cities);
                  if (filtered.isEmpty) {
                    return _CityListEmpty(query: _query.trim());
                  }
                  return _CityList(
                    cities: filtered,
                    onSelect: (city) => Navigator.pop(context, city),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 城市列表加载态。
class _CityListLoading extends StatelessWidget {
  const _CityListLoading();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: 160,
      child: Center(child: CircularProgressIndicator()),
    );
  }
}

/// 城市列表错误态（含重试）。
class _CityListError extends StatelessWidget {
  const _CityListError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 160,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '城市列表加载失败',
            style: TextStyle(
              fontSize: AppTypeScale.body.size,
              color: const Color(AppColors.textSecondary),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}

/// 无匹配结果态。
class _CityListEmpty extends StatelessWidget {
  const _CityListEmpty({required this.query});

  /// 当前搜索关键词（空串表示后端未返回任何城市）。
  final String query;

  @override
  Widget build(BuildContext context) {
    final message = query.isEmpty ? '暂无可选城市' : '没有找到「$query」相关的城市';
    return SizedBox(
      height: 140,
      child: Center(
        child: Text(
          message,
          style: TextStyle(
            fontSize: AppTypeScale.body.size,
            color: const Color(AppColors.textSecondary),
          ),
        ),
      ),
    );
  }
}

/// 城市列表。
class _CityList extends StatelessWidget {
  const _CityList({required this.cities, required this.onSelect});

  final List<CityItem> cities;
  final void Function(CityItem) onSelect;

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      shrinkWrap: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: cities.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final city = cities[index];
        return ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            city.name,
            style: TextStyle(
              fontSize: AppTypeScale.body.size,
              color: const Color(AppColors.textPrimary),
            ),
          ),
          onTap: () => onSelect(city),
        );
      },
    );
  }
}
