import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhaoyazhao/domain/category_tree.dart';
import 'package:zhaoyazhao/domain/listing_category.dart';
import 'package:zhaoyazhao/domain/listing_category_style.dart';
import 'package:zhaoyazhao/widgets/category_glyph.dart';

/// 分类图标契约（I1 定稿：Phosphor fill 资产，文件名即类目 id）。
///
/// 为什么要有这组断言：图标按 id 取资产，**资产名写错不会编译报错**，
/// 只会在运行时静默退回 Material 字形 —— 而「全树不再出现 Material 原厂图标」
/// 正是 I1 的交付判据。缺文件、路径拼错、id 集合与分类树漂移，
/// 都只能靠这里拦住。
void main() {
  test('图标 id 解析：叶子优先，未登记逐级回落', () {
    expect(categoryIconIdOf(null), isNull);
    expect(categoryIconIdOf(1), 1);
    expect(categoryIconIdOf(101), 101);
    expect(categoryIconIdOf(30302), 30302, reason: '发布选择器叶子列取自身字形');
    expect(categoryIconIdOf(50601), 5, reason: '未登记叶子回落所属一级');
    expect(categoryIconIdOf(999), isNull, reason: '未登记二级且无对应一级');
  });

  test('非选择器表面一律取二级档', () {
    expect(midCategoryIconIdOf(30302), 303, reason: '叶子折到所属二级');
    expect(midCategoryIconIdOf(4), 4, reason: '一级原样返回');
    expect(
      midCategoryIconIdFor(leafCategoryId: null, topCategory: ListingCategory.house),
      2,
      reason: '只有大类时回落一级',
    );
    expect(midCategoryIconIdFor(leafCategoryId: 999, topCategory: null), isNull);
  });

  test('全树 152 个类目 id 都有可读资产', () {
    final ids = <int>{};
    for (final top in categoryTree) {
      ids.add(categoryIconIdOf(top.id)!);
      for (final mid in top.children) {
        ids.add(categoryIconIdOf(mid.id)!);
        for (final leaf in mid.children) {
          expect(
            categoryIconIdOf(leaf.id),
            leaf.id,
            reason: '${leaf.id} ${leaf.name} 缺专属资产，会回落二级字形',
          );
          ids.add(leaf.id);
        }
      }
    }
    expect(ids.length, 152, reason: '一级 5 + 二级 25 + 叶子 122');

    final missing = <String>[];
    for (final id in ids) {
      final file = File(categoryIconAssetOf(id)!);
      if (!file.existsSync()) {
        missing.add('${file.path} 不存在');
        continue;
      }
      if (!file.readAsStringSync().contains('<path')) {
        missing.add('${file.path} 不是有效字形');
      }
    }
    expect(missing, isEmpty, reason: missing.join('；'));
  });

  testWidgets('资产可被 SvgPicture 正常解析', (tester) async {
    // 抽查一级 / 叶子 / 服务族叶子：验证 pubspec 注册、路径拼接与 SVG 本身都能用。
    for (final id in [1, 30304, 50506]) {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: CategoryGlyph(
              iconId: id,
              size: 24,
              color: const Color(0xFFFFFFFF),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$id 解析失败');
    }
  });

  testWidgets('地图画布缓存按 (id, 颜色) 命中', (tester) async {
    const color = Color(0xFFFFFFFF);
    expect(CategoryIconPictures.pictureOf(30304, color), isNull);
    await CategoryIconPictures.warmUp([30304], [color]);
    expect(CategoryIconPictures.pictureOf(30304, color), isNotNull);
  });

  testWidgets('id 为空时退回 Material 兜底字形', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: CategoryGlyph(
          iconId: null,
          fallbackIcon: Icons.restaurant,
          size: 20,
          color: Color(0xFF3B82F6),
        ),
      ),
    );
    expect(find.byIcon(Icons.restaurant), findsOneWidget);
  });
}
