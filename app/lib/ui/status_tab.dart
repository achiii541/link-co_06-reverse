import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoSliverRefreshControl;
import 'package:flutter/material.dart';

import '../core/geo.dart';
import '../data/car_status.dart';
import 'car_widgets.dart' show NoticeBanner;
import 'map_page.dart';
import 'theme.dart';

/// 车况页：以大号仪表 + 环形进度 + 动效直观呈现，弱化「小卡片堆文字」。
class StatusTab extends StatelessWidget {
  final CarStatus? st;
  final bool loading;
  final String? error;
  final Future<void> Function() onRefresh;

  const StatusTab({
    super.key,
    required this.st,
    required this.loading,
    required this.error,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final s = st;
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      slivers: [
        CupertinoSliverRefreshControl(onRefresh: onRefresh),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 30),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                const Expanded(
                  child: Text('车况',
                      style: TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                          color: AppColors.label,
                          letterSpacing: -0.8,
                          height: 1.05)),
                ),
                if (s?.updatedAt != null)
                  Text('更新于 ${fmtAgo(s!.updatedAt)}', style: AppText.caption.copyWith(color: AppColors.tertiary)),
              ]),
              const SizedBox(height: 16),
              if (error != null) ...[
                NoticeBanner(message: error!, color: AppColors.orange),
                const SizedBox(height: 12),
              ],
              if (s == null)
                IosCard(
                  padding: const EdgeInsets.symmetric(vertical: 48),
                  child: Center(
                    child: loading
                        ? const CircularProgressIndicator(color: AppColors.accent)
                        : Text('暂无车况数据，下拉刷新', style: AppText.sub),
                  ),
                )
              else ...[
                _Reveal(index: 0, child: _energyHero(s)),
                const SizedBox(height: 14),
                _Reveal(index: 1, child: _DriveStrip(s)),
                const SizedBox(height: 14),
                _Reveal(index: 2, child: _ClimatePanel(s)),
                const SizedBox(height: 14),
                _Reveal(index: 3, child: _TyrePanel(s)),
                const SizedBox(height: 14),
                _Reveal(index: 4, child: _HealthPanel(s)),
                const SizedBox(height: 14),
                _Reveal(index: 5, child: _PositionBlock(st: s)),
              ],
            ]),
          ),
        ),
      ],
    );
  }

  // ==================== 能源主视觉：环形油量 + 续航仪表 ====================
  Widget _energyHero(CarStatus s) {
    final low = s.fuelPct < 15;
    final warn = s.fuelPct < 30;
    final mainColor = low ? AppColors.red : (warn ? AppColors.orange : AppColors.green);
    final rangeColor = s.distanceToEmpty < 50 ? AppColors.orange : AppColors.label;
    return IosCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      child: Column(children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          _AnimatedRing(
            value: s.fuelPct / 100,
            color: mainColor,
            size: 118,
            stroke: 11,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TweenCount(
                  value: s.fuelPct,
                  format: (v) => '${v.toStringAsFixed(0)}%',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: mainColor, height: 1.0)),
              const SizedBox(height: 2),
              const Text('油量', style: TextStyle(fontSize: 10.5, color: AppColors.tertiary)),
            ]),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('预计续航',
                  style: TextStyle(fontSize: 12, color: AppColors.secondary, fontWeight: FontWeight.w500)),
              const SizedBox(height: 2),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                TweenCount(
                    value: s.distanceToEmpty.toDouble(),
                    format: (v) => v.toStringAsFixed(0),
                    style: TextStyle(
                        fontSize: 40,
                        fontWeight: FontWeight.w800,
                        color: rangeColor,
                        letterSpacing: -1.2,
                        height: 1.0,
                        fontFeatures: const [FontFeature.tabularFigures()])),
                const Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 5),
                  child:
                      Text('km', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.tertiary)),
                ),
              ]),
              const SizedBox(height: 10),
              _AnimBar(s.fuelPct / 100, mainColor),
              const SizedBox(height: 6),
              Text('燃油余量 ${s.fuelLevel.toStringAsFixed(1)} L / 51 L',
                  style: const TextStyle(fontSize: 11.5, color: AppColors.secondary, fontWeight: FontWeight.w500)),
            ]),
          ),
        ]),
        const SizedBox(height: 14),
        Container(height: 0.6, color: AppColors.separator),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: _MiniMetric('平均油耗', s.avgFuelConsumption.toStringAsFixed(1), 'L/100km')),
          Expanded(child: _MiniMetric('小计里程', s.tripMeter1.toStringAsFixed(1), 'km')),
          Expanded(child: _MiniMetric('总里程', s.odometer.toStringAsFixed(0), 'km')),
        ]),
      ]),
    );
  }
}

/// 数字动画：首次构建从 0 滚动到目标值（科技感计数），之后数值变化从旧值滚动。
class TweenCount extends StatelessWidget {
  final double value;
  final String Function(double) format;
  final TextStyle style;
  final Duration duration;
  final double begin;
  const TweenCount({
    super.key,
    required this.value,
    required this.format,
    required this.style,
    this.duration = const Duration(milliseconds: 900),
    this.begin = 0,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: begin, end: value),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => Text(format(v), style: style, maxLines: 1, softWrap: false),
    );
  }
}

/// 动态进度条（入场从 0 生长 + 渐变填充 + 循环流光扫过）。
class _AnimBar extends StatefulWidget {
  final double value;
  final Color color;
  const _AnimBar(this.value, this.color);

  @override
  State<_AnimBar> createState() => _AnimBarState();
}

class _AnimBarState extends State<_AnimBar> with SingleTickerProviderStateMixin {
  late final AnimationController _shimmer;

  @override
  void initState() {
    super.initState();
    _shimmer = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();
  }

  @override
  void dispose() {
    _shimmer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: widget.value.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => SizedBox(
        height: 6,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: Stack(children: [
            Container(height: 6, width: double.infinity, color: AppColors.fill),
            FractionallySizedBox(
              widthFactor: v,
              child: Container(
                height: 6,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(99),
                  gradient: LinearGradient(colors: [
                    color.withValues(alpha: .70),
                    color,
                  ]),
                ),
                child: AnimatedBuilder(
                  animation: _shimmer,
                  builder: (context, _) {
                    final t = _shimmer.value * 2 - 1; // -1 .. 1
                    return ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment(t - 0.6, 0),
                            end: Alignment(t + 0.6, 0),
                            colors: const [
                              Color(0x00FFFFFF),
                              Color(0x66FFFFFF),
                              Color(0x00FFFFFF),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// 环形进度（入场从 0 生长 + 发光渐变弧 + 刻度 + 端点光点）。
class _AnimatedRing extends StatefulWidget {
  final double value;
  final Color color;
  final double size;
  final double stroke;
  final Widget? child;
  const _AnimatedRing({
    required this.value,
    required this.color,
    this.size = 110,
    this.stroke = 10,
    this.child,
  });

  @override
  State<_AnimatedRing> createState() => _AnimatedRingState();
}

class _AnimatedRingState extends State<_AnimatedRing> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: widget.value.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 1100),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => AnimatedBuilder(
        animation: _pulse,
        builder: (context, _) => SizedBox(
          width: widget.size,
          height: widget.size,
          child: CustomPaint(
            painter: _Ring2Painter(v, widget.color, widget.stroke, _pulse.value),
            child: Center(child: widget.child),
          ),
        ),
      ),
    );
  }
}

class _Ring2Painter extends CustomPainter {
  final double value;
  final Color color;
  final double stroke;
  final double pulse; // 0..1
  _Ring2Painter(this.value, this.color, this.stroke, this.pulse);

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = (size.shortestSide - stroke) / 2;
    // 细刻度环（科技感）
    final tick = Paint()
      ..color = color.withValues(alpha: .22)
      ..strokeWidth = 1.2;
    for (var i = 0; i < 60; i++) {
      final a = math.pi * 2 * i / 60;
      final p1 = c + Offset(math.cos(a), math.sin(a)) * (r + stroke * 0.75);
      final p2 = c + Offset(math.cos(a), math.sin(a)) * (r + stroke * 0.75 + 3.2);
      canvas.drawLine(p1, p2, tick);
    }
    // 底环
    final bg = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = color.withValues(alpha: .12);
    canvas.drawCircle(c, r, bg);
    if (value <= 0) return;
    // 发光外圈（柔和光晕）
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke * 1.9
      ..strokeCap = StrokeCap.round
      ..color = color.withValues(alpha: .16 + .10 * pulse)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    canvas.drawArc(Rect.fromCircle(center: c, radius: r), -math.pi / 2, math.pi * 2 * value, false, glow);
    // 渐变主弧
    final fg = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        colors: [color.withValues(alpha: .35), color],
        stops: const [0.0, 1.0],
        transform: const GradientRotation(-math.pi / 2),
      ).createShader(Rect.fromCircle(center: c, radius: r));
    canvas.drawArc(Rect.fromCircle(center: c, radius: r), -math.pi / 2, math.pi * 2 * value, false, fg);
    // 端点光点（带呼吸）
    final a = -math.pi / 2 + math.pi * 2 * value;
    final end = c + Offset(math.cos(a), math.sin(a)) * r;
    canvas.drawCircle(end, stroke * (0.55 + 0.18 * pulse), Paint()..color = Colors.white);
    canvas.drawCircle(end, stroke * 0.34, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _Ring2Painter old) =>
      old.value != value || old.color != color || old.stroke != stroke || old.pulse != pulse;
}

/// 入场动画包装：上浮 + 淡入 + 轻微缩放，index 用于错峰（越靠后越晚出现）。
class _Reveal extends StatefulWidget {
  final Widget child;
  final int index;
  const _Reveal({required this.child, this.index = 0});

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  late final CurvedAnimation _curved;
  late final Animation<Offset> _slide;
  late final Animation<double> _scale;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
    _curved = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
    _slide = Tween(begin: const Offset(0, .10), end: Offset.zero).animate(_curved);
    _scale = Tween(begin: .96, end: 1.0).animate(_curved);
    _timer = Timer(Duration(milliseconds: 55 * widget.index), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _curved.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _curved,
      child: SlideTransition(
        position: _slide,
        child: ScaleTransition(scale: _scale, child: widget.child),
      ),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  final String label;
  final String value;
  final String unit;
  const _MiniMetric(this.label, this.value, this.unit);

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 11, color: AppColors.secondary, fontWeight: FontWeight.w500)),
      const SizedBox(height: 3),
      RichText(
        maxLines: 1,
        text: TextSpan(children: [
          TextSpan(
              text: value,
              style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.label,
                  fontFeatures: [FontFeature.tabularFigures()])),
          TextSpan(
              text: ' $unit', style: const TextStyle(fontSize: 10, color: AppColors.tertiary, fontWeight: FontWeight.w500)),
        ]),
      ),
    ]);
  }
}

// ==================== 行驶数据：横向速度表盘 + 状态列表 ====================
class _DriveStrip extends StatelessWidget {
  final CarStatus s;
  const _DriveStrip(this.s);

  @override
  Widget build(BuildContext context) {
    final voltColor = s.voltage < 11.8
        ? AppColors.red
        : (s.voltage < 12.4 ? AppColors.orange : AppColors.green);
    return IosCard(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(children: [
        Row(children: [
          _SpeedDial(speed: s.speed),
          const SizedBox(width: 18),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _rowIcon(CupertinoIcons.power, '发动机', s.engineRunning ? '运转中' : '熄火',
                  color: s.engineRunning ? AppColors.green : AppColors.secondary),
              const SizedBox(height: 10),
              _rowIcon(CupertinoIcons.hand_raised_fill, '电子手刹', s.epbOn ? '已拉起' : '已释放'),
              const SizedBox(height: 10),
              _rowIcon(CupertinoIcons.bolt_fill, '电瓶电压', '${s.voltage.toStringAsFixed(1)} V', color: voltColor),
            ]),
          ),
        ]),
        const SizedBox(height: 14),
        Container(height: 0.6, color: AppColors.separator),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: _MiniMetric('平均车速', s.avgSpeed.toStringAsFixed(0), 'km/h')),
          Expanded(child: _MiniMetric('总里程', s.odometer.toStringAsFixed(0), 'km')),
          Expanded(child: _MiniMetric('小计2', s.tripMeter2.toStringAsFixed(1), 'km')),
        ]),
      ]),
    );
  }

  Widget _rowIcon(IconData icon, String label, String value, {Color? color}) => Row(children: [
        Icon(icon, size: 14, color: color ?? AppColors.tertiary),
        const SizedBox(width: 7),
        Expanded(child: Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.secondary))),
        Text(value, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: color ?? AppColors.label)),
      ]);
}

/// 速度表盘（半圆刻度 + 指针扫动 + 发光脉冲）。
class _SpeedDial extends StatefulWidget {
  final double speed;
  const _SpeedDial({required this.speed});

  @override
  State<_SpeedDial> createState() => _SpeedDialState();
}

class _SpeedDialState extends State<_SpeedDial> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1700))..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 128,
      height: 112,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0.0, end: widget.speed.clamp(0, 180).toDouble()),
        duration: const Duration(milliseconds: 1000),
        curve: Curves.easeOutCubic,
        builder: (context, v, _) => AnimatedBuilder(
          animation: _pulse,
          builder: (context, _) => Stack(children: [
            Positioned.fill(child: CustomPaint(painter: _SpeedDialPainter(v, _pulse.value))),
            Positioned(
              left: 0,
              right: 0,
              top: 52,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(v.toStringAsFixed(0),
                    style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: AppColors.label,
                        letterSpacing: -0.8,
                        height: 1.0,
                        fontFeatures: [FontFeature.tabularFigures()])),
                const SizedBox(height: 2),
                const Text('km/h', style: TextStyle(fontSize: 10, color: AppColors.tertiary)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _SpeedDialPainter extends CustomPainter {
  final double value;
  final double pulse;
  _SpeedDialPainter(this.value, this.pulse);

  @override
  void paint(Canvas canvas, Size size) {
    const max = 180.0;
    final center = Offset(size.width / 2, size.height * 0.86);
    final r = size.width * 0.40;
    const start = math.pi * 0.82;
    const total = math.pi * 1.36;
    final ratio = (value / max).clamp(0.0, 1.0);

    // 背景弧
    final bg = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round
      ..color = AppColors.fill;
    canvas.drawArc(Rect.fromCircle(center: center, radius: r), start, total, false, bg);

    // 细刻度
    final tick = Paint()..color = AppColors.tertiary.withValues(alpha: .35);
    for (var i = 0; i <= 36; i++) {
      final a = start + total * i / 36;
      final long = i % 9 == 0;
      final p1 = center + Offset(math.cos(a), math.sin(a)) * (r + 6);
      final p2 = center + Offset(math.cos(a), math.sin(a)) * (r + (long ? 12 : 9.5));
      canvas.drawLine(p1, p2, tick..strokeWidth = long ? 1.6 : 0.9);
    }

    if (ratio > 0) {
      // 光晕
      final glow = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 12
        ..strokeCap = StrokeCap.round
        ..color = AppColors.accent.withValues(alpha: .10 + .10 * pulse)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
      canvas.drawArc(Rect.fromCircle(center: center, radius: r), start, total * ratio, false, glow);
      // 渐变进度弧
      final fg = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7
        ..strokeCap = StrokeCap.round
        ..shader = const SweepGradient(
          colors: [AppColors.green, AppColors.teal, AppColors.accent, AppColors.orange],
          stops: [0, .45, .75, 1],
        ).createShader(Rect.fromCircle(center: center, radius: r));
      canvas.drawArc(Rect.fromCircle(center: center, radius: r), start, total * ratio, false, fg);
      // 端点光点
      final a = start + total * ratio;
      final end = center + Offset(math.cos(a), math.sin(a)) * r;
      canvas.drawCircle(end, 4.2 + 1.2 * pulse, Paint()..color = Colors.white);
      canvas.drawCircle(end, 2.0, Paint()..color = AppColors.accent);
    }

    final a = start + total * ratio;
    final tip = center + Offset(math.cos(a), math.sin(a)) * (r - 2);
    final line = Paint()
      ..color = AppColors.label
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(center, tip, line);
    canvas.drawCircle(center, 4.0 + 0.8 * pulse, Paint()..color = AppColors.label);
    canvas.drawCircle(center, 1.6, Paint()..color = AppColors.surface);
  }

  @override
  bool shouldRepaint(covariant _SpeedDialPainter old) => old.value != value || old.pulse != pulse;
}

// ==================== 座舱面板 ====================
class _ClimatePanel extends StatelessWidget {
  final CarStatus s;
  const _ClimatePanel(this.s);

  @override
  Widget build(BuildContext context) {
    final sleep = s.coolantTemp < -30 || s.interiorTemp < -30;
    final heatOn = s.seatHeatLv.any((v) => v > 0);
    final pmColor = s.interiorPm25 > 75 ? AppColors.orange : AppColors.green;
    return IosCard(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(children: [
        Row(children: [
          const Icon(CupertinoIcons.snow, size: 15, color: AppColors.secondary),
          const SizedBox(width: 6),
          const Text('座舱与空调', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.label)),
          const Spacer(),
          Text(s.preClimateActive ? '远程空调运行中' : (s.airCleanOn ? '净化器开启' : '空调关闭'),
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: s.preClimateActive ? AppColors.teal : AppColors.tertiary)),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
              child: _TempGauge(
                  label: '车内温度',
                  value: s.interiorTemp < -30 ? null : s.interiorTemp,
                  color: AppColors.teal)),
          Expanded(
              child: _TempGauge(
                  label: '水温',
                  value: s.coolantTemp < -30 ? null : s.coolantTemp,
                  color: s.coolantTemp > 105 ? AppColors.red : AppColors.orange)),
          Expanded(
              child: Column(children: [
            const Text('PM2.5', style: TextStyle(fontSize: 11, color: AppColors.secondary, fontWeight: FontWeight.w500)),
            const SizedBox(height: 6),
            TweenCount(
                value: s.interiorPm25.toDouble(),
                format: (v) => v.toStringAsFixed(0),
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: pmColor, height: 1.1)),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: pmColor.withValues(alpha: .12), borderRadius: BorderRadius.circular(99)),
              child: Text(s.interiorPm25 <= 35 ? '优' : (s.interiorPm25 <= 75 ? '良' : '需净化'),
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: pmColor)),
            ),
          ])),
        ]),
        if (sleep)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(children: [
              const Icon(CupertinoIcons.moon_fill, size: 12, color: AppColors.tertiary),
              const SizedBox(width: 5),
              Expanded(
                child: Text('温度传感器未上电，车辆可能处于休眠状态',
                    style: AppText.caption.copyWith(color: AppColors.tertiary)),
              ),
            ]),
          ),
        const SizedBox(height: 12),
        Divider(height: 1, color: AppColors.separator.withValues(alpha: .8)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _statePill('空调', s.preClimateActive ? '运行中' : '关闭', s.preClimateActive, AppColors.teal),
          _statePill('空气净化', s.airCleanOn ? '开启' : '关闭', s.airCleanOn, AppColors.green),
          _statePill('天窗', s.sunroofPos > 5 ? '开启 ${s.sunroofPos}%' : '关闭', s.sunroofPos > 5, AppColors.accent),
          for (var i = 0; i < 4; i++)
            if (s.seatHeatLv[i] > 0) _statePill('座椅加热', '${s.seatHeatLv[i]} 档', true, AppColors.orange),
          if (!heatOn) _statePill('座椅加热', '未开启', false, AppColors.orange),
        ]),
      ]),
    );
  }

  Widget _statePill(String label, String value, bool on, Color tint) => AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: on ? tint.withValues(alpha: .10) : AppColors.surface2,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: on ? tint : AppColors.tertiary, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(fontSize: 12, color: AppColors.secondary)),
          const SizedBox(width: 4),
          Text(value, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: on ? tint : AppColors.label)),
        ]),
      );
}

/// 温度小块：大号数字 + 下划线色条。
class _TempGauge extends StatelessWidget {
  final String label;
  final double? value;
  final Color color;
  const _TempGauge({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Text(label, style: const TextStyle(fontSize: 11, color: AppColors.secondary, fontWeight: FontWeight.w500)),
      const SizedBox(height: 6),
      TweenCount(
        value: value ?? 0,
        format: (v) => value == null ? '—' : '${v.toStringAsFixed(0)}°',
        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: color, height: 1.1),
      ),
      const SizedBox(height: 6),
      Container(
        width: 24,
        height: 3,
        decoration: BoxDecoration(color: color.withValues(alpha: .35), borderRadius: BorderRadius.circular(2)),
      ),
    ]);
  }
}

// ==================== 胎压：四角布局 + 中间车身俯视 ====================
class _TyrePanel extends StatelessWidget {
  final CarStatus s;
  const _TyrePanel(this.s);

  @override
  Widget build(BuildContext context) {
    const pos = ['左前', '右前', '左后', '右后'];
    final abnormalAny = List.generate(4, (i) {
      final v = s.tyrePressure[i];
      return s.tyreWarn[i] || v < 190 || v > 280 || v <= 0;
    }).any((e) => e);
    return IosCard(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(children: [
        Row(children: [
          const Icon(CupertinoIcons.circle_grid_hex, size: 15, color: AppColors.secondary),
          const SizedBox(width: 6),
          const Text('胎压', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.label)),
          const SizedBox(width: 6),
          const Text('kPa', style: TextStyle(fontSize: 11, color: AppColors.tertiary)),
          const Spacer(),
          StatusPill(abnormalAny ? '有异常' : '正常',
              color: abnormalAny ? AppColors.red : AppColors.green, small: true),
        ]),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Column(children: [
            Row(children: [
              Expanded(child: _tyreCell(pos[0], s.tyrePressure[0], s.tyreWarn[0])),
              const SizedBox(width: 12),
              Expanded(child: _tyreCell(pos[1], s.tyrePressure[1], s.tyreWarn[1])),
            ]),
            const SizedBox(height: 10),
            Container(
              height: 34,
              alignment: Alignment.center,
              child: Container(
                width: 72,
                height: 26,
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.separator, width: 0.8),
                ),
                child: const Icon(CupertinoIcons.car_detailed, size: 18, color: AppColors.tertiary),
              ),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: _tyreCell(pos[2], s.tyrePressure[2], s.tyreWarn[2])),
              const SizedBox(width: 12),
              Expanded(child: _tyreCell(pos[3], s.tyrePressure[3], s.tyreWarn[3])),
            ]),
          ]),
        ),
        const SizedBox(height: 12),
        Row(children: [
          const Icon(CupertinoIcons.info_circle, size: 12, color: AppColors.tertiary),
          const SizedBox(width: 5),
          Expanded(child: Text('正常范围 190–280 kPa', style: AppText.caption.copyWith(color: AppColors.tertiary))),
        ]),
      ]),
    );
  }

  Widget _tyreCell(String pos, double value, bool warn) {
    final abnormal = warn || value < 190 || value > 280 || value <= 0;
    final low = value > 0 && value < 210;
    final c = abnormal ? AppColors.red : (low ? AppColors.orange : AppColors.label);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: abnormal ? AppColors.red.withValues(alpha: .08) : AppColors.surface2,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(children: [
        Expanded(
          child: Text(pos, style: const TextStyle(fontSize: 12, color: AppColors.secondary, fontWeight: FontWeight.w600)),
        ),
        TweenCount(
          value: value <= 0 ? 0 : value,
          format: (v) => value <= 0 ? '—' : v.toStringAsFixed(0),
          style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: c,
              fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ]),
    );
  }
}

// ==================== 健康与保养：状态胶囊 + 保养进度条 ====================
class _HealthPanel extends StatelessWidget {
  final CarStatus s;
  const _HealthPanel(this.s);

  @override
  Widget build(BuildContext context) {
    final svcRatio = s.distanceToService <= 0 ? 0.0 : (s.distanceToService / 5000).clamp(0.0, 1.0);
    final svcColor = s.daysToService <= 3 ? AppColors.orange : AppColors.green;
    return IosCard(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(children: [
        Row(children: [
          const Icon(CupertinoIcons.heart_fill, size: 15, color: AppColors.secondary),
          const SizedBox(width: 6),
          const Text('健康与保养', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.label)),
        ]),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _healthChip('机油压力', s.oilPressureWarn ? '警告' : '正常', s.oilPressureWarn ? AppColors.red : AppColors.green),
          _healthChip('玻璃水', s.washerFluidLow ? '不足' : '充足', s.washerFluidLow ? AppColors.orange : AppColors.green),
          _healthChip('电子手刹', s.epbOn ? '已拉起' : '未拉起', s.epbOn ? AppColors.orange : AppColors.tertiary),
          _healthChip('电源模式', '${s.powerMode}', AppColors.tertiary),
        ]),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Expanded(
                  child: Text('保养剩余',
                      style: TextStyle(fontSize: 12.5, color: AppColors.secondary, fontWeight: FontWeight.w500))),
              Text('${s.daysToService} 天 · ${s.distanceToService} km',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: svcColor)),
            ]),
            const SizedBox(height: 8),
            _AnimBar(svcRatio.toDouble(), svcColor),
          ]),
        ),
      ]),
    );
  }

  Widget _healthChip(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(10)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 12, color: AppColors.secondary)),
        const SizedBox(width: 4),
        Text(value, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
      ]),
    );
  }
}

// ==================== 位置卡（地点名展示 + 点击进地图） ====================
class _PositionBlock extends StatefulWidget {
  final CarStatus st;
  const _PositionBlock({required this.st});

  @override
  State<_PositionBlock> createState() => _PositionBlockState();
}

class _PositionBlockState extends State<_PositionBlock> {
  GeoPlace _place = const GeoPlace();
  bool _loading = false;
  String _key = '';

  bool get _hasPos => widget.st.latitude != 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _PositionBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    _load();
  }

  Future<void> _load() async {
    final s = widget.st;
    if (s.latitude == 0 || s.longitude == 0) return;
    final k = '${s.latitude.toStringAsFixed(4)},${s.longitude.toStringAsFixed(4)}';
    if (k == _key) return;
    _key = k;
    setState(() => _loading = true);
    final p = await GeoService.describe(s.latitude, s.longitude);
    if (!mounted || k != _key) return;
    setState(() {
      _place = p;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.st;
    final hasPos = _hasPos;
    final name = _place.name;
    final detail = _place.detail;
    String title;
    String sub;
    if (!hasPos) {
      title = '暂无定位数据';
      sub = '车辆未上报 GPS 位置';
    } else if (name.isNotEmpty) {
      title = name;
      sub = [if (detail.isNotEmpty) detail, if (_place.area.isNotEmpty) _place.area].join(' · ');
    } else if (_place.area.isNotEmpty) {
      title = _place.area;
      sub = '';
    } else if (_loading) {
      title = '正在解析位置…';
      sub = '';
    } else {
      title = '${s.latitude.toStringAsFixed(5)}, ${s.longitude.toStringAsFixed(5)}';
      sub = '经纬度';
    }
    if (hasPos && !s.posTrusted) {
      sub = sub.isEmpty ? '位置可能不准确' : '$sub · 位置可能不准确';
    }
    final c = hasPos ? AppColors.accent : AppColors.tertiary;
    return IosCard(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      onTap: hasPos ? () => openCarMap(context, s, _place) : null,
      child: Column(children: [
        Row(children: [
          const Icon(CupertinoIcons.location_fill, size: 15, color: AppColors.secondary),
          const SizedBox(width: 6),
          const Text('车辆位置', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.label)),
          const Spacer(),
          Text(s.posTrusted ? '定位可信' : '定位未确认',
              style: AppText.caption.copyWith(color: s.posTrusted ? AppColors.green : AppColors.orange)),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: c.withValues(alpha: .10), shape: BoxShape.circle),
            child: Icon(CupertinoIcons.location_fill, size: 19, color: c),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.label)),
              if (sub.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(color: AppColors.secondary)),
              ],
            ]),
          ),
          if (hasPos) ...[
            const SizedBox(width: 6),
            const Text('查看地图',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.accent)),
            const SizedBox(width: 1),
            const Icon(CupertinoIcons.chevron_right, size: 13, color: AppColors.accent),
            const SizedBox(width: 4),
          ],
        ]),
      ]),
    );
  }
}
