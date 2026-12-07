/// fp2 人类脚印几何真源（用户指定 iconfont 脚印：大趾 + 三趾 + 足弓足底）。
///
/// 原始图形为 1024×1024（用户 2026-12-06 选定，fill #F06048），此处保留原始
/// 1024 坐标逐字不动，只在 [paint] 内统一归一化到 108 局部坐标（视觉高度
/// 80.7），供 `footprint-standalone.svg`、`app-icon-ios.svg`、
/// `app-icon-android-foreground.svg` 与 Android 图标生成脚本
/// `build_android_foonote.py` 共用。各处禁再复制几何字面量（编码规范 §1.1）。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// fp2 人类脚印几何（仅几何，不含颜色与位置变换）。
class FootprintGeometry {
  const FootprintGeometry._();

  /// 视觉中心（归一化到 108 局部坐标后的 bbox 中心），供各处变换链复用。
  static const Offset center = Offset(54, 54);

  /// 原始图形画布尺寸。
  static const double _rawSize = 1024;

  /// 原始图形中心。
  static const Offset _rawCenter = Offset(512, 512);

  /// 归一化后视觉高度（108 局部坐标）；与设计稿候选同高，保证各处缩放口径不变。
  static const double _normalizedHeight = 80.7;

  /// 原始 1024 坐标 → 108 局部坐标的统一缩放。
  static const double _unitScale = _normalizedHeight / _rawSize;

  /// 四趾参数：(趾心 cx, 趾心 cy, 横向半径 rx, 纵向半径 ry, 自转角度°)。
  /// 大趾为最大圆，其余三趾等径；原始坐标 1024 画布。
  static const List<(double, double, double, double, double)> toes = [
    (196.105, 158.906, 158.955, 158.955, 0.0), // 大趾
    (490.140, 79.477, 79.480, 79.480, 0.0), // 第二趾
    (720.571, 99.311, 79.480, 79.480, 0.0), // 第三趾
    (907.329, 202.626, 79.480, 79.480, 0.0), // 小趾
  ];

  /// 在当前 canvas 状态下绘制整只 fp2 脚印（四趾 + 足弓足底）。
  ///
  /// 调用方负责位置/旋转/缩放变换与 [paint] 颜色；本方法内部 save/restore 平衡，
  /// 并把原始 1024 坐标归一化到以 [center] 为中心的 108 局部坐标。
  ///
  /// 参数：[canvas] 已完成定位变换的画布；[paint] 填充画刷。
  /// 返回：void。
  static void paint(Canvas canvas, Paint paint) {
    canvas.save();
    canvas
      ..translate(center.dx, center.dy)
      ..scale(_unitScale)
      ..translate(-_rawCenter.dx, -_rawCenter.dy);
    for (final toe in toes) {
      final (tcx, tcy, rx, ry, selfRot) = toe;
      canvas.save();
      canvas
        ..translate(tcx, tcy)
        ..rotate(selfRot * math.pi / 180);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2),
        paint,
      );
      canvas.restore();
    }
    canvas.drawPath(solePath(), paint);
    canvas.restore();
  }

  /// fp2 足底贝塞尔 path（原始 1024 坐标，已转为绝对 M/C 指令）。
  ///
  /// 返回：[Path] 闭合足底路径。
  static Path solePath() {
    return Path()
      ..moveTo(284.478, 407.255)
      ..cubicTo(284.478, 407.255, 335.137, 267.204, 528.832, 243.366)
      ..cubicTo(528.832, 243.366, 827.849, 222.507, 879.346, 517.320)
      ..cubicTo(904.489, 661.375, 894.013, 973.415, 662.928, 1020.905)
      ..cubicTo(607.147, 1032.360, 445.394, 1018.112, 466.253, 872.103)
      ..cubicTo(473.610, 820.468, 522.034, 736.428, 466.253, 663.518)
      ..cubicTo(427.514, 612.861, 233.820, 597.962, 284.478, 407.255)
      ..close();
  }
}
