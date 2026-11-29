import 'package:flutter_test/flutter_test.dart';
import 'package:zhaoyazhao/domain/category_tree.dart';
import 'package:zhaoyazhao/domain/listing_category_style.dart';

/// 叶子图标契约：非空、全树唯一、**每个叶子都有专属资产**。
///
/// 为什么要有这条测试：图标按「Material 名」存（服务端字段口径未变），
/// 名字写错不会编译报错，只会在运行时静默退回一级图标；
/// 而 I1 改判后真正的交付物是「叶子 id → 专属 SVG 资产」，
/// 缺资产同样不会报错，只会让同二级的多个叶子看起来一样。
/// 两者都属「看起来正常、实际错了」的缺陷，只能靠数据断言拦住。
void main() {
  test('叶子图标名非空', () {
    final missing = leafCategories
        .where((n) => (n.icon ?? '').isEmpty)
        .map((n) => '${n.id} ${n.name}')
        .toList();
    expect(missing, isEmpty, reason: '以下叶子未登记图标名：$missing');
  });

  test('叶子图标名全集唯一', () {
    final seen = <String, List<int>>{};
    for (final n in leafCategories) {
      seen.putIfAbsent(n.icon ?? '', () => <int>[]).add(n.id);
    }
    final dup = seen.entries.where((e) => e.value.length > 1).map((e) => '${e.key} → ${e.value}');
    expect(dup, isEmpty, reason: '以下字形被多个叶子复用：${dup.join('，')}');
  });

  test('每个叶子都有专属图标资产', () {
    final fallback = <String>[];
    for (final n in leafCategories) {
      if (categoryIconIdOf(n.id) != n.id) fallback.add('${n.id} ${n.name}');
    }
    expect(
      fallback,
      isEmpty,
      reason: '以下叶子缺专属字形，会回落所属二级：${fallback.join('，')}',
    );
  });
}
