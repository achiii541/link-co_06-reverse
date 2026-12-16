import 'dart:async';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../core/dk_ble.dart';
import '../core/dk_bridge.dart';
import '../core/dk_cloud.dart';
import '../core/token.dart';
import 'theme.dart';

/// 自动泊车（RPA 遥控泊车）页 —— 在 App 内直连车辆蓝牙执行，不跳转官方 App。
///
/// 实现链路（与第三方蓝牙钥匙一致）：
/// ① 用已登录的领克 SSO 会话从云端拉取本车蓝牙钥匙凭证（免官方 App）
/// ② 原生 BLE 直连车机，完成数字钥匙握手（txKey/idKey/dk 分层 AES-GCM → sessionKey）
/// ③ 通过 0x0113 RPA 协议帧下发：请求模式 / 开始泊入 / 长按直进直退 / 暂停 / 继续 / 退出
/// ④ 解析车端 0114 状态与 0117 遥测（档位、车速、PDC 雷达距离）
class RpaPage extends StatefulWidget {
  final bool hasCapability;
  final TokenStore? tokens;
  const RpaPage({super.key, this.hasCapability = true, this.tokens});

  @override
  State<RpaPage> createState() => _RpaPageState();
}

class _RpaPageState extends State<RpaPage> with WidgetsBindingObserver {
  final TokenStore _tokens = TokenStore();

  // 云端/权限状态
  bool _hasKey = false;
  bool _hasTsp = false;
  DkStatus _dk = const DkStatus();
  String _msg = '';
  Color _msgColor = AppColors.secondary;
  bool _fetchingKey = false;

  // BLE 状态
  BleStatus _ble = const BleStatus();
  Timer? _poll;
  bool _holdActive = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
    _poll = Timer.periodic(const Duration(milliseconds: 350), (_) => _tick());
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    // 退出页面断开蓝牙，避免占用车机唯一连接槽位
    DkBle.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _init();
  }

  Future<void> _init() async {
    final hasKey = await DkCloud.hasKey();
    final hasTsp = await DkCloud.hasSession();
    final dk = await DkBridge.status();
    final ble = await DkBle.status();
    if (!mounted) return;
    setState(() {
      _hasKey = hasKey;
      _hasTsp = hasTsp;
      _dk = dk;
      _ble = ble;
    });
  }

  Future<void> _tick() async {
    if (!mounted) return;
    final ble = await DkBle.status();
    if (!mounted) return;
    setState(() => _ble = ble);
  }

  void _setMsg(String m, Color c) {
    if (!mounted) return;
    setState(() {
      _msg = m;
      _msgColor = c;
    });
  }

  /// 从云端获取蓝牙钥匙凭证
  Future<void> _fetchKey() async {
    if (_fetchingKey) return;
    setState(() => _fetchingKey = true);
    var ok = false;
    // 1) 用当前 SSO appToken 换 TSP 会话
    final appToken = await _tokens.getAppToken();
    if (appToken == null || appToken.isEmpty) {
      setState(() => _fetchingKey = false);
      _setMsg('尚未登录领克账号。请先到「我的」页登录领克账号，登录后再回来获取蓝牙钥匙。', AppColors.orange);
      return;
    }
    try {
      if (!await DkCloud.hasSession()) {
        await DkCloud.loginWithSsoToken(appToken);
      }
    } catch (e) {
      // 可能旧会话失效；再试一次
      try {
        await DkCloud.loginWithSsoToken(appToken);
      } catch (e2) {
        setState(() => _fetchingKey = false);
        _setMsg('换取车控会话失败：$e2', AppColors.orange);
        return;
      }
    }
    // 2) 拉取蓝牙钥匙凭证
    final err = await DkCloud.fetchDigitalKey();
    if (err == null) {
      ok = true;
    } else {
      _setMsg(err, AppColors.orange);
    }
    if (mounted) {
      setState(() => _fetchingKey = false);
      await _init();
    }
    if (ok) {
      _setMsg('已获取本车蓝牙钥匙凭证，可开始连接车辆', AppColors.green);
    }
  }

  /// 启动 BLE 直连（用云端凭证）
  Future<void> _connect() async {
    final dk = await DkBridge.status();
    if (dk.bluetooth != 'on') {
      await DkBridge.enableBluetooth();
      await Future.delayed(const Duration(milliseconds: 500));
    }
    final dk2 = await DkBridge.status();
    if (dk2.bluetooth != 'on') {
      _setMsg('请先开启手机蓝牙', AppColors.orange);
      return;
    }
    if (!dk2.blePermitted) {
      await DkBridge.requestBlePermissions();
      await Future.delayed(const Duration(milliseconds: 400));
    }
    final key = await DkCloud.loadKey();
    final r = await DkBle.start(key);
    if (!r.ok) {
      _setMsg(r.reason.isEmpty ? '启动蓝牙连接失败' : r.reason, AppColors.orange);
      return;
    }
    _setMsg('正在扫描车辆蓝牙并鉴权…请靠近车辆', AppColors.secondary);
  }

  Future<void> _prepareRpa() async {
    final r = await DkBle.rpaPrepare();
    if (!r.ok) _setMsg(r.reason.isEmpty ? '激活遥控泊车失败' : r.reason, AppColors.orange);
    else _setMsg('正在激活遥控泊车…', AppColors.secondary);
  }

  Future<void> _parkIn() async {
    final r = await DkBle.rpaParkIn();
    if (!r.ok) _setMsg(r.reason.isEmpty ? '启动自动泊入失败' : r.reason, AppColors.orange);
  }

  Future<void> _holdStart(int dir) async {
    final r = await DkBle.rpaHoldStart(dir);
    if (!r.ok) {
      _setMsg(r.reason.isEmpty ? '无法直进直出' : r.reason, AppColors.orange);
      return;
    }
    if (mounted) setState(() => _holdActive = true);
  }

  Future<void> _holdStop() async {
    await DkBle.rpaHoldStop();
    if (mounted) setState(() => _holdActive = false);
  }

  Future<void> _pause() async {
    await DkBle.rpaPause();
  }

  Future<void> _continue() async {
    await DkBle.rpaContinue();
  }

  Future<void> _exitRpa(String mode) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFFF7F7FA),
        title: Text(mode == 'cancel' ? '退出遥控泊车' : (mode == 'stop' ? '熄火并锁车' : '完成驻车'),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        content: Text(
          mode == 'cancel'
              ? '将取消当前泊车流程并退出遥控泊车，确定吗？'
              : (mode == 'stop' ? '将停止车辆并熄火锁车，确定吗？' : '确认泊车已完成，进入驻车状态？'),
          style: const TextStyle(fontSize: 13.5, color: AppColors.secondary, height: 1.4),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: mode == 'cancel' ? AppColors.red : AppColors.accent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await DkBle.rpaExit(mode);
      if (mounted) setState(() => _holdActive = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _ble;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(CupertinoIcons.chevron_back, size: 24),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('自动泊车'),
        actions: [
          if (s.ready)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Center(child: StatusPill('蓝牙已连接', color: AppColors.green, small: true)),
            ),
        ],
      ),
      body: !s.ready
          ? _connectView()
          : _controlView(s),
    );
  }

  // ==================== 未连接：准备视图 ====================
  Widget _connectView() {
    final s = _ble;
    final dk = _dk;
    final ready = _hasKey && dk.bluetooth == 'on' && dk.blePermitted && !_scanning();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      physics: const BouncingScrollPhysics(),
      children: [
        _hero(s),
        const SizedBox(height: 16),
        _stepsCard(),
        const SizedBox(height: 16),
        if (!_hasKey)
          PrimaryButton(
            _fetchingKey ? '正在从云端获取蓝牙钥匙…' : '获取本车蓝牙钥匙',
            icon: _fetchingKey ? null : CupertinoIcons.lock_shield_fill,
            loading: _fetchingKey,
            onPressed: _fetchingKey ? null : _fetchKey,
          )
        else
          PrimaryButton(
            _scanning() ? '正在扫描并连接车辆蓝牙…' : '连接车辆蓝牙',
            icon: _scanning() ? null : CupertinoIcons.link,
            loading: _scanning(),
            color: ready ? AppColors.green : AppColors.secondary,
            onPressed: ready ? _connect : null,
            height: 54,
          ),
        const SizedBox(height: 10),
        if (!_hasKey)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '蓝牙钥匙将用你已登录的领克账号从云端获取，之后即可在 App 内直连车辆执行遥控泊车，无需跳转官方 App。前提：该账号已在官方 App 开通过蓝牙钥匙。',
              style: AppText.caption.copyWith(height: 1.5),
            ),
          ),
        if (_msg.isNotEmpty) ...[
          const SizedBox(height: 14),
          _msgBox(),
        ],
        const SizedBox(height: 16),
        _logCard(),
      ],
    );
  }

  bool _scanning() => _ble.state == 'scanning' || _ble.state == 'connecting' || _ble.state == 'handshaking';

  Widget _hero(BleStatus s) {
    final ready = s.ready;
    final scanning = _scanning();
    final color = ready ? AppColors.green : (scanning ? AppColors.accent : AppColors.orange);
    return IosCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(color: color.withValues(alpha: .12), shape: BoxShape.circle),
            child: Icon(CupertinoIcons.car_detailed, size: 28, color: color),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('RPA 遥控泊车', style: AppText.title.copyWith(fontSize: 18)),
              const SizedBox(height: 4),
              Text(
                s.message.isNotEmpty ? s.message : (ready ? '已连接车辆，可开始遥控泊车' : '在 App 内直连车辆蓝牙，无需跳转官方 App'),
                style: AppText.sub.copyWith(height: 1.35),
              ),
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        Wrap(spacing: 6, runSpacing: 6, children: [
          StatusPill(widget.hasCapability ? '车辆支持 RPA' : '能力未声明',
              color: widget.hasCapability ? AppColors.green : AppColors.secondary, small: true),
          StatusPill(_hasKey ? '蓝牙钥匙已就绪' : '蓝牙钥匙未获取',
              color: _hasKey ? AppColors.green : AppColors.orange, small: true),
          StatusPill('蓝牙${_dk.bluetooth == 'on' ? '已开' : '未开'}',
              color: _dk.bluetooth == 'on' ? AppColors.green : AppColors.orange, small: true),
        ]),
      ]),
    );
  }

  Widget _stepsCard() {
    Widget step(int n, String title, String desc, bool ok, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(color: ok ? AppColors.green : AppColors.fill, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: ok
                  ? const Icon(CupertinoIcons.checkmark, size: 13, color: Colors.white)
                  : Text('$n', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.secondary)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.label)),
                const SizedBox(height: 2),
                Text(desc, style: AppText.caption.copyWith(height: 1.45, color: AppColors.secondary)),
              ]),
            ),
            if (trailing != null) trailing,
          ]),
        );
    return IosCard(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Column(children: [
        step(1, '登录领克账号', '用已登录的领克账号从云端获取蓝牙钥匙', _hasTsp || _hasKey),
        step(
          2,
          '获取蓝牙钥匙凭证',
          '从云端拉取本车蓝牙钥匙（phoneId / 通信密钥 / 身份密钥 / 数字钥匙）',
          _hasKey,
        ),
        step(
          3,
          '开启蓝牙并授予权限',
          '蓝牙${_dk.bluetooth == 'on' ? '已开' : '未开'} · 附近设备权限${_dk.blePermitted ? '已授权' : '未授权'}',
          _dk.bluetooth == 'on' && _dk.blePermitted,
          trailing: (_dk.bluetooth != 'on' || !_dk.blePermitted)
              ? TextButton(
                  onPressed: () async {
                    if (_dk.bluetooth != 'on') await DkBridge.enableBluetooth();
                    if (!_dk.blePermitted) await DkBridge.requestBlePermissions();
                    await Future.delayed(const Duration(milliseconds: 400));
                    await _init();
                  },
                  style: TextButton.styleFrom(
                      minimumSize: const Size(0, 30),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  child: const Text('去开启', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.accent)),
                )
              : null,
        ),
        step(4, '连接车辆蓝牙', '扫描车辆广播并由本 App 完成数字钥匙握手', _ble.ready),
      ]),
    );
  }

  Widget _msgBox() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: _msgColor.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _msgColor.withValues(alpha: .2), width: 0.8),
        ),
        child: Row(children: [
          Icon(CupertinoIcons.info_circle_fill, size: 16, color: _msgColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(_msg, style: TextStyle(fontSize: 12.5, color: _msgColor, height: 1.4, fontWeight: FontWeight.w500)),
          ),
        ]),
      );

  Widget _logCard() {
    final logs = _ble.log;
    if (logs.isEmpty) return const SizedBox.shrink();
    return IosCard(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(CupertinoIcons.info_circle, size: 15, color: AppColors.secondary),
          const SizedBox(width: 6),
          Text('连接日志', style: AppText.headline.copyWith(fontSize: 14)),
        ]),
        const SizedBox(height: 8),
        for (final l in logs.reversed.take(12))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(l, style: const TextStyle(fontSize: 11, color: AppColors.secondary, height: 1.35)),
          ),
      ]),
    );
  }

  // ==================== 已连接：泊车控制视图 ====================
  Widget _controlView(BleStatus s) {
    final inParking = s.rpaParkInActive || s.rpaParkInPaused || (s.rpaMode == 1 && s.rpaArmed);
    final statusText = s.rpaReasonText.isNotEmpty ? s.rpaReasonText : (s.rpaStatusName.isNotEmpty ? s.rpaStatusName : '等待激活');
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      physics: const BouncingScrollPhysics(),
      children: [
        _statusHero(s, statusText),
        const SizedBox(height: 14),
        _telemetryCard(s),
        const SizedBox(height: 16),
        if (!s.rpaArmed)
          PrimaryButton(
            '激活遥控泊车',
            icon: CupertinoIcons.car_detailed,
            color: AppColors.green,
            onPressed: _prepareRpa,
            height: 54,
          )
        else ...[
          if (!inParking) ...[
            // 直进直出（长按）
            _holdCard(s),
            const SizedBox(height: 14),
            // 自动泊入
            PrimaryButton(
              s.rpaParkInPaused || (s.rpaSessionStarted && (s.rpaStatus == 10 || s.rpaStatus == 11))
                  ? '继续自动泊入'
                  : '开始自动泊入（车机已选车位）',
              icon: CupertinoIcons.car_fill,
              color: AppColors.accent,
              onPressed: _parkIn,
              height: 54,
            ),
          ] else ...[
            // 泊入进行中 / 暂停
            if (s.rpaParkInPaused)
              Row(children: [
                Expanded(
                  child: PrimaryButton('继续泊入', icon: CupertinoIcons.play_fill, color: AppColors.green, onPressed: _continue, height: 54),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SecondaryButton('暂停', icon: CupertinoIcons.pause_fill, height: 54, onPressed: _pause),
                ),
              ])
            else
              SecondaryButton('暂停泊入', icon: CupertinoIcons.pause_fill, height: 54, onPressed: _pause),
          ],
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: SecondaryButton('取消退出', icon: CupertinoIcons.xmark_circle, fg: AppColors.red, height: 50, onPressed: () => _exitRpa('cancel')),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SecondaryButton('熄火锁车', icon: CupertinoIcons.lock_fill, height: 50, onPressed: () => _exitRpa('stop')),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SecondaryButton('完成驻车', icon: CupertinoIcons.checkmark_circle, height: 50, onPressed: () => _exitRpa('finish')),
            ),
          ]),
        ],
        if (_msg.isNotEmpty) ...[
          const SizedBox(height: 14),
          _msgBox(),
        ],
        const SizedBox(height: 16),
        _logCard(),
      ],
    );
  }

  Widget _statusHero(BleStatus s, String statusText) {
    final Color color = s.rpaArmed
        ? (s.rpaParkInActive || s.rpaRspaReady ? AppColors.green : AppColors.accent)
        : AppColors.orange;
    return IosCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(color: color.withValues(alpha: .12), shape: BoxShape.circle),
            child: Icon(
              s.rpaParkInActive ? CupertinoIcons.car_fill : (s.rpaArmed ? CupertinoIcons.car_detailed : CupertinoIcons.car_detailed),
              size: 26,
              color: color,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(statusText, style: AppText.title.copyWith(fontSize: 18)),
              const SizedBox(height: 3),
              Text(
                s.rpaArmed
                    ? '状态码 ${s.rpaStatus} · ${s.rpaStatusName}'
                    : '点击下方按钮激活遥控泊车',
                style: AppText.sub.copyWith(height: 1.35),
              ),
            ]),
          ),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: [
          StatusPill(s.carLocked ? '全车已锁' : '未全锁', color: s.carLocked ? AppColors.green : AppColors.orange, small: true),
          if (s.engine == 1) const StatusPill('发动机运转', color: AppColors.orange, small: true),
          StatusPill(s.rpaRspaReady ? '直进直出就绪' : (s.rpaParkInActive ? '泊入进行中' : (s.rpaArmed ? '遥控泊车已激活' : '未激活')),
              color: s.rpaArmed ? AppColors.green : AppColors.tertiary, small: true),
          if (s.rssi != 0) StatusPill('信号 ${s.rssi} dBm', color: AppColors.secondary, small: true),
        ]),
      ]),
    );
  }

  Widget _telemetryCard(BleStatus s) {
    Widget cell(String label, String value, {Color? color}) => Expanded(
          child: Column(children: [
            Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: color ?? AppColors.label, letterSpacing: -0.3)),
            const SizedBox(height: 2),
            Text(label, style: const TextStyle(fontSize: 11, color: AppColors.secondary, fontWeight: FontWeight.w500)),
          ]),
        );
    final gear = switch (s.rpaGear) {
      1 => 'P',
      2 => 'R',
      3 => 'N',
      4 => 'D',
      _ => s.rpaGear == 0 ? '—' : '${s.rpaGear}',
    };
    return IosCard(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
      child: Column(children: [
        Row(children: [
          cell('档位', gear),
          cell('车速', '${s.rpaSpeed} km/h', color: s.rpaSpeed > 5 ? AppColors.red : AppColors.label),
          cell('车位类型', s.rpaSlotType == 0 ? '—' : (s.rpaSlotType == 1 ? '垂直' : (s.rpaSlotType == 2 ? '平行' : '${s.rpaSlotType}'))),
          cell('转向角', '${(s.rpaSteer / 10).toStringAsFixed(1)}°'),
        ]),
        if (s.rpaPdc.isNotEmpty && s.rpaPdc.any((v) => v > 0)) ...[
          const SizedBox(height: 14),
          Container(height: 0.6, color: AppColors.separator),
          const SizedBox(height: 12),
          _pdcRow(s.rpaPdc),
        ],
      ]),
    );
  }

  Widget _pdcRow(List<int> pdc) {
    // 12 雷达：前 6 后 6（0..5 前，6..11 后）
    Widget bar(int v, {required bool flip}) {
      final active = v > 0;
      final Color c = v <= 2 ? AppColors.red : (v <= 5 ? AppColors.orange : AppColors.green);
      return Container(
        width: 8,
        height: 26,
        alignment: flip ? Alignment.bottomCenter : Alignment.topCenter,
        child: Container(
          width: 8,
          height: active ? (8 + v.clamp(0, 4) * 4.5).toDouble().clamp(8.0, 26.0) : 4,
          decoration: BoxDecoration(
            color: active ? c : AppColors.fill,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
      );
    }

    return Column(children: [
      Text('雷达距离 (前)', style: AppText.caption.copyWith(color: AppColors.tertiary)),
      const SizedBox(height: 4),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 5; i >= 0; i--) ...[
          bar(pdc.length > i ? pdc[i] : 0, flip: false),
          const SizedBox(width: 4),
        ],
      ]),
      const SizedBox(height: 6),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 6; i < 12; i++) ...[
          bar(pdc.length > i ? pdc[i] : 0, flip: true),
          const SizedBox(width: 4),
        ],
      ]),
      const SizedBox(height: 4),
      Text('雷达距离 (后)', style: AppText.caption.copyWith(color: AppColors.tertiary)),
    ]);
  }

  Widget _holdCard(BleStatus s) {
    final ready = s.rpaRspaReady;
    return IosCard(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(
            child: Text('直进直出 · 长按移动', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.label)),
          ),
          StatusPill(ready ? '就绪' : '等待就绪', color: ready ? AppColors.green : AppColors.tertiary, small: true),
        ]),
        const SizedBox(height: 4),
        Text('按住前进 / 后退移动车辆，松手即停。车辆只在 10 米范围内低速移动。',
            style: AppText.caption.copyWith(height: 1.45)),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: _HoldButton(
              label: '后退',
              icon: CupertinoIcons.arrow_down,
              color: AppColors.blueGrey,
              active: _holdActive && s.rpaHoldDir < 0,
              onHoldStart: () => _holdStart(-1),
              onHoldEnd: _holdStop,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _HoldButton(
              label: '前进',
              icon: CupertinoIcons.arrow_up,
              color: AppColors.accent,
              active: _holdActive && s.rpaHoldDir > 0,
              onHoldStart: () => _holdStart(1),
              onHoldEnd: _holdStop,
            ),
          ),
        ]),
      ]),
    );
  }
}

/// 长按按钮：按下开始、松开停止（PointerDown/Up/Cancel）
class _HoldButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final bool active;
  final VoidCallback onHoldStart;
  final VoidCallback onHoldEnd;
  const _HoldButton({
    required this.label,
    required this.icon,
    required this.color,
    this.active = false,
    required this.onHoldStart,
    required this.onHoldEnd,
  });

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => onHoldStart(),
      onPointerUp: (_) => onHoldEnd(),
      onPointerCancel: (_) => onHoldEnd(),
      child: Container(
        height: 74,
        decoration: BoxDecoration(
          color: active ? color : color.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 24, color: active ? Colors.white : color),
          const SizedBox(height: 3),
          Text(label,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: active ? Colors.white : color)),
          Text('长按', style: TextStyle(fontSize: 10, color: (active ? Colors.white : color).withValues(alpha: .75))),
        ]),
      ),
    );
  }
}
