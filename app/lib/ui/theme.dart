import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;

/// iOS 风格设计系统：克制的黑白灰 + 单个强调色，8pt 网格，大圆角卡片。
class AppColors {
  // 背景与表面
  static const bg = Color(0xFFF2F2F7); // iOS systemGroupedBackground
  static const surface = Color(0xFFFFFFFF);
  static const surface2 = Color(0xFFF7F7FA);
  static const fill = Color(0xFFE9E9EE); // 输入框 / 胶囊填充
  static const separator = Color(0xFFE3E3E8);

  // 文字
  static const label = Color(0xFF1C1C1E);
  static const secondary = Color(0xFF6C6C70);
  static const tertiary = Color(0xFFA1A1A6);
  static const onAccent = Color(0xFFFFFFFF);

  // 强调色（iOS 蓝）与语义色
  static const accent = Color(0xFF007AFF);
  static const green = Color(0xFF34C759);
  static const orange = Color(0xFFFF9500);
  static const red = Color(0xFFFF3B30);
  static const teal = Color(0xFF30B0C7);
  static const indigo = Color(0xFF5856D6);
  static const blueGrey = Color(0xFF5E6C84);

  // 车辆主题色（超音速绿）
  static const carGreen = Color(0xFF1F4A3D);
  static const carGreenLight = Color(0xFF2F6B58);

  static const bgDark = Color(0xFF0E0F12);
  static const surfaceDark = Color(0xFF1A1B20);
}

class AppText {
  static const largeTitle = TextStyle(
      fontSize: 30, fontWeight: FontWeight.w700, color: AppColors.label, letterSpacing: -0.4, height: 1.15);
  static const title = TextStyle(
      fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.label, letterSpacing: -0.2, height: 1.2);
  static const headline = TextStyle(
      fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.label, height: 1.25);
  static const body = TextStyle(
      fontSize: 15, fontWeight: FontWeight.w400, color: AppColors.label, height: 1.35);
  static const sub = TextStyle(
      fontSize: 13, fontWeight: FontWeight.w400, color: AppColors.secondary, height: 1.3);
  static const caption = TextStyle(
      fontSize: 11, fontWeight: FontWeight.w500, color: AppColors.tertiary, height: 1.3);
  static const numLarge = TextStyle(
      fontSize: 34, fontWeight: FontWeight.w700, color: AppColors.label, letterSpacing: -0.8, height: 1.0);
  static const num = TextStyle(
      fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.label, letterSpacing: -0.3, height: 1.0);
}

class AppRadius {
  static const card = 20.0;
  static const inner = 14.0;
  static const chip = 10.0;
  static const pill = 999.0;
}

class AppSpacing {
  static const page = 16.0;
  static const gap = 12.0;
  static const tight = 8.0;
}

/// 页面级浅色主题
ThemeData buildAppTheme() {
  final base = ThemeData.light(useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.bg,
    colorScheme: const ColorScheme.light(
      primary: AppColors.accent,
      secondary: AppColors.green,
      surface: AppColors.surface,
      error: AppColors.red,
      onPrimary: AppColors.onAccent,
      onSurface: AppColors.label,
    ),
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: true,
      titleTextStyle: TextStyle(
          fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.label, letterSpacing: -0.1),
      iconTheme: IconThemeData(color: AppColors.label, size: 22),
      systemOverlayStyle: SystemUiOverlayStyle.dark,
    ),
    dividerTheme: const DividerThemeData(color: AppColors.separator, thickness: 0.6, space: 0.6),
    textSelectionTheme:
        const TextSelectionThemeData(cursorColor: AppColors.accent, selectionColor: Color(0x33007AFF)),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xFF1C1C1E),
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w500),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      elevation: 0,
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      titleTextStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.label),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.bg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: CupertinoPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    }),
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
}

/// 白色圆角卡片（可带标题与右侧操作）
class IosCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color color;
  final double radius;

  const IosCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.color = AppColors.surface,
    this.radius = AppRadius.card,
  });

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    return Material(
      color: color,
      borderRadius: r,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: r,
        splashColor: AppColors.label.withValues(alpha: .04),
        highlightColor: AppColors.label.withValues(alpha: .03),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// 卡片区块标题（字号小、字重中、系统灰）
class SectionHeader extends StatelessWidget {
  final String title;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  const SectionHeader(this.title, {super.key, this.trailing, this.padding = const EdgeInsets.fromLTRB(4, 0, 4, 8)});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(children: [
        Expanded(
          child: Text(title,
              style: const TextStyle(
                  fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.label, letterSpacing: -0.1)),
        ),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

/// 胶囊状态标签
class StatusPill extends StatelessWidget {
  final String text;
  final Color color;
  final IconData? icon;
  final bool filled;
  final bool small;
  const StatusPill(this.text,
      {super.key, required this.color, this.icon, this.filled = false, this.small = false});

  @override
  Widget build(BuildContext context) {
    final fg = filled ? Colors.white : color;
    final bg = filled ? color : color.withValues(alpha: .12);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: small ? 8 : 10, vertical: small ? 4 : 5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadius.pill)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, size: small ? 12 : 13, color: fg),
          const SizedBox(width: 4),
        ],
        Text(text, style: TextStyle(color: fg, fontSize: small ? 11 : 12, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

/// 圆形图标按钮（iOS 风格的浅色底圆钮）
class CircleIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final Color? background;
  final Color? iconColor;
  final double iconSize;
  final bool glass;

  const CircleIconButton(
      {super.key,
      required this.icon,
      this.onTap,
      this.size = 38,
      this.background,
      this.iconColor,
      this.iconSize = 18,
      this.glass = false});

  @override
  Widget build(BuildContext context) {
    final child = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(size / 2),
      child: SizedBox(
        width: size,
        height: size,
        child: Icon(icon, size: iconSize, color: iconColor ?? AppColors.label),
      ),
    );
    if (glass) {
      return Glass(circle: true, blur: 16, opacity: .55, shadow: BoxShadow(color: Colors.black.withValues(alpha: .07), blurRadius: 12, offset: const Offset(0, 3)), child: child);
    }
    return Material(
      color: background ?? AppColors.surface,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// 主按钮（大圆角、iOS 蓝、48 高）
class PrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color color;
  final Color fg;
  final bool loading;
  final double height;
  const PrimaryButton(this.label,
      {super.key,
      this.onPressed,
      this.icon,
      this.color = AppColors.accent,
      this.fg = Colors.white,
      this.loading = false,
      this.height = 50});

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null || loading;
    return Material(
      color: disabled ? color.withValues(alpha: .35) : color,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: disabled ? null : onPressed,
        child: SizedBox(
          height: height,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (loading)
              SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg))
            else if (icon != null) ...[
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 6),
            ],
            if (loading) const SizedBox(width: 10),
            Text(label, style: TextStyle(color: fg, fontSize: 16, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}

/// 次级按钮（浅灰底，胶囊形）
class SecondaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color fg;
  final double height;
  const SecondaryButton(this.label,
      {super.key, this.onPressed, this.icon, this.fg = AppColors.label, this.height = 48});

  @override
  Widget build(BuildContext context) {
    final compact = height < 44;
    return Material(
      color: AppColors.fill,
      borderRadius: BorderRadius.circular(compact ? 999 : 16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 8),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[Icon(icon, size: compact ? 13 : 17, color: fg), const SizedBox(width: 5)],
              Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: onPressed == null ? fg.withValues(alpha: .4) : fg,
                        fontSize: compact ? 13 : 15,
                        fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// 数据小格：左对齐，标签 + 大数值 + 单位/说明
class StatTile extends StatelessWidget {
  final String label;
  final String value;
  final String? unit;
  final String? note;
  final Color? valueColor;
  final IconData? icon;
  const StatTile(
      {super.key,
      required this.label,
      required this.value,
      this.unit,
      this.note,
      this.valueColor,
      this.icon});

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        if (icon != null) ...[
          Icon(icon, size: 13, color: AppColors.tertiary),
          const SizedBox(width: 4),
        ],
        Expanded(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppColors.secondary))),
      ]),
      const SizedBox(height: 6),
      RichText(
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        text: TextSpan(children: [
          TextSpan(
              text: value,
              style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: valueColor ?? AppColors.label,
                  letterSpacing: -0.4,
                  height: 1.1,
                  fontFeatures: const [FontFeature.tabularFigures()])),
          if (unit != null)
            TextSpan(
                text: ' $unit',
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w500, color: AppColors.tertiary, height: 1.1)),
        ]),
      ),
      if (note != null && note!.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(note!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: AppColors.tertiary, height: 1.2)),
        ),
    ]);
  }
}

/// iOS 设置风格列表行：图标 + 标题 + 右侧值/箭头
class SettingRow extends StatelessWidget {
  final IconData icon;
  final Color iconBg;
  final String title;
  final String? value;
  final Color? valueColor;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool showDivider;
  const SettingRow(
      {super.key,
      required this.icon,
      required this.title,
      this.iconBg = AppColors.accent,
      this.value,
      this.valueColor,
      this.onTap,
      this.trailing,
      this.showDivider = true});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(color: iconBg, borderRadius: BorderRadius.circular(8)),
            child: Icon(icon, size: 17, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(
              child: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: AppColors.label))),
          if (value != null)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(value!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, color: valueColor ?? AppColors.secondary)),
            ),
          if (trailing != null) trailing!,
        ]),
      ),
    );
  }
}

/// 自定义「无回弹」横向滚动条（隐藏默认滚动条）
class NoGlowScrollBehavior extends MaterialScrollBehavior {
  const NoGlowScrollBehavior();
  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;
  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;
}

/// 格式化小工具
String two(int n) => n.toString().padLeft(2, '0');
String fmtDateTime(DateTime? t) {
  if (t == null) return '—';
  final now = DateTime.now();
  final sameDay = t.year == now.year && t.month == now.month && t.day == now.day;
  final hm = '${two(t.hour)}:${two(t.minute)}';
  if (sameDay) return '今天 $hm';
  return '${t.month}月${t.day}日 $hm';
}

String fmtAgo(DateTime? t) {
  if (t == null) return '';
  final diff = DateTime.now().difference(t);
  if (diff.inSeconds < 50) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
  if (diff.inHours < 24) return '${diff.inHours} 小时前';
  return '${diff.inDays} 天前';
}

/// 毛玻璃容器：BackdropFilter 模糊 + 半透明白 + 顶部高光描边 + 柔和阴影。
/// 用于需要“浮在内容上”的按钮/胶囊（车辆页快捷控车等）。
class Glass extends StatelessWidget {
  final Widget child;
  final double blur; // 模糊强度 σ
  final double opacity; // 白色一层透明度
  final BorderRadius? borderRadius; // 圆角；null 时用 StadiumBorder
  final bool circle;
  final Color? tint; // 语义色（激活态）
  final double tintAlpha; // 激活时语义色叠层透明度
  final double borderAlpha;
  final BoxShadow? shadow;
  const Glass({
    super.key,
    required this.child,
    this.blur = 18,
    this.opacity = .55,
    this.borderRadius,
    this.circle = false,
    this.tint,
    this.tintAlpha = 0,
    this.borderAlpha = .85,
    this.shadow,
  });

  @override
  Widget build(BuildContext context) {
    final tintColor = (tint != null && tintAlpha > 0) ? tint!.withValues(alpha: tintAlpha) : const Color(0x00FFFFFF);
    final r = borderRadius ?? BorderRadius.circular(999);
    Widget content = Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: opacity),
        gradient: tint != null && tintAlpha > 0
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [tintColor.withValues(alpha: tintAlpha + .06), tintColor.withValues(alpha: tintAlpha * .55)],
              )
            : null,
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circle ? null : r,
        border: Border.all(
          color: Colors.white.withValues(alpha: borderAlpha),
          width: 1.0,
        ),
        boxShadow: [
          shadow ??
              BoxShadow(color: Colors.black.withValues(alpha: .06), blurRadius: 14, offset: const Offset(0, 4)),
        ],
      ),
      child: child,
    );
    Widget blurred = ClipRRect(
      borderRadius: circle ? BorderRadius.circular(999) : r,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: content,
      ),
    );
    if (circle) {
      blurred = ClipOval(child: blurred);
    }
    return blurred;
  }
}
