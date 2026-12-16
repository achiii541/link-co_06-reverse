import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';

import '../data/car_status.dart';
import 'theme.dart';

/// 静态主视角车图（官方渲染 3/4 视角，透明底；车模 GLB 到位后在此替换为模型组件）。
class HeroCarView extends StatelessWidget {
  final double height;
  const HeroCarView({super.key, this.height = 200});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: Image.asset(
        'assets/car/hero_car.png',
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}

/// 俯视车辆状态图：按真实车况叠加已开启的车门 / 后备箱 / 引擎盖。
class TopCarView extends StatelessWidget {
  final CarStatus st;
  final double height;
  const TopCarView({super.key, required this.st, this.height = 232});

  @override
  Widget build(BuildContext context) {
    final w = height * 480 / 840;
    Widget overlay(String asset, bool on) => Positioned.fill(
          child: AnimatedOpacity(
            opacity: on ? 1 : 0,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOut,
            child: Image.asset(asset, fit: BoxFit.contain, gaplessPlayback: true),
          ),
        );

    return SizedBox(
      width: w,
      height: height,
      child: Stack(fit: StackFit.expand, children: [
        Image.asset('assets/car/06_green_top_body_com.png', fit: BoxFit.contain),
        overlay('assets/car/06_green_top_door_01_open.png', st.doorOpen[0]),
        overlay('assets/car/06_green_top_door_02_open.png', st.doorOpen[1]),
        overlay('assets/car/06_green_top_door_03_open.png', st.doorOpen[2]),
        overlay('assets/car/06_green_top_door_04_open.png', st.doorOpen[3]),
        overlay('assets/car/06_green_top_hbx_open.png', st.trunkOpen),
        overlay('assets/car/06_green_top_yqg_open.png', st.hoodOpen),
      ]),
    );
  }
}

/// 车控方形按钮（iOS 风格轻量磁贴）。
class ControlTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? sub;
  final Color tint;
  final bool active;
  final VoidCallback? onTap;

  const ControlTile({
    super.key,
    required this.icon,
    required this.label,
    this.sub,
    required this.tint,
    this.active = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    final bg = active ? tint.withValues(alpha: .12) : AppColors.surface;
    final iconBg = active ? tint : tint.withValues(alpha: .12);
    final iconColor = active ? Colors.white : tint;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      child: InkWell(
        onTap: onTap,
        splashColor: tint.withValues(alpha: .08),
        highlightColor: tint.withValues(alpha: .05),
        child: Opacity(
          opacity: disabled ? .45 : 1,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 14, 6, 11),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: iconBg, shape: BoxShape.circle),
                child: Icon(icon, size: 20, color: iconColor),
              ),
              const SizedBox(height: 8),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: active ? tint : AppColors.label,
                      height: 1.1)),
              if (sub != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(sub!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10, color: active ? tint : AppColors.tertiary)),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// 圆环进度（油量 / 电量等百分比展示）。
class RingProgress extends StatelessWidget {
  final double value; // 0..1
  final double size;
  final double stroke;
  final Color color;
  final Widget? child;
  const RingProgress({
    super.key,
    required this.value,
    this.size = 64,
    this.stroke = 6,
    this.color = AppColors.green,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _RingPainter(value.clamp(0.0, 1.0), color, stroke),
        child: Center(child: child),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double value;
  final Color color;
  final double stroke;
  _RingPainter(this.value, this.color, this.stroke);

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = (size.shortestSide - stroke) / 2;
    final bg = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = color.withValues(alpha: .14);
    final fg = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawCircle(c, r, bg);
    if (value > 0) {
      canvas.drawArc(Rect.fromCircle(center: c, radius: r), -1.5708, 6.28318 * value, false, fg);
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.value != value || old.color != color || old.stroke != stroke;
}

/// iOS 风格确认弹窗（居中卡片，危险操作红色确认）。
Future<bool?> showIosConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String cancel = '取消',
  String confirm = '确定',
  bool destructive = false,
}) {
  return showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .28),
    builder: (ctx) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 40),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFFF7F7FA),
          borderRadius: BorderRadius.circular(24),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.label)),
              const SizedBox(height: 6),
              Text(message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13.5, color: AppColors.secondary, height: 1.4)),
            ]),
          ),
          Container(height: 0.6, color: AppColors.separator),
          SizedBox(
            height: 48,
            child: Row(children: [
              Expanded(
                child: InkWell(
                  onTap: () => Navigator.of(ctx).pop(false),
                  child: Center(
                    child: Text(cancel,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.accent)),
                  ),
                ),
              ),
              Container(width: 0.6, color: AppColors.separator),
              Expanded(
                child: InkWell(
                  onTap: () => Navigator.of(ctx).pop(true),
                  child: Center(
                    child: Text(confirm,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: destructive ? AppColors.red : AppColors.accent)),
                  ),
                ),
              ),
            ]),
          ),
        ]),
      ),
    ),
  );
}

/// 空/错误提示条
class NoticeBanner extends StatelessWidget {
  final String message;
  final IconData icon;
  final Color color;
  final List<Widget> actions;
  const NoticeBanner({
    super.key,
    required this.message,
    this.icon = CupertinoIcons.exclamationmark_triangle_fill,
    this.color = AppColors.orange,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: .22), width: 0.8),
      ),
      child: Row(children: [
        Icon(icon, size: 17, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(message,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, color: AppColors.label, height: 1.35)),
        ),
        ...actions,
      ]),
    );
  }
}
