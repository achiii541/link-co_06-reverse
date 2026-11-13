import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/gric.dart';
import 'core/token.dart';
import 'data/car_status.dart';
import 'ui/account_page.dart';
import 'ui/login_page.dart';

// ===== 配色（延续半成品的领克暗色系）=====
const bg = Color(0xFF000000);
const cardC = Color(0xFF1A1A1E);
const cardC2 = Color(0xFF202026);
const borderC = Color(0xFF2A2A30);
const textPri = Color(0xFFF5F5F7);
const textSec = Color(0xFF8E8E93);
const textTri = Color(0xFF636366);
const accentC = Color(0xFF9EB1C7);
const greenC = Color(0xFF7FB77E);
const orangeC = Color(0xFFD0A06A);
const redC = Color(0xFFC76A6A);

void main() {
  runApp(const LynkApp());
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));
}

class LynkApp extends StatelessWidget {
  const LynkApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '领克 06',
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: bg,
        appBarTheme: const AppBarTheme(
          backgroundColor: bg,
          elevation: 0,
          titleTextStyle: TextStyle(color: textPri, fontSize: 17, fontWeight: FontWeight.w600),
        ),
      ),
      debugShowCheckedModeBanner: false,
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final _tokens = TokenStore();
  late final GricClient _client;
  CarStatus? _st;
  VehicleInfo? _car;
  bool _loading = false;
  String? _error;
  String? _tokenExpLabel;
  bool _ssoLoggedIn = false;
  Timer? _timer;

  Future<void> _updateSsoState() async {
    final sso = await _tokens.hasSsoSession();
    if (mounted) setState(() => _ssoLoggedIn = sso);
  }

  Future<void> _openLogin() async {
    final sso = await _tokens.hasSsoSession();
    if (sso) {
      // 已登录 → 账号页
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => AccountPage(tokens: _tokens, onChanged: () async {
            await _updateSsoState();
            await _updateExpLabel();
            await _refresh();
          })));
    } else {
      // 未登录 → 登录页
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => LoginPage(tokens: _tokens, onLoggedIn: () async {
            await _updateSsoState();
            await _updateExpLabel();
            await _refresh();
          })));
    }
    await _updateSsoState();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _client = GricClient(_tokens);
    _bootstrap();
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 回前台时自动尝试剪贴板导入（复制新 JWT → 切回 App 即生效）
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _maybeImportClipboard();
  }

  Future<void> _maybeImportClipboard() async {
    final ok = await _tokens.importFromClipboard();
    if (ok) await _updateExpLabel();
  }

  Future<void> _updateExpLabel() async {
    final jwt = await _tokens.currentJwt();
    if (mounted) setState(() => _tokenExpLabel = TokenStore.expiryLabel(jwt));
  }

  Future<void> _bootstrap() async {
    _tokens.mintClient = (code) => _client.mintGricJwt(code); // 返回完整会话 data
    _tokens.mintRefresh = (rt) => _client.refreshByRefreshToken(rt);
    await _tokens.tryRootRead();
    await _tokens.importFromClipboard();
    await _tokens.refreshSsoSession();
    await _tokens.refreshGric();
    await _updateSsoState();
    await _updateExpLabel();
    await _refresh();
    _client.fetchVehicleInfo().then((v) {
      if (v != null && mounted) setState(() => _car = VehicleInfo.fromJson(v));
    });
  }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() { _loading = true; _error = null; });
    try {
      final data = await _client.fetchStatus();
      if (mounted) setState(() => _st = CarStatus.fromJson(data));
    } on GricAuthException catch (e) {
      if (mounted) setState(() => _error = e.msg);
    } on GricException catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } catch (e) {
      if (mounted) setState(() => _error = '网络错误: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _refreshToken() async {
    // 1) GRIC refreshToken 自主续期（主链路，任何手机可用）
    // 2) root 双提取官方 App 登录态（root 机增强）
    // 3) 剪贴板兜底
    var gricOk = await _tokens.refreshGric();
    var rootOk = false;
    if (!gricOk) rootOk = await _tokens.tryRootRead() != null;
    var clipOk = false;
    if (!gricOk && !rootOk) clipOk = await _tokens.importFromClipboard();
    await _updateExpLabel();
    if (mounted) {
      final msg = gricOk
          ? '已通过 refreshToken 自主续期'
          : rootOk
              ? '已从官方 App 提取登录态（含 refreshToken）'
              : clipOk
                  ? '已导入剪贴板登录态'
                  : '续期失败${_tokens.lastRootError == null ? '' : '（root: ${_tokens.lastRootError}）'}，稍后再试或重新登录';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: cardC2,
        content: Text(msg, style: const TextStyle(color: textPri)),
      ));
    }
    _refresh();
  }

  // ===== 车控：确认 → 下发 → 轮询 sessionId =====
  String _cmdMsg = '';
  bool _cmdBusy = false;

  Future<void> _runCommand(CarCommand cmd) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: cardC,
        title: Text(cmd.label, style: const TextStyle(color: textPri)),
        content: Text(cmd.confirmText,
            style: TextStyle(color: cmd.dangerous ? orangeC : textSec)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: cmd.dangerous ? redC : accentC),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('执行', style: TextStyle(color: Colors.black)),
          ),
        ],
      ),
    );
    if (ok != true) return;

    setState(() { _cmdBusy = true; _cmdMsg = '${cmd.label}：指令下发中…'; });
    try {
      final sid = await _client.sendCommand(cmd.serviceId, command: cmd.command);
      if (sid.isEmpty) {
        setState(() => _cmdMsg = '${cmd.label}：已受理');
      } else {
        setState(() => _cmdMsg = '${cmd.label}：已下发，等待车辆执行…');
        for (var i = 0; i < 10; i++) {
          await Future.delayed(const Duration(seconds: 3));
          if (!mounted) return;
          final status = await _client.queryProcess(sid);
          if (status != 0) {
            setState(() => _cmdMsg = '${cmd.label}：执行完成（status=$status）');
            break;
          }
          if (i == 9) setState(() => _cmdMsg = '${cmd.label}：车辆响应中，稍后自动刷新车况');
        }
      }
      await Future.delayed(const Duration(seconds: 5));
      await _refresh();
    } on GricAuthException catch (e) {
      setState(() => _cmdMsg = '${cmd.label}：${e.msg}');
    } on GricException catch (e) {
      setState(() => _cmdMsg = '${cmd.label}：$e');
    } catch (e) {
      setState(() => _cmdMsg = '${cmd.label}：网络错误 $e');
    } finally {
      if (mounted) setState(() => _cmdBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = _st;
    return Scaffold(
      appBar: AppBar(
        title: const Text('领克 06'),
        actions: [
          IconButton(
            tooltip: '账号登录 / 状态',
            icon: Icon(
                _ssoLoggedIn ? Icons.account_circle_rounded : Icons.login_rounded,
                size: 21, color: _ssoLoggedIn ? accentC : textSec),
            onPressed: _openLogin,
          ),
          IconButton(
            tooltip: '刷新登录态（root 读取官方 App）',
            icon: const Icon(Icons.key_rounded, size: 20, color: textSec),
            onPressed: _refreshToken,
          ),
          IconButton(
            icon: _loading
                ? const SizedBox(width: 18, height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: accentC))
                : const Icon(Icons.refresh_rounded, size: 22, color: textPri),
            onPressed: _loading ? null : _refresh,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        color: accentC,
        backgroundColor: cardC,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
          children: [
            if (_error != null) _errorCard(),
            if (st != null) ...[
              _statusHeader(st),
              const SizedBox(height: 14),
              _fuelCard(st),
              const SizedBox(height: 14),
              _statGrid(st),
              const SizedBox(height: 14),
              _climateCard(st),
              const SizedBox(height: 14),
              _doorsCard(st),
              const SizedBox(height: 14),
              _tyreCard(st),
              const SizedBox(height: 14),
              _detailCard(st),
            ] else if (_error == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 120),
                child: Center(child: CircularProgressIndicator(color: accentC)),
              ),
            if (_cmdMsg.isNotEmpty) ...[
              const SizedBox(height: 14),
              _cmdCard(),
            ],
            const SizedBox(height: 14),
            _controlPanel(),
            if (_tokenExpLabel != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text('登录态有效期至 $_tokenExpLabel（过期后：提取新JWT复制→回本App自动导入，或点右上角钥匙）',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: textTri, fontSize: 11)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _errorCard() => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: redC.withValues(alpha: .08), borderRadius: BorderRadius.circular(14),
          border: Border.all(color: redC.withValues(alpha: .3)),
        ),
        child: Row(children: [
          const Icon(Icons.error_outline_rounded, color: redC, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(_error ?? '', style: const TextStyle(color: textPri, fontSize: 13))),
          TextButton(
            onPressed: () async {
              final ok = await _tokens.importFromClipboard();
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                behavior: SnackBarBehavior.floating,
                backgroundColor: cardC2,
                content: Text(ok ? '已导入新登录态' : '剪贴板没有有效的 JWT（先复制再点）',
                    style: const TextStyle(color: textPri)),
              ));
              if (ok) { await _updateExpLabel(); _refresh(); }
            },
            child: const Text('粘贴Token', style: TextStyle(color: accentC)),
          ),
        ]),
      );

  Widget _statusHeader(CarStatus st) {
    final locked = st.allLocked;
    final color = st.anyOpen ? orangeC : (locked ? greenC : orangeC);
    final label = st.anyOpen
        ? (st.trunkOpen ? '后备箱开启' : st.hoodOpen ? '引擎盖开启' : '车门开启')
        : (locked ? '已锁车' : '未全锁');
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_car != null) ...[
            Text(_car!.plateNo.isEmpty ? _car!.modelName : '${_car!.modelName} · ${_car!.plateNo}',
                style: const TextStyle(color: textPri, fontSize: 13)),
            Text('${_car!.seriesName} · ${_car!.colorName}',
                style: const TextStyle(color: textTri, fontSize: 11)),
            const SizedBox(height: 8),
          ],
          Wrap(spacing: 6, runSpacing: 6, children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(6)),
              child: Text(label, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
            ),
            if (st.preClimateActive)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: accentC.withValues(alpha: .15), borderRadius: BorderRadius.circular(6)),
                child: const Text('远程空调运行中',
                    style: TextStyle(color: accentC, fontSize: 12, fontWeight: FontWeight.w600)),
              ),
            if (st.engineRunning)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: greenC.withValues(alpha: .12), borderRadius: BorderRadius.circular(6)),
                child: const Text('发动机运转',
                    style: TextStyle(color: greenC, fontSize: 12, fontWeight: FontWeight.w600)),
              ),
          ]),
          const SizedBox(height: 8),
          Text(st.updatedAt != null ? '车况更新 $_fmtTime' : '',
              style: const TextStyle(color: textTri, fontSize: 11)),
        ]),
      ),
      if (_car != null && _car!.imageUrl.isNotEmpty)
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.network(_car!.imageUrl, width: 110, height: 66, fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) => const SizedBox(width: 110)),
        ),
    ]);
  }

  String get _fmtTime {
    final t = _st?.updatedAt;
    if (t == null) return '';
    return '${t.month}-${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  Widget _fuelCard(CarStatus st) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: cardC, borderRadius: BorderRadius.circular(18)),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('燃油', style: TextStyle(color: textSec, fontSize: 12)),
              const SizedBox(height: 6),
              Text('${st.fuelLevel.toStringAsFixed(1)} L',
                  style: const TextStyle(color: textPri, fontSize: 34, fontWeight: FontWeight.w300)),
              const SizedBox(height: 6),
              Text('油箱 51L · ${st.fuelPct.toStringAsFixed(0)}%',
                  style: const TextStyle(color: textTri, fontSize: 11)),
            ]),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('续航', style: TextStyle(color: textSec, fontSize: 12)),
              const SizedBox(height: 6),
              Text('${st.distanceToEmpty}',
                  style: const TextStyle(color: textPri, fontSize: 34, fontWeight: FontWeight.w300)),
              const SizedBox(height: 6),
              Text('km · 均耗 ${st.avgFuelConsumption.toStringAsFixed(1)}L/100km',
                  style: const TextStyle(color: textTri, fontSize: 11)),
            ]),
          ),
        ]),
      );

  Widget _statGrid(CarStatus st) {
    Widget tile(String label, String value, String sub, {Color? valueColor}) => Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: cardC, borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(color: textSec, fontSize: 11)),
            const SizedBox(height: 6),
            Text(value,
                style: TextStyle(color: valueColor ?? textPri, fontSize: 20, fontWeight: FontWeight.w500)),
            if (sub.isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 3),
                  child: Text(sub, style: const TextStyle(color: textTri, fontSize: 10))),
          ]),
        );
    return Column(children: [
      Row(children: [
        Expanded(child: tile('总里程', st.odometer.toStringAsFixed(0), 'km')),
        const SizedBox(width: 10),
        Expanded(child: tile('电瓶', st.voltage.toStringAsFixed(1), 'V',
            valueColor: st.voltage < 11.8 ? redC : (st.voltage < 12.4 ? orangeC : greenC))),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: tile('水温',
            st.coolantTemp < -30 ? '—' : '${st.coolantTemp.toStringAsFixed(0)}°',
            st.coolantTemp < -30 ? '车辆休眠' : '°C',
            valueColor: st.coolantTemp > 105 ? redC : null)),
        const SizedBox(width: 10),
        Expanded(child: tile('车内温度',
            st.interiorTemp < -30 ? '—' : '${st.interiorTemp.toStringAsFixed(0)}°',
            st.interiorTemp < -30 ? '车辆休眠' : '°C')),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: tile('车内 PM2.5', '${st.interiorPm25}', 'μg/m³',
            valueColor: st.interiorPm25 > 75 ? orangeC : greenC)),
        const SizedBox(width: 10),
        Expanded(child: tile('保养', '${st.daysToService}天',
            '或 ${st.distanceToService} km',
            valueColor: st.daysToService <= 3 ? orangeC : null)),
      ]),
    ]);
  }

  Widget _climateCard(CarStatus st) {
    const heatPos = ['主驾', '副驾', '左后', '右后'];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: cardC, borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(
            child: Text('空调 / 座舱', style: TextStyle(color: textPri, fontSize: 14, fontWeight: FontWeight.w600)),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: (st.preClimateActive ? accentC : cardC2),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(st.preClimateActive ? '运行中' : '关闭',
                style: TextStyle(
                    color: st.preClimateActive ? Colors.black : textSec,
                    fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ]),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (var i = 0; i < 4; i++)
            if (st.seatHeatLv[i] > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: accentC.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: accentC.withValues(alpha: .4)),
                ),
                child: Text('${heatPos[i]}座椅加热·${st.seatHeatLv[i]}档',
                    style: const TextStyle(color: accentC, fontSize: 12)),
              ),
          if (st.airCleanOn) _pill('净化器·开', accentC),
          _pill(st.sunroofPos > 5 ? '天窗·开${st.sunroofPos}%' : '天窗·关',
              st.sunroofPos > 5 ? orangeC : textSec),
        ]),
      ]),
    );
  }

  Widget _pill(String label, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: cardC2,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: borderC),
        ),
        child: Text(label, style: TextStyle(color: c, fontSize: 12)),
      );

  Widget _detailCard(CarStatus st) {
    final rows = <List<String>>[
      ['发动机状态', st.engineStatus == 2 ? '运转' : (st.engineStatus == 1 ? '熄火' : '未知(${st.engineStatus})')],
      ['当前车速', '${st.speed.toStringAsFixed(0)} km/h'],
      ['平均车速', '${st.avgSpeed.toStringAsFixed(0)} km/h'],
      ['小计里程1', '${st.tripMeter1.toStringAsFixed(1)} km'],
      ['小计里程2', '${st.tripMeter2.toStringAsFixed(1)} km'],
      ['电子手刹', st.epbOn ? '已拉起' : '未拉起'],
      ['电源模式', 'powerMode=${st.powerMode}'],
      ['机油压力', st.oilPressureWarn ? '⚠ 警告' : '正常'],
      ['玻璃水', st.washerFluidLow ? '⚠ 不足' : '充足'],
      ['定位', st.latitude != 0
          ? '${st.latitude.toStringAsFixed(4)}, ${st.longitude.toStringAsFixed(4)}${st.posTrusted ? '（可信）' : ''}'
          : '—'],
    ];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: cardC, borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('全部数据', style: TextStyle(color: textPri, fontSize: 14, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Text(r[0], style: const TextStyle(color: textTri, fontSize: 12)),
              const Spacer(),
              Text(r[1], style: TextStyle(
                  color: r[1].startsWith('⚠') ? orangeC : textPri,
                  fontSize: 12, fontWeight: FontWeight.w500)),
            ]),
          ),
      ]),
    );
  }

  Widget _doorsCard(CarStatus st) {
    const names = ['主驾', '副驾', '左后', '右后'];
    Widget doorChip(int i) {
      final open = st.doorOpen[i];
      final locked = st.doorLocked[i];
      final color = open ? orangeC : (locked ? textSec : redC);
      final label = open ? '${names[i]}·开' : '${names[i]}·${locked ? '锁' : '未锁'}';
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: open ? orangeC.withValues(alpha: .1) : cardC2,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: !open && !locked ? redC.withValues(alpha: .4) : borderC),
        ),
        child: Text(label, style: TextStyle(color: color, fontSize: 12)),
      );
    }
    Widget extraChip(String label, bool abnormal, Color c) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: abnormal ? c.withValues(alpha: .1) : cardC2,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: abnormal ? c.withValues(alpha: .4) : borderC),
          ),
          child: Text(label, style: TextStyle(color: abnormal ? c : textSec, fontSize: 12)),
        );
    final anyWinOpen = st.windowPos.any((v) => v > 5) || st.sunroofPos > 5;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: cardC, borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('门窗状态', style: TextStyle(color: textPri, fontSize: 14, fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (var i = 0; i < 4; i++) doorChip(i),
          extraChip(st.trunkOpen ? '后备箱·开' : (st.trunkLocked ? '后备箱·锁' : '后备箱·未锁'),
              st.trunkOpen || !st.trunkLocked, orangeC),
          extraChip(st.hoodOpen ? '引擎盖·开' : '引擎盖·关', st.hoodOpen, orangeC),
          extraChip(anyWinOpen ? '车窗·有开启' : '车窗·全关', anyWinOpen, orangeC),
        ]),
      ]),
    );
  }

  Widget _tyreCard(CarStatus st) {
    const pos = ['左前', '右前', '左后', '右后'];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: cardC, borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('胎压 kPa', style: TextStyle(color: textPri, fontSize: 14, fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        Row(children: [
          for (var i = 0; i < 4; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(
              child: Column(children: [
                Text(pos[i], style: const TextStyle(color: textTri, fontSize: 11)),
                const SizedBox(height: 4),
                Text(st.tyrePressure[i].toStringAsFixed(0),
                    style: TextStyle(
                        color: st.tyreWarn[i] ||
                                st.tyrePressure[i] < 190 ||
                                st.tyrePressure[i] > 280
                            ? redC
                            : textPri,
                        fontSize: 17,
                        fontWeight: FontWeight.w500)),
              ]),
            ),
          ],
        ]),
      ]),
    );
  }

  Widget _cmdCard() => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: cardC, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          if (_cmdBusy)
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: accentC))
          else
            const Icon(Icons.verified_rounded, size: 16, color: accentC),
          const SizedBox(width: 10),
          Expanded(child: Text(_cmdMsg, style: const TextStyle(color: textSec, fontSize: 12))),
        ]),
      );

  Widget _controlPanel() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(
            padding: EdgeInsets.only(left: 2, bottom: 10),
            child: Text('远程控制', style: TextStyle(color: textPri, fontSize: 14, fontWeight: FontWeight.w600))),
        Row(children: [
          for (var i = 0; i < 4; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(child: _ctlBtn(kCommands[i])),
          ],
        ]),
        const SizedBox(height: 10),
        Row(children: [
          for (var i = 4; i < kCommands.length; i++) ...[
            if (i > 4) const SizedBox(width: 8),
            Expanded(child: _ctlBtn(kCommands[i])),
          ],
        ]),
      ]);

  Widget _ctlBtn(CarCommand cmd) {
    final main = cmd.serviceId == 'RDL' || cmd.serviceId == 'RES' && cmd.command == null;
    final hot = cmd.serviceId == 'RPC'; // 开空调高亮
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: main ? accentC : (hot ? accentC.withValues(alpha: .25) : cardC),
        foregroundColor: main ? Colors.black : textPri,
        disabledBackgroundColor: main ? accentC.withValues(alpha: .4) : cardC2,
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        side: main ? null : const BorderSide(color: borderC),
      ),
      onPressed: _cmdBusy ? null : () => _runCommand(cmd),
      child: Text(cmd.label,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
    );
  }
}
