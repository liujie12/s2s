import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhaoyazhao/domain/category_tree.dart';
import 'package:zhaoyazhao/features/discovery/discovery_providers.dart';

/// I3 封面 403 换签去重单测。
///
/// 锁定的行为：同一查询条件只允许重取一次（防 403 → 重取 → 403 循环），
/// 但换个条件（值不相等的新 [SearchQuery]）应当重新享有一次机会。
void main() {
  /// 构造一个最小可用的查询（字段值只求 `==` 可比较，不参与真实请求）。
  SearchQuery query({
    String sort = 'distance',
    double lat = 30.28,
  }) {
    return SearchQuery(
      leafCategoryIds: const [20101],
      postTypes: const ['resource'],
      radius: '5',
      gridId: '26701_6727',
      categoryVersion: categoryTreeVersion,
      lng: 120.15,
      lat: lat,
      sort: sort,
    );
  }

  test('同一查询条件只登记一次，第二次返回 false', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(coverResignProvider.notifier);

    expect(notifier.markResigned(query()), isTrue);
    expect(notifier.markResigned(query()), isFalse);
    expect(container.read(coverResignProvider), hasLength(1));
  });

  test('条件变化（值不相等）重新享有一次机会', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(coverResignProvider.notifier);

    expect(notifier.markResigned(query(sort: 'distance')), isTrue);
    expect(notifier.markResigned(query(sort: 'distance')), isFalse);
    expect(notifier.markResigned(query(sort: 'publish_time')), isTrue);
    expect(notifier.markResigned(query(lat: 30.29)), isTrue);
    expect(container.read(coverResignProvider), hasLength(3));
  });
}
