import 'dart:async';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../core/dk_ble.dart';
import '../core/dk_bridge.dart';
import '../core/dk_cloud.dart';
import '../core/token.dart';
import 'theme.dart';

/// 蓝牙钥匙页：用云端拉取的本车蓝牙钥匙凭证，在 App 内直连车辆 BLE
/// 完成数字钥匙握手与解闭锁控制（不依赖官方 App 的通知栏或 SDK）。
class DkKeyPage extends StatefulWidget {
  const DkKeyPage({super.key});

  @override
  State<DkKeyPage> createState() => _DkKeyPageState();
}

class _DkKeyPageState extends State<DkKeyPage> with WidgetsBindingObserver {
  final TokenStore _tokens = TokenStore();
  DkStatus _dk = const DkStatus();
  BleStatus _ble = const BleStatus();
  bool _hasKey = false;
  bool _fetching = false;
  String _msg = '';
  Color _msgColor = AppColors.secondary;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _poll = Timer.periodic(const Duration(milliseconds: 400), (_) => _tick());
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final hasKey = await DkCloud.hasKey();
    final dk = await DkBridge.status();
    final ble = await DkBle.status();
    if (!mounted) return;
    setState(() {
      _hasKey = hasKey;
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

  Future<void> _fetchKey() async {
    if (_fetching) return;
    setState(() => _fetching = true);
    final appToken = await _tokens.getAppToken();
    if (appToken == null || appToken.isEmpty) {
      setState(() => _fetching = false);
      _setMsg('尚未登录领克账号，请先到「我的」页登录。', AppColors.orange);
      return;
    }
    try {
      if (!await DkCloud.hasSession()) {
        await DkCloud.loginWithSsoToken(appToken);
      }
    } catch (_) {
      try {
        await DkCloud.loginWithSsoToken(appToken);
      } catch (e2) {
        setState(() => _fetching = false);
        _setMsg('换取车控会话失败：$e2', AppColors.orange);
        return;
      }
    }
    final err = await DkCloud.fetchDigitalKey();
    if (mounted) setState(() => _fetching = false);
    if (err == null) {
      _setMsg('已获取本车蓝牙钥匙凭证', AppColors.green);
    } else {
      _setMsg(err, AppColors.orange);
    }
    await _load();
  }

  Future<void> _connect() async {
    if (_dk.bluetooth != 'on') {
      await DkBridge.enableBluetooth();
      await Future.delayed(const Duration(milliseconds: 500));
    }
    if (!_dk.blePermitted) {
      await DkBridge.requestBlePermissions();
      await Future.delayed(const Duration(milliseconds: 400));
      await _load();
    }
    if (_dk.bluetooth != 'on') {
      _setMsg('请先开启手机蓝牙', AppColors.orange);
      return;
    }
    final key = await DkCloud.loadKey();
    final r = await DkBle.start(key);
    if (!r.ok) {
      _setMsg(r.reason.isEmpty ? '启动失败' : r.reason, AppColors.orange);
    } else {
      _setMsg('正在扫描车辆蓝牙并鉴权…请靠近车辆', AppColors.secondary);
    }
  }

  Future<void> _control(int cmd, String label) async {
    final r = await DkBle.control(cmd);
    if (r.ok) {
      _setMsg('已发送$label指令', AppColors.green);
    } else {
      _setMsg(r.reason.isEmpty ? '$label失败' : r.reason, AppColors.orange);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _ble;
    final connected = s.ready;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(CupertinoIcons.chevron_back, size: 24),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('蓝牙钥匙'),
        actions: [
          if (connected)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Center(child: StatusPill('已连接', color: AppColors.green, small: true)),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        physics: const BouncingScrollPhysics(),
        children: [
          _hero(s),
          const SizedBox(height: 16),
          _statusCard(s),
          const SizedBox(height: 16),
          if (!_hasKey)
            PrimaryButton(
              _fetching ? '正在从云端获取蓝牙钥匙…' : '获取本车蓝牙钥匙',
              icon: _fetching ? null : CupertinoIcons.lock_shield_fill,
              loading: _fetching,
              onPressed: _fetching ? null : _fetchKey,
              height: 54,
            )
          else if (!connected)
            PrimaryButton(
              _scanning(s) ? '正在扫描并连接车辆蓝牙…' : '连接车辆蓝牙',
              icon: _scanning(s) ? null : CupertinoIcons.link,
              loading: _scanning(s),
              color: AppColors.green,
              onPressed: _scanning(s) ? null : _connect,
              height: 54,
            )
          else
            _keyPad(s),
          if (_msg.isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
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
                    child: Text(_msg,
                        style: TextStyle(fontSize: 12.5, color: _msgColor, height: 1.4, fontWeight: FontWeight.w500))),
              ]),
            ),
          ],
          const SizedBox(height: 16),
          _helpCard(),
        ],
      ),
    );
  }

  bool _scanning(BleStatus s) => s.state == 'scanning' || s.state == 'connecting' || s.state == 'handshaking';

  Widget _hero(BleStatus s) {
    final ready = s.ready;
    final scanning = _scanning(s);
    final color = ready ? AppColors.green : (scanning ? AppColors.accent : AppColors.orange);
    final title = ready ? '蓝牙钥匙已连接' : (scanning ? '正在连接车辆蓝牙…' : '准备连接车辆');
    return IosCard(
      padding: const EdgeInsets.all(18),
      child: Row(children: [
        Container(
          width: 58,
          height: 58,
          decoration: BoxDecoration(color: color.withValues(alpha: .12), shape: BoxShape.circle),
          child: Icon(CupertinoIcons.lock_shield_fill, size: 28, color: color),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.label)),
            const SizedBox(height: 4),
            Text(
              s.message.isNotEmpty ? s.message : (ready ? '可无钥匙解锁 / 上锁，也可进行遥控泊车' : '在 App 内直连车辆蓝牙，无需官方 App'),
              style: AppText.sub.copyWith(height: 1.35),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _statusCard(BleStatus s) {
    Widget row(IconData icon, Color color, String title, String value, {Color? valueColor}) => Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 10),
            Expanded(
                child: Text(title,
                    style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, color: AppColors.label))),
            Text(value, style: TextStyle(fontSize: 13.5, color: valueColor ?? AppColors.secondary)),
          ]),
        );
    return IosCard(
      padding: EdgeInsets.zero,
      child: Column(children: [
        row(CupertinoIcons.checkmark_seal_fill, _hasKey ? AppColors.green : AppColors.orange, '蓝牙钥匙凭证',
            _hasKey ? '已获取' : '未获取', valueColor: _hasKey ? AppColors.green : AppColors.orange),
        const Divider(height: 1),
        row(CupertinoIcons.wifi, _dk.bluetooth == 'on' ? AppColors.green : AppColors.orange, '手机蓝牙',
            _dk.bluetooth == 'on' ? '已开启' : '未开启', valueColor: _dk.bluetooth == 'on' ? AppColors.green : AppColors.orange),
        const Divider(height: 1),
        row(CupertinoIcons.antenna_radiowaves_left_right, s.ready ? AppColors.green : AppColors.tertiary, '车辆连接',
            s.ready ? '已连接' : (s.state == 'error' ? '失败' : '未连接'),
            valueColor: s.ready ? AppColors.green : AppColors.secondary),
      ]),
    );
  }

  Widget _keyPad(BleStatus s) {
    Widget btn(String label, IconData icon, Color color, bool filled, int? cmd) => Expanded(
          child: Material(
            color: filled ? color : AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: cmd == null ? null : () => _control(cmd, label),
              child: SizedBox(
                height: 54,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(icon, size: 18, color: filled ? Colors.white : color),
                  const SizedBox(width: 7),
                  Text(label,
                      style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: filled ? Colors.white : AppColors.label)),
                ]),
              ),
            ),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SectionHeader('蓝牙控车', padding: EdgeInsets.fromLTRB(4, 0, 4, 8)),
      Row(children: [
        btn('解锁', CupertinoIcons.lock_open_fill, AppColors.green, true, 2),
        const SizedBox(width: 12),
        btn('上锁', CupertinoIcons.lock_fill, AppColors.label, false, 1),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        btn('开后备箱', CupertinoIcons.archivebox_fill, AppColors.orange, false, 6),
        const SizedBox(width: 12),
        btn('寻车', CupertinoIcons.speaker_3_fill, AppColors.indigo, false, 7),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        btn('开窗', CupertinoIcons.arrow_up_arrow_down, AppColors.teal, false, 4),
        const SizedBox(width: 12),
        btn('关窗', CupertinoIcons.arrow_up_arrow_down, AppColors.teal, false, 3),
      ]),
    ]);
  }

  Widget _helpCard() => IosCard(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(CupertinoIcons.info_circle_fill, size: 17, color: AppColors.secondary),
            const SizedBox(width: 6),
            Text('说明', style: AppText.headline.copyWith(fontSize: 14.5)),
          ]),
          const SizedBox(height: 10),
          Text(
            '蓝牙钥匙凭证（通信密钥 / 身份密钥 / 数字钥匙）会用你已登录的领克账号从云端获取，之后本 App 直接与车辆蓝牙完成数字钥匙握手与控车，不再依赖官方 App。\n\n'
            '前提：该领克账号已在官方 App 开通过蓝牙钥匙（首次需在车旁完成绑定）。',
            style: AppText.sub.copyWith(fontSize: 12.5, height: 1.6),
          ),
        ]),
      );
}
