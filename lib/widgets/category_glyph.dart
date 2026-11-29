/// 分类图标统一入口（I1 定稿：Phosphor fill 字形 + 高德式圆盘）。
///
/// 资产位于 `assets/icons/category/{类目 id}.svg`（Phosphor Icons，MIT 许可，
/// 经 Iconify 拉取）。本文件只做三件事：
/// 1. 类目图标 id → 资产路径（文件名即 id，不另建映射表）；
/// 2. Widget 层渲染单色字形（[CategoryGlyph]）；
/// 3. 地图画布层按 (id, 颜色) 缓存矢量 `Picture`（[CategoryIconPictures]）。
///
/// **为什么不再手绘**：I1 变更记录（2026-11-29，用户授权）把手绘线稿判为
/// 「视觉效果差、语义表达一般」，且旧图形在 18–24px 下细部糊成噪点。
/// 改判后全库只走一套 fill 字形，**同一入口**渲染，不再出现 Material 原厂图标。
///
/// **为什么画布层要单独缓存**：地图 Marker 由单个 `CustomPaint` 绘制，
/// 无法在其内使用 `SvgPicture`（需要 Widget 树与异步加载）。这里预加载成
/// `Picture` 后按 (id, 颜色) 复用，绘制时只做一次 translate + scale，
/// 5 万点档位下不会变成「每个点解析一次 SVG」。
library;

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../domain/listing_category_style.dart';

/// 类目图标资产目录（pubspec 中已整体注册）。
const String categoryIconAssetRoot = 'assets/icons/category';

/// 类目图标 id → 资产路径。
///
/// 参数：[iconId] 图标 id（一级 `1`–`5`、二级 `101`–`505`、叶子 `10101`–`50506`）。
/// 返回：资产路径；id 为空时返回 null（调用方走 Material 兜底）。
String? categoryIconAssetOf(int? iconId) =>
    iconId == null ? null : '$categoryIconAssetRoot/$iconId.svg';

/// 单色类目字形（无底盘）。
///
/// 调用方决定底盘：列表徽标是圆角方、地图 Pin 与详情卡是圆、筛选 chip 无底。
/// 这样同一枚字形在 5 处入口完全一致，差异只体现在底盘与配色上。
class CategoryGlyph extends StatelessWidget {
  /// 创建类目字形。
  ///
  /// 参数：
  /// - [iconId] 图标 id（叶子列用 `categoryIconIdOf`，其余表面用 `midCategoryIconIdOf`）；
  ///   为 null 时用 [fallbackIcon]；
  /// - [size] 绘制边长（正方形）；
  /// - [color] 字形颜色（fill 单色）；
  /// - [fallbackIcon] 资产缺失时的 Material 兜底字形。
  const CategoryGlyph({
    super.key,
    required this.iconId,
    required this.size,
    required this.color,
    this.fallbackIcon,
  });

  /// 图标 id。
  final int? iconId;

  /// 边长。
  final double size;

  /// 字形颜色。
  final Color color;

  /// 资产缺失时的兜底字形（未登记新叶子 / 中性降级）。
  final IconData? fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final String? asset = categoryIconAssetOf(iconId);
    final Widget glyph = asset == null
        ? Icon(fallbackIcon ?? neutralCategoryIcon, size: size, color: color)
        : SvgPicture.asset(
            asset,
            width: size,
            height: size,
            // 资产内是 `fill="currentColor"`，整枚染色保证「单色字形」，
            // 不会因为某个叶子图标的固定填色而在深底上消失。
            colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
          );
    // 外层固定边长 + Center：调用方的底盘常给出紧约束（44 徽标、40 圆标），
    // 直接塞进去会被拉成底盘尺寸，字形就不再是设计要求的「占盘 60%」。
    return SizedBox(
      width: size,
      height: size,
      child: Center(child: glyph),
    );
  }
}

/// 地图画布层的类目图标缓存。
///
/// 只缓存**用到过的** (id, 颜色) 组合：地图上字形要么是白色（资源态），
/// 要么是所属大类色（需求态），不会出现任意取色，组合数天然有界。
class CategoryIconPictures {
  CategoryIconPictures._();

  /// 已解析的矢量图，键为 `id:argb`。
  static final Map<String, ui.Picture> _pictures = <String, ui.Picture>{};

  /// 正在解析的键，防同一组合并发重复解析。
  static final Set<String> _loading = <String>{};

  /// 缓存版本号：每就绪一枚图标自增，供 `CustomPainter(repaint:)` 监听重绘。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 资产 SVG 的视口边长（与 `assets/icons/category/*.svg` 的 viewBox 一致）。
  static const double _viewBox = 256;

  /// 组合键。
  ///
  /// 参数：[iconId] 图标 id；[color] 目标颜色。
  /// 返回：缓存键。
  static String _key(int iconId, Color color) => '$iconId:${color.toARGB32()}';

  /// 取已缓存的矢量图。
  ///
  /// 参数：[iconId] 图标 id；[color] 目标颜色。
  /// 返回：已就绪的 `Picture`；未就绪或 id 为空时返回 null（调用方本帧跳过）。
  static ui.Picture? pictureOf(int? iconId, Color color) =>
      iconId == null ? null : _pictures[_key(iconId, color)];

  /// 预加载图标。
  ///
  /// 参数：
  /// - [iconIds] 需要预热的图标 id（null 项自动跳过）；
  /// - [colors] 需要预热的颜色（地图上通常只有白色与分类色）。
  /// 返回：无；解析完成会自增 [revision]，驱动画布重绘。
  static Future<void> warmUp(
    Iterable<int?> iconIds,
    Iterable<Color> colors,
  ) async {
    final List<Future<void>> tasks = <Future<void>>[];
    for (final int? id in iconIds) {
      if (id == null) continue;
      for (final Color color in colors) {
        final String key = _key(id, color);
        if (_pictures.containsKey(key) || !_loading.add(key)) continue;
        tasks.add(_load(id, color, key));
      }
    }
    await Future.wait(tasks);
  }

  /// 解析单枚图标。
  ///
  /// 参数：[id] 图标 id；[color] 目标颜色；[key] 缓存键。
  /// 返回：完成即写入缓存；资产缺失时静默放弃（调用方走 Material 兜底）。
  static Future<void> _load(int id, Color color, String key) async {
    try {
      final String svg = await rootBundle.loadString(
        '$categoryIconAssetRoot/$id.svg',
      );
      final PictureInfo info = await vg.loadPicture(
        SvgStringLoader(svg, theme: SvgTheme(currentColor: color)),
        null,
      );
      _pictures[key] = info.picture;
      revision.value++;
    } catch (_) {
      // 服务端新增了未登记的叶子（§16.4 预期内）时资产不存在：
      // 保持未缓存，由调用方退回中性 Material 字形。
    } finally {
      _loading.remove(key);
    }
  }

  /// 在画布上以 [center] 为中心、边长 [size] 画出字形。
  ///
  /// 参数：
  /// - [canvas] 画布；
  /// - [iconId] 图标 id；
  /// - [center] 字形中心；
  /// - [size] 字形边长；
  /// - [color] 字形颜色（须与 [warmUp] 时的颜色一致，否则视为未缓存）。
  /// 返回：画出来为 true；图标未就绪返回 false（调用方画兜底字形）。
  static bool paint(
    Canvas canvas,
    int? iconId,
    Offset center,
    double size,
    Color color,
  ) {
    final ui.Picture? picture = pictureOf(iconId, color);
    if (picture == null) return false;
    canvas.save();
    canvas.translate(center.dx - size / 2, center.dy - size / 2);
    canvas.scale(size / _viewBox);
    canvas.drawPicture(picture);
    canvas.restore();
    return true;
  }
}
