// 由 prototype-figma/export-dart-tokens.js 自动生成，请勿手改。
//
// 真源是 prototype-figma/code.js 顶部的八张 Token 表（其中 ELEVATION 与 MOTION
// 为 annotation-only：Figma Variables 没有阴影、时间与缓动类型；其余六张同时是
// Figma Variables 集合 "ZhaoYaZhao Tokens" 的来源），改 Token 请改那里再重跑：
//
//     node prototype-figma/export-dart-tokens.js
//
// 每个常量上方的 /// 注释是它对应的 Figma 变量名，便于设计与实现对同一个名字
// 说话。prototype-figma/probe-token-vars.py 有断言逐项比对本文件与真源表，
// 手改或忘记重跑都会当场变红。
//
// 本文件刻意不 import 'package:flutter/material.dart'：颜色以 int 存
// 0xAARRGGBB，任何 Dart 项目都能直接引用，消费侧自行包 Color()。
//
// 计数：COLOR 29 + FLOAT 18 = 47

/// 语义色板（PRD §1.4.2）。对应 Figma 变量 color/*。
///
/// 用法：`Color(AppColors.primary)`
class AppColors {
  const AppColors._();

  /// color/primary  ·  #0B7C8C
  static const int primary = 0xFF0B7C8C;

  /// color/primary-dark  ·  #075E6B
  static const int primaryDark = 0xFF075E6B;

  /// color/primary-light  ·  #E6F6F8
  static const int primaryLight = 0xFFE6F6F8;

  /// color/primary-tint-1  ·  #D3EEF1
  static const int primaryTint1 = 0xFFD3EEF1;

  /// color/primary-tint-2  ·  #A7DDE3
  static const int primaryTint2 = 0xFFA7DDE3;

  /// color/primary-tint-3  ·  #62BFCC
  static const int primaryTint3 = 0xFF62BFCC;

  /// color/accent  ·  #B4531A
  static const int accent = 0xFFB4531A;

  /// color/success  ·  #22C55E
  static const int success = 0xFF22C55E;

  /// color/warning  ·  #F59E0B
  static const int warning = 0xFFF59E0B;

  /// color/error  ·  #EF4444
  static const int error = 0xFFEF4444;

  /// color/success-text  ·  #15803D
  static const int successText = 0xFF15803D;

  /// color/warning-text  ·  #B45309
  static const int warningText = 0xFFB45309;

  /// color/error-text  ·  #B91C1C
  static const int errorText = 0xFFB91C1C;

  /// color/text-primary  ·  #1F2937
  static const int textPrimary = 0xFF1F2937;

  /// color/text-secondary  ·  #6B7280
  static const int textSecondary = 0xFF6B7280;

  /// color/text-placeholder  ·  #9CA3AF
  static const int textPlaceholder = 0xFF9CA3AF;

  /// color/border  ·  #E5E7EB
  static const int border = 0xFFE5E7EB;

  /// color/background  ·  #F8FAFC
  static const int background = 0xFFF8FAFC;

  /// color/surface  ·  #FFFFFF
  static const int surface = 0xFFFFFFFF;
}

/// 五大分类色（PRD §1.4.3）。对应 Figma 变量 category/*。
///
/// 不带后缀的是原色，只用于 Pin 填充、图例圆点、卡片圆标等**图形**用途；
/// `*Deep` 是深色变体，只用于**承载白色文字的底**（原色白字仅 2.54–4.23:1，
/// 五类全部不过 WCAG AA 4.5:1）。两者不可互换，详见 code.js 里 CATEGORY_DEEP
/// 的注释。
class AppCategoryColors {
  const AppCategoryColors._();

  /// category/cat-work  ·  #3B82F6
  static const int catWork = 0xFF3B82F6;

  /// category/cat-house  ·  #8B5CF6
  static const int catHouse = 0xFF8B5CF6;

  /// category/cat-vehicle  ·  #F97316
  static const int catVehicle = 0xFFF97316;

  /// category/cat-life  ·  #10B981
  static const int catLife = 0xFF10B981;

  /// category/cat-service  ·  #EC4899
  static const int catService = 0xFFEC4899;

  /// category/cat-work-deep  ·  #326FD1
  static const int catWorkDeep = 0xFF326FD1;

  /// category/cat-house-deep  ·  #8055E2
  static const int catHouseDeep = 0xFF8055E2;

  /// category/cat-vehicle-deep  ·  #B85510
  static const int catVehicleDeep = 0xFFB85510;

  /// category/cat-life-deep  ·  #0B825A
  static const int catLifeDeep = 0xFF0B825A;

  /// category/cat-service-deep  ·  #C63C81
  static const int catServiceDeep = 0xFFC63C81;
}

/// 一档字阶的三个属性。
///
/// weight 保留 PRD 原词（Bold / SemiBold / Regular / Medium），不预先映射成
/// FontWeight 数值 —— 具体选参由实现侧决定。
class AppTextStyleToken {
  const AppTextStyleToken({
    required this.size,
    required this.weight,
    required this.lineHeight,
  });

  /// 字号，单位逻辑像素
  final double size;

  /// 字重原词
  final String weight;

  /// 行高倍数
  final double lineHeight;

  /// 行高的像素值。
  ///
  /// 刻意只提供派生 getter 而不存字段：行高是「字号 × 倍数」的派生值，
  /// 单独存一份就是第二份副本，改了字号却忘改行高会静默不一致
  /// （同 code.js 里「行高不入 Variables」的理由）。
  double get lineHeightPx => size * lineHeight;
}

/// 字阶（PRD §1.4.4）。size 对应 Figma 变量 size/*；行高未入变量，为派生值。
class AppTypeScale {
  const AppTypeScale._();

  /// size/display  ·  28px / Bold / ×1.4286
  static const AppTextStyleToken display = AppTextStyleToken(
    size: 28,
    weight: 'Bold',
    lineHeight: 1.4286,
  );

  /// size/h1  ·  22px / Bold / ×1.4545
  static const AppTextStyleToken h1 = AppTextStyleToken(
    size: 22,
    weight: 'Bold',
    lineHeight: 1.4545,
  );

  /// size/h2  ·  17px / SemiBold / ×1.4118
  static const AppTextStyleToken h2 = AppTextStyleToken(
    size: 17,
    weight: 'SemiBold',
    lineHeight: 1.4118,
  );

  /// size/h3  ·  15px / SemiBold / ×1.6
  static const AppTextStyleToken h3 = AppTextStyleToken(
    size: 15,
    weight: 'SemiBold',
    lineHeight: 1.6,
  );

  /// size/body  ·  13px / Regular / ×1.5385
  static const AppTextStyleToken body = AppTextStyleToken(
    size: 13,
    weight: 'Regular',
    lineHeight: 1.5385,
  );

  /// size/small  ·  12px / Regular / ×1.6667
  static const AppTextStyleToken small = AppTextStyleToken(
    size: 12,
    weight: 'Regular',
    lineHeight: 1.6667,
  );

  /// size/caption  ·  11px / Medium / ×1.4545
  static const AppTextStyleToken caption = AppTextStyleToken(
    size: 11,
    weight: 'Medium',
    lineHeight: 1.4545,
  );
}

/// 间距阶（PRD §1.4.5）。对应 Figma 变量 spacing/*。
class AppSpacing {
  const AppSpacing._();

  /// spacing/xs
  static const double xs = 4;

  /// spacing/sm
  static const double sm = 8;

  /// spacing/md
  static const double md = 12;

  /// spacing/lg
  static const double lg = 16;

  /// spacing/xl
  static const double xl = 24;

  /// spacing/xxl
  static const double xxl = 32;
}

/// 圆角阶（PRD §1.4.5）。对应 Figma 变量 radius/*。
///
/// 类名不叫 Radius：Flutter 已有 `dart:ui` 的 Radius，同名会在消费侧撞车。
class AppRadius {
  const AppRadius._();

  /// radius/sm
  static const double sm = 4;

  /// radius/md
  static const double md = 8;

  /// radius/lg
  static const double lg = 12;

  /// radius/xl
  static const double xl = 16;

  /// radius/full
  static const double full = 999;
}

/// 一档光影的五个参数。
///
/// 刻意不 import Flutter：消费侧自行组 `BoxShadow`（用法见 [AppElevation]）。
class AppElevationToken {
  const AppElevationToken({
    required this.dx,
    required this.dy,
    required this.blur,
    required this.argb,
    required this.opacity,
  });

  /// 水平偏移，逻辑像素
  final double dx;

  /// 垂直偏移，逻辑像素
  final double dy;

  /// 模糊半径，逻辑像素
  final double blur;

  /// 阴影色（环境冷灰，0xAARRGGBB；不用纯黑，纯黑压浅灰底会发脏）
  final int argb;

  /// 阴影不透明度（0–1）
  final double opacity;
}

/// 光影两档（PRD §1.4.7 卡片 / §6.7 浮层）。annotation-only Token：
/// Figma 变量没有阴影类型，故只有本表与规范文档承载。
///
/// 用法：`BoxShadow(
///   color: Color(AppElevation.card.argb).withValues(alpha: AppElevation.card.opacity),
///   offset: Offset(AppElevation.card.dx, AppElevation.card.dy),
///   blurRadius: AppElevation.card.blur,
/// )`
class AppElevation {
  const AppElevation._();

  /// elevation/card  ·  0 2 8 rgba(31,41,55,0.04)
  static const AppElevationToken card = AppElevationToken(
    dx: 0,
    dy: 2,
    blur: 8,
    argb: 0xFF1F2937,
    opacity: 0.04,
  );

  /// elevation/float  ·  0 2 8 rgba(31,41,55,0.12)
  static const AppElevationToken float = AppElevationToken(
    dx: 0,
    dy: 2,
    blur: 8,
    argb: 0xFF1F2937,
    opacity: 0.12,
  );
}

/// 动效时长（ms，PRD §1.4.8 / §6.8）。annotation-only Token：Figma Variables
/// 没有时间类型，真源是 code.js 的 MOTION 表，本类只做单向出口。
///
/// 用法：`Duration(milliseconds: AppMotionDuration.page)`
class AppMotionDuration {
  const AppMotionDuration._();

  /// motion/page  ·  260ms
  static const int page = 260;

  /// motion/sheet  ·  240ms
  static const int sheet = 240;

  /// motion/mask  ·  180ms
  static const int mask = 180;

  /// motion/press  ·  80ms
  static const int press = 80;

  /// motion/fade  ·  180ms
  static const int fade = 180;

  /// motion/layer  ·  200ms
  static const int layer = 200;
}

/// 动效缓动原词（PRD §1.4.8）。刻意只导出 `ease-out` / `spring` 这类原词，
/// 不落成 Curve 参数 —— 映射由手写的 lib/app_motion.dart 负责。
class AppMotionEase {
  const AppMotionEase._();

  /// motion/page  ·  ease-out
  static const String page = 'ease-out';

  /// motion/sheet  ·  spring
  static const String sheet = 'spring';

  /// motion/mask  ·  ease-out
  static const String mask = 'ease-out';

  /// motion/press  ·  ease-out
  static const String press = 'ease-out';

  /// motion/fade  ·  ease-out
  static const String fade = 'ease-out';

  /// motion/layer  ·  ease-out
  static const String layer = 'ease-out';
}
