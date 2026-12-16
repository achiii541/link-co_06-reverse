import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoSliverRefreshControl;
import 'package:flutter/material.dart';

import '../core/geo.dart';
import '../data/car_status.dart';
import 'car_widgets.dart';
import 'car3d_view.dart';
import 'map_page.dart';
import 'theme.dart';

/// 车辆页：一体化布局 —— 3D 车模直接浮在页面背景上（不再套卡片），
/// 信息区收纳进「车况数据」卡片，控车区改为圆形快捷按钮 + 温控胶囊。
/// 车型名排版修正：「06Remix Hero」→「06 Remix Hero」
String _prettyModel(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return t;
  // 数字后紧跟字母时补空格，如 "06Remix"
  return t.replaceAllMapped(RegExp(r'([0-9])([A-Za-z])'), (m) => '${m[1]} ${m[2]}');
}

class VehicleTab extends StatelessWidget {
  final CarStatus? st;
  final VehicleInfo? car;
  final bool loading;
  final String? error;
  final String cmdMsg;
  final bool cmdBusy;
  final bool ssoLoggedIn;
  final ValueChanged<CarCommand> onCommand;
  final Future<void> Function() onRefresh;
  final VoidCallback onOpenLogin;
  final VoidCallback onImportToken;
  final VoidCallback onOpenDk;
  final VoidCallback onOpenRpa;
  final VoidCallback? onOpenStatus;

  const VehicleTab({
    super.key,
    required this.st,
    required this.car,
    required this.loading,
    required this.error,
    required this.cmdMsg,
    required this.cmdBusy,
    required this.ssoLoggedIn,
    required this.onCommand,
    required this.onRefresh,
    required this.onOpenLogin,
    required this.onImportToken,
    required this.onOpenDk,
    required this.onOpenRpa,
    this.onOpenStatus,
  });

  @override
  Widget build(BuildContext context) {
    final s = st;
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      slivers: [
        CupertinoSliverRefreshControl(onRefresh: onRefresh),
        SliverList(
            delegate: SliverChildListDelegate([
          const SizedBox(height: 6),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: _header()),
          const SizedBox(height: 12),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: _statusStrip(s)),
          if (error != null) ...[
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: NoticeBanner(
                message: error!,
                icon: CupertinoIcons.exclamationmark_triangle_fill,
                color: AppColors.orange,
                actions: [
                  TextButton(
                    onPressed: onImportToken,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('导入 Token',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.accent)),
                  ),
                ],
              ),
            ),
          ],
          // 车模舞台：透明 WebView 直接叠在页面背景上，无卡片、无边框
          SizedBox(height: 292, child: Car3dView(st: s, height: 292)),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: _carStateLine(s)),
          if (cmdMsg.isNotEmpty) ...[
            const SizedBox(height: 12),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: _cmdBanner()),
          ],
          const SizedBox(height: 16),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: _infoCard(context, s)),
          const SizedBox(height: 22),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: _quickControls(s)),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SectionHeader(
                '车辆状态',
                trailing: s == null
                    ? null
                    : StatusPill(
                        s.anyOpen ? '有开启' : (s.allLocked ? '全部锁闭' : '未全锁'),
                        color: s.anyOpen ? AppColors.orange : (s.allLocked ? AppColors.green : AppColors.orange),
                        small: true,
                        filled: false,
                      ),
              ),
              _stateCard(s),
            ]),
          ),
          const SizedBox(height: 28),
        ])),
      ],
    );
  }

  // ==================== 顶部：标题 + 账号/刷新 ====================
  Widget _header() {
    final model = car?.modelName ?? '';
    final plate = car?.plateNo ?? '';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              const Text('领克 06',
                  style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w800,
                      color: AppColors.label,
                      letterSpacing: -0.8,
                      height: 1.05)),
              if (plate.isNotEmpty) ...[
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.separator, width: 0.8),
                  ),
                  child: Text(plate,
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.secondary)),
                ),
              ],
            ]),
            const SizedBox(height: 4),
            Text(model.isEmpty ? '06 Remix Hero · 超音速绿' : _prettyModel(model),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sub),
          ]),
        ),
        const SizedBox(width: 8),
        CircleIconButton(
          icon: ssoLoggedIn ? CupertinoIcons.person_crop_circle_fill : CupertinoIcons.person_crop_circle,
          iconColor: ssoLoggedIn ? AppColors.accent : AppColors.label,
          glass: true,
          onTap: onOpenLogin,
        ),
        const SizedBox(width: 8),
        if (loading)
          const Glass(
            circle: true,
            blur: 16,
            opacity: .55,
            child: SizedBox(
              width: 38,
              height: 38,
              child: Center(
                child: SizedBox(
                    width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.accent)),
              ),
            ),
          )
        else
          CircleIconButton(icon: CupertinoIcons.arrow_clockwise, glass: true, onTap: onRefresh),
      ],
    );
  }

  // ==================== 标题下：账号 / 云端状态 + 更新时间 ====================
  Widget _statusStrip(CarStatus? s) {
    Widget item(Color dot, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 6, height: 6, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          const SizedBox(width: 5),
          Text(text, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: AppColors.secondary)),
        ]);
    Widget dotSep() => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Container(
              width: 2.5, height: 2.5, decoration: const BoxDecoration(color: AppColors.tertiary, shape: BoxShape.circle)),
        );
    final loginText = ssoLoggedIn ? '云端已登录' : '云端未登录 · 点击登录';
    return Row(children: [
      Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onOpenLogin,
          child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
            item(ssoLoggedIn ? AppColors.green : AppColors.tertiary, loginText),
            if (loading) ...[
              dotSep(),
              item(AppColors.accent, '正在更新车况…'),
            ],
          ]),
        ),
      ),
      if (s?.updatedAt != null) ...[
        const SizedBox(width: 8),
        Text(fmtAgo(s!.updatedAt), style: AppText.caption.copyWith(color: AppColors.tertiary)),
      ],
    ]);
  }

  // ==================== 车模下方：锁/发动机状态行（居中） ====================
  Widget _carStateLine(CarStatus? s) {
    if (s == null) return const SizedBox(height: 20);
    final locked = s.allLocked && !s.anyOpen;
    final lockColor = locked ? AppColors.label : AppColors.orange;
    final lockLabel = s.anyOpen
        ? (s.trunkOpen ? '后备箱开启' : (s.hoodOpen ? '引擎盖开启' : '车门开启'))
        : (s.allLocked ? '已锁止' : '未锁车');
    final lockIcon = s.anyOpen
        ? CupertinoIcons.exclamationmark_triangle_fill
        : (locked ? CupertinoIcons.lock_fill : CupertinoIcons.lock_open_fill);
    Widget sep() => Container(
          width: 3,
          height: 3,
          margin: const EdgeInsets.symmetric(horizontal: 12),
          decoration: const BoxDecoration(color: AppColors.tertiary, shape: BoxShape.circle),
        );
    return SizedBox(
      height: 28,
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(lockIcon, size: 13, color: lockColor),
        const SizedBox(width: 5),
        Text(lockLabel, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: lockColor)),
        sep(),
        // 发动机状态用「图标」表示（电源符号），避免与分隔圆点重复
        Icon(CupertinoIcons.power,
            size: 12, color: s.engineRunning ? AppColors.green : AppColors.tertiary),
        const SizedBox(width: 4),
        Text(s.engineRunning ? '发动机运转' : '发动机熄火',
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: s.engineRunning ? AppColors.green : AppColors.secondary)),
        if (s.preClimateActive) ...[
          sep(),
          const Icon(CupertinoIcons.snow, size: 13, color: AppColors.teal),
          const SizedBox(width: 4),
          const Text('空调运行中', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.teal)),
        ],
      ]),
    );
  }

  // ==================== 车况数据卡：数据 + 位置 ====================
  Widget _infoCard(BuildContext context, CarStatus? s) {
    return IosCard(
      padding: EdgeInsets.zero,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 10, 0),
          child: Row(children: [
            const Text('车况数据', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.label)),
            const Spacer(),
            InkWell(
              onTap: onOpenStatus,
              borderRadius: BorderRadius.circular(8),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('完整车况', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.accent)),
                  SizedBox(width: 1),
                  Icon(CupertinoIcons.chevron_right, size: 13, color: AppColors.accent),
                ]),
              ),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: s == null ? _statsPlaceholder() : _heroStats(s),
        ),
        Container(height: 0.6, color: AppColors.separator, margin: const EdgeInsets.symmetric(horizontal: 16)),
        _LocationEntry(
          st: s,
          plateNo: car?.plateNo ?? '',
          updatedLabel: s?.updatedAt != null ? fmtAgo(s!.updatedAt) : '',
        ),
      ]),
    );
  }

  Widget _statsPlaceholder() {
    return const Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: 4),
        child: Text('登录领克云端账号后显示车况', style: TextStyle(fontSize: 13, color: AppColors.secondary)),
      ),
    );
  }

  Widget _heroStats(CarStatus? s) {
    Widget item(String label, String value, String unit, {int flex = 10}) => Expanded(
          flex: flex,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: RichText(
                maxLines: 1,
                text: TextSpan(children: [
                  TextSpan(
                      text: value,
                      style: const TextStyle(
                        fontSize: 17.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.label,
                        letterSpacing: -0.3,
                        height: 1.1,
                        fontFeatures: [FontFeature.tabularFigures()],
                      )),
                  TextSpan(
                      text: ' $unit',
                      style: const TextStyle(
                          fontSize: 10, fontWeight: FontWeight.w500, color: AppColors.tertiary, height: 1.1)),
                ]),
              ),
            ),
            const SizedBox(height: 4),
            Text(label,
                maxLines: 1,
                style: const TextStyle(fontSize: 11, color: AppColors.secondary, fontWeight: FontWeight.w500)),
          ]),
        );
    final div = Container(width: 0.6, height: 24, color: AppColors.separator, margin: const EdgeInsets.symmetric(horizontal: 6));
    return Row(children: [
      item('续航', s == null ? '—' : '${s.distanceToEmpty}', 'km'),
      div,
      item('油量', s == null ? '—' : s.fuelLevel.toStringAsFixed(1), 'L', flex: 9),
      div,
      item('总里程', s == null ? '—' : s.odometer.toStringAsFixed(0), 'km', flex: 11),
      div,
      item('平均油耗', s == null ? '—' : s.avgFuelConsumption.toStringAsFixed(1), 'L/100km', flex: 12),
    ]);
  }

  Widget _cmdBanner() {
    final failed = cmdMsg.contains('失败') || cmdMsg.contains('错误') || cmdMsg.contains('过期') || cmdMsg.contains('无效');
    final Color c = failed ? AppColors.orange : AppColors.accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: c.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.withValues(alpha: .18), width: 0.8),
      ),
      child: Row(children: [
        if (cmdBusy)
          SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: c))
        else
          Icon(failed ? CupertinoIcons.exclamationmark_circle_fill : CupertinoIcons.checkmark_circle_fill,
              size: 18, color: c),
        const SizedBox(width: 10),
        Expanded(
          child: Text(cmdMsg,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.label, height: 1.3)),
        ),
      ]),
    );
  }

  // ==================== 快捷控车 ====================
  Widget _quickControls(CarStatus? s) {
    final running = s?.engineRunning ?? false;
    final acOn = s?.preClimateActive ?? false;
    final trunkOpen = s?.trunkOpen ?? false;
    final heatActive = acOn && (s?.seatHeatLv.any((v) => v > 0) ?? false);
    final coolActive = acOn && !(s?.seatHeatLv.any((v) => v > 0) ?? false) && (s?.interiorTemp ?? 0) > 0;
    final disabled = cmdBusy;

    Widget row(List<Widget> actions) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: actions,
        );

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SectionHeader('快捷控车'),
      const SizedBox(height: 2),
      row([
        Expanded(
            child: _QuickAction(
                icon: CupertinoIcons.lock_open_fill,
                label: '解锁',
                status: s != null && !s.allLocked ? '已解锁' : null,
                active: s != null && !s.allLocked,
                tint: AppColors.green,
                onTap: disabled ? null : () => onCommand(kCmdUnlock))),
        Expanded(
            child: _QuickAction(
                icon: CupertinoIcons.lock_fill,
                label: '上锁',
                status: s != null && s.allLocked && !s.anyOpen ? '已上锁' : null,
                active: s != null && s.allLocked && !s.anyOpen,
                tint: AppColors.accent,
                onTap: disabled ? null : () => onCommand(kCmdLock))),
        Expanded(
            child: _QuickAction(
                icon: CupertinoIcons.power,
                label: '远程启动',
                status: running ? '运行中' : null,
                active: running,
                tint: AppColors.green,
                onTap: disabled ? null : () => onCommand(kCmdStart))),
        Expanded(
            child: _QuickAction(
                icon: CupertinoIcons.archivebox_fill,
                label: '尾门',
                status: trunkOpen ? '已开启' : null,
                active: trunkOpen,
                tint: AppColors.orange,
                onTap: disabled ? null : () => onCommand(kCmdTrunk))),
      ]),
      const SizedBox(height: 16),
      row([
        Expanded(
            child: _QuickAction(
                icon: CupertinoIcons.wind,
                label: '空调',
                status: acOn ? '运行中' : null,
                active: acOn,
                tint: AppColors.teal,
                onTap: disabled ? null : () => onCommand(kCmdAc))),
        Expanded(
            child: _QuickAction(
                icon: CupertinoIcons.speaker_3_fill,
                label: '寻车',
                tint: AppColors.indigo,
                onTap: disabled ? null : () => onCommand(kCmdFind))),
        Expanded(
            child: _QuickAction(
                icon: CupertinoIcons.lock_shield_fill,
                label: '蓝牙钥匙',
                tint: AppColors.indigo,
                onTap: onOpenDk)),
        Expanded(
            child: _QuickAction(
                icon: CupertinoIcons.car_detailed,
                label: '自动泊车',
                tint: AppColors.green,
                onTap: onOpenRpa)),
      ]),
      const SizedBox(height: 18),
      // 极速温控
      Row(children: [
        Expanded(
          child: _RapidPill(
            icon: CupertinoIcons.flame_fill,
            label: '极速升温',
            tint: AppColors.orange,
            active: heatActive,
            onTap: disabled ? null : () => onCommand(kCmdRapidHeat),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _RapidPill(
            icon: CupertinoIcons.snow,
            label: '极速降温',
            tint: AppColors.teal,
            active: coolActive,
            onTap: disabled ? null : () => onCommand(kCmdRapidCool),
          ),
        ),
      ]),
      if (running || acOn) ...[
        const SizedBox(height: 10),
        Material(
          color: AppColors.red.withValues(alpha: .09),
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: cmdBusy ? null : () => onCommand(kCmdStop),
            child: SizedBox(
              height: 44,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(CupertinoIcons.bolt_slash_fill, size: 15, color: AppColors.red),
                const SizedBox(width: 6),
                Text('熄火并关闭空调',
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: cmdBusy ? AppColors.red.withValues(alpha: .45) : AppColors.red)),
              ]),
            ),
          ),
        ),
      ],
    ]);
  }

  Widget _stateCard(CarStatus? s) {
    if (s == null) {
      return IosCard(
        padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 16),
        child: Center(child: Text('暂无车辆状态数据', style: AppText.sub)),
      );
    }
    String doorText(int i) => s.doorOpen[i] ? '开启' : (s.doorLocked[i] ? '已锁' : '未锁');
    Color doorColor(int i) => s.doorOpen[i]
        ? AppColors.orange
        : (s.doorLocked[i] ? AppColors.secondary : AppColors.red);
    final rows = <List<Object>>[
      ['主驾门', doorText(0), doorColor(0)],
      ['副驾门', doorText(1), doorColor(1)],
      ['左后门', doorText(2), doorColor(2)],
      ['右后门', doorText(3), doorColor(3)],
      [
        '后备箱',
        s.trunkOpen ? '开启' : (s.trunkLocked ? '已锁' : '未锁'),
        s.trunkOpen || !s.trunkLocked ? AppColors.orange : AppColors.secondary
      ],
      ['引擎盖', s.hoodOpen ? '开启' : '关闭', s.hoodOpen ? AppColors.orange : AppColors.secondary],
      ['车窗', s.anyWinOpen ? '有开启' : '全关', s.anyWinOpen ? AppColors.orange : AppColors.secondary],
      ['天窗', s.sunroofPos > 5 ? '开启 ${s.sunroofPos}%' : '关闭', s.sunroofPos > 5 ? AppColors.orange : AppColors.secondary],
    ];
    return IosCard(
      padding: const EdgeInsets.all(14),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        TopCarView(st: s, height: 204),
        const SizedBox(width: 12),
        Expanded(
          child: Column(children: [
            for (final r in rows)
              SizedBox(
                height: 23,
                child: Row(children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(color: r[2] as Color, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(r[0] as String,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5, color: AppColors.secondary)),
                  ),
                  Text(r[1] as String,
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: (r[2] as Color) == AppColors.secondary ? AppColors.label : (r[2] as Color))),
                ]),
              ),
          ]),
        ),
      ]),
    );
  }
}

/// 快捷控车圆形按钮：白色圆底 + 图标 + 标签（激活时着语义色）。
class _QuickAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? status;
  final Color tint;
  final bool active;
  final VoidCallback? onTap;
  const _QuickAction({
    required this.icon,
    required this.label,
    this.status,
    required this.tint,
    this.active = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    return Opacity(
      opacity: disabled ? .45 : 1,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        splashColor: tint.withValues(alpha: .08),
        highlightColor: tint.withValues(alpha: .04),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Glass(
              circle: true,
              blur: 20,
              opacity: active ? .30 : .55,
              tint: active ? tint : null,
              tintAlpha: active ? .30 : 0,
              shadow: BoxShadow(color: Colors.black.withValues(alpha: .06), blurRadius: 12, offset: const Offset(0, 3)),
              child: SizedBox(
                width: 56,
                height: 56,
                child: Icon(icon, size: 23, color: active ? tint : AppColors.label),
              ),
            ),
            const SizedBox(height: 8),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: active ? tint : AppColors.label,
                    height: 1.1)),
            if (status != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(status!,
                    maxLines: 1, style: TextStyle(fontSize: 10.5, color: active ? tint : AppColors.tertiary, height: 1.1)),
              ),
          ]),
        ),
      ),
    );
  }
}

/// 极速温控胶囊按钮。
class _RapidPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color tint;
  final bool active;
  final VoidCallback? onTap;
  const _RapidPill({required this.icon, required this.label, required this.tint, this.active = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    return Opacity(
      opacity: disabled ? .45 : 1,
      child: Glass(
        blur: 20,
        opacity: active ? .30 : .55,
        borderRadius: BorderRadius.circular(16),
        tint: active ? tint : null,
        tintAlpha: active ? .30 : 0,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            height: 46,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 17, color: tint),
              const SizedBox(width: 7),
              Text(label,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: active ? tint : AppColors.label)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// 定位行：显示车辆所在具体地点名称（逆地理编码），点击进入地图页。
class _LocationEntry extends StatefulWidget {
  final CarStatus? st;
  final String plateNo;
  final String updatedLabel;
  const _LocationEntry({this.st, required this.plateNo, required this.updatedLabel});

  @override
  State<_LocationEntry> createState() => _LocationEntryState();
}

class _LocationEntryState extends State<_LocationEntry> {
  GeoPlace _place = const GeoPlace();
  bool _loading = false;
  String _loadedKey = '';

  bool get _hasPos => widget.st != null && widget.st!.latitude != 0 && widget.st!.longitude != 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _LocationEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    _load();
  }

  Future<void> _load() async {
    final s = widget.st;
    if (s == null || s.latitude == 0 || s.longitude == 0) return;
    final key = '${s.latitude.toStringAsFixed(4)},${s.longitude.toStringAsFixed(4)}';
    if (key == _loadedKey) return;
    _loadedKey = key;
    setState(() => _loading = true);
    final place = await GeoService.describe(s.latitude, s.longitude);
    if (!mounted || key != _loadedKey) return;
    setState(() {
      _place = place;
      _loading = false;
    });
  }

  void _openMap() {
    final s = widget.st!;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MapPage(
        latitude: s.latitude,
        longitude: s.longitude,
        posTrusted: s.posTrusted,
        plateNo: widget.plateNo,
        updatedLabel: widget.updatedLabel,
        place: _place,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.st;
    final hasPos = _hasPos;
    final placeName = _place.name;
    final detail = _place.detail;
    String mainLine;
    String subLine;
    if (!hasPos) {
      mainLine = '暂无定位';
      subLine = '车辆未上报 GPS 位置';
    } else if (placeName.isNotEmpty) {
      mainLine = placeName;
      subLine = [if (detail.isNotEmpty) detail, if (_place.area.isNotEmpty) _place.area].join(' · ');
    } else if (_place.area.isNotEmpty) {
      mainLine = _place.area;
      subLine = '';
    } else if (_loading) {
      mainLine = '正在解析位置…';
      subLine = '';
    } else {
      mainLine = '${s!.latitude.toStringAsFixed(4)}, ${s.longitude.toStringAsFixed(4)}';
      subLine = '';
    }
    if (hasPos && !s!.posTrusted) {
      subLine = subLine.isEmpty ? '位置可能不准确' : '$subLine · 位置可能不准确';
    }
    return InkWell(
      onTap: hasPos ? _openMap : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 11, 12, 11),
        child: Row(children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: hasPos ? AppColors.accent.withValues(alpha: .10) : AppColors.fill,
              shape: BoxShape.circle,
            ),
            child: Icon(CupertinoIcons.location_fill,
                size: 14, color: hasPos ? AppColors.accent : AppColors.tertiary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(mainLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: hasPos ? AppColors.label : AppColors.secondary,
                      height: 1.25)),
              if (subLine.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(subLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5, color: AppColors.secondary, height: 1.3)),
              ],
            ]),
          ),
          if (hasPos) ...[
            const SizedBox(width: 6),
            const Text('查看地图',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.accent)),
            const SizedBox(width: 1),
            const Icon(CupertinoIcons.chevron_right, size: 13, color: AppColors.accent),
          ],
        ]),
      ),
    );
  }
}
