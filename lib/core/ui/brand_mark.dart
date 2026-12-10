/// 品牌符号（双环 + 圆盘 + 足迹）的唯一绘制实现。
///
/// 结构真源为 `footprint-standalone.svg`（viewBox 1024）：外环
/// 395.84 / 361.87、内环 305.84 / 273.54、中央圆盘 227.08，足迹复用
/// [FootprintGeometry]（fp2 坐标真源）。各消费位只换三处颜色、不换形：
/// - 发布键：圈与盘同色、足迹白色（反相）；
/// - 启动页：圈与盘白色、足迹主色（与 Android 自适应图标前景层一致）。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'footprint_geometry.dart';

/// 双环 + 圆盘 + 足迹的品牌符号画笔。
class BrandMarkPainter extends CustomPainter {
  /// 构造品牌符号画笔。
  ///
  /// 参数：[ringColor] 两道波纹环颜色；[discColor] 中央圆盘颜色；
  /// [footprintColor] 足迹颜色。
  const BrandMarkPainter({
    required this.ringColor,
    required this.discColor,
    required this.footprintColor,
  }) : super(repaint: null);

  /// 波纹圈 / 圆盘公共圆心（inverse SVG：cx=511.3, cy=506）。
  static const Offset _center = Offset(511.3, 506);

  /// 外环半径：外缘 / 内缘。
  static const double _ring1Outer = 395.84;
  static const double _ring1Inner = 361.87;

  /// 内环半径：外缘 / 内缘。
  static const double _ring2Outer = 305.84;
  static const double _ring2Inner = 273.54;

  /// 中央圆盘半径。
  static const double _discRadius = 227.08;

  /// 波纹环颜色。
  final Color ringColor;

  /// 中央圆盘颜色。
  final Color discColor;

  /// 足迹颜色。
  final Color footprintColor;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 1024);

    final Paint ringPaint = Paint()..color = ringColor;

    // 用「双圆 evenOdd 填充」而非描边：Impeller 不保证按画布矩阵缩放
    // strokeWidth，小尺寸下描边会被画成整块实心圆。
    final Path ring1 = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: _center, radius: _ring1Outer))
      ..addOval(Rect.fromCircle(center: _center, radius: _ring1Inner));
    canvas.drawPath(ring1, ringPaint);

    final Path ring2 = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: _center, radius: _ring2Outer))
      ..addOval(Rect.fromCircle(center: _center, radius: _ring2Inner));
    canvas.drawPath(ring2, ringPaint);

    canvas.drawCircle(
      _center,
      _discRadius,
      Paint()
        ..color = discColor
        ..style = PaintingStyle.fill,
    );

    // 足迹：translate(506.1, 506) rotate(14°) scale(3.60) translate(-center)。
    final Paint fpPaint = Paint()
      ..color = footprintColor
      ..style = PaintingStyle.fill;
    canvas.save();
    canvas
      ..translate(506.1, 506)
      ..rotate(14 * math.pi / 180)
      ..scale(3.60)
      ..translate(-FootprintGeometry.center.dx, -FootprintGeometry.center.dy);
    FootprintGeometry.paint(canvas, fpPaint);
    canvas.restore();

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant BrandMarkPainter oldDelegate) {
    return oldDelegate.ringColor != ringColor ||
        oldDelegate.discColor != discColor ||
        oldDelegate.footprintColor != footprintColor;
  }
}
