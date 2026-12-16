import 'dart:async';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/gric.dart';
import 'core/token.dart';
import 'data/car_status.dart';
import 'ui/account_page.dart';
import 'ui/login_page.dart';
import 'ui/car_widgets.dart' show showIosConfirmDialog;
import 'ui/dk_key_page.dart';
import 'ui/rpa_page.dart';
import 'ui/status_tab.dart';
import 'ui/theme.dart';
import 'ui/vehicle_tab.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: AppColors.surface,
    systemNavigationBarIconBrightness: Brightness.dark,
  ));
  runApp(const LynkApp());
}

class LynkApp extends StatelessWidget {
  const LynkApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '领克 06',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      scrollBehavior: const NoGlowScrollBehavior(),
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
  int _tab = 0;
  int _vehicleGen = 0; // 每次切回车辆页 +1 → VehicleTab 重建（车模重新加载）
  int _statusGen = 0; // 每次切到车况页 +1 → StatusTab 重建（数据动画重播）
  bool _foreground = true; // 是否在前台：后台不刷新（后台常无网络，避免 DNS 失败污染错误态）

  // 车控状态
  String _cmdMsg = '';
  bool _cmdBusy = false;
  VehicleCaps? _caps;

  Future<void> _updateSsoState() async {
    final sso = await _tokens.hasSsoSession();
    if (mounted) setState(() => _ssoLoggedIn = sso);
  }

  Future<void> _openLogin() async {
    final sso = await _tokens.hasSsoSession();
    if (sso) {
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => AccountPage(tokens: _tokens, onChanged: () async {
                await _updateSsoState();
                await _updateExpLabel();
                await _refresh();
              })));
    } else {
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
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => _refresh(silent: true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 前后台切换：回前台时尝试剪贴板导入并静默刷新车况；进后台停掉刷新
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
      _maybeImportClipboard();
      // 切回前台时静默刷新一次，保持车况新鲜（失败不弹错）
      _refresh(silent: true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _foreground = false;
    }
  }

  Future<void> _maybeImportClipboard() async {
    final ok = await _tokens.importFromClipboard();
    if (ok) {
      await _updateExpLabel();
      _refresh(silent: true);
    }
  }

  /// 把网络异常转成人话，避免把 SocketException 堆栈直接甩到界面上
  String _friendlyError(Object e) {
    final s = e.toString();
    if (s.contains('Failed host lookup') || s.contains('SocketException') || s.contains('ClientException')) {
      return '网络连接不可用，请检查网络后重试';
    }
    if (s.contains('TimeoutException')) {
      return '请求超时，请稍后重试';
    }
    return '网络错误：$e';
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
    _client.fetchCapabilities().then((c) {
      if (c != null && mounted) setState(() => _caps = VehicleCaps(c));
    });
  }

  Future<void> _refresh({bool silent = false}) async {
    // 后台不刷新：避免系统断网/限网时 DNS 解析失败，把错误态留给前台看到
    if (!_foreground && silent) return;
    if (_loading) return;
    if (mounted) {
      setState(() {
        _loading = true;
        if (!silent) _error = null;
      });
    }
    try {
      final data = await _client.fetchStatus();
      if (mounted) {
        setState(() {
          _st = CarStatus.fromJson(data);
          _error = null;
        });
      }
    } on GricAuthException catch (e) {
      // 鉴权失败属于需要用户处理的错误，始终提示
      if (mounted) setState(() => _error = e.msg);
    } on GricException catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } catch (e) {
      if (mounted) {
        // 静默刷新失败不覆盖界面：保留已有车况，不弹网络错误横幅
        if (!silent) setState(() => _error = _friendlyError(e));
      }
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
        backgroundColor: const Color(0xFF1C1C1E),
        content: Text(msg, style: const TextStyle(color: Colors.white)),
      ));
    }
    _refresh(silent: true);
  }

  // ===== 车控：确认 → 下发 → 轮询 sessionId =====
  Future<void> _runCommand(CarCommand cmd) async {
    // 自动泊车：蓝牙数字钥匙链路，跳转专用页
    if (cmd.kind == 'rpa') {
      final ok = await showIosConfirmDialog(
        context,
        title: '自动泊车（RPA）',
        message: cmd.confirmText,
        confirm: '前往',
      );
      if (ok != true || !mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => RpaPage(hasCapability: _caps?.hasRpa ?? true),
      ));
      return;
    }
    final ok = await showIosConfirmDialog(
      context,
      title: cmd.label,
      message: cmd.confirmText,
      confirm: '执行',
      destructive: cmd.dangerous,
    );
    if (ok != true) return;

    if (mounted) {
      setState(() {
        _cmdBusy = true;
        _cmdMsg = '${cmd.label}：指令下发中…';
      });
    }
    try {
      final String sid;
      if (cmd.kind == 'rapidHeat') {
        sid = await _client.rapidHeat();
      } else if (cmd.kind == 'rapidCool') {
        sid = await _client.rapidCool();
      } else {
        sid = await _client.sendCommand(cmd.serviceId, command: cmd.command);
      }
      if (sid.isEmpty) {
        if (mounted) setState(() => _cmdMsg = '${cmd.label}：已受理');
      } else {
        if (mounted) setState(() => _cmdMsg = '${cmd.label}：已下发，等待车辆执行…');
        for (var i = 0; i < 10; i++) {
          await Future.delayed(const Duration(seconds: 3));
          if (!mounted) return;
          final status = await _client.queryProcess(sid);
          if (status != 0) {
            if (mounted) setState(() => _cmdMsg = '${cmd.label}：执行完成');
            break;
          }
          if (i == 9 && mounted) setState(() => _cmdMsg = '${cmd.label}：车辆响应中，稍后自动刷新车况');
        }
      }
      await Future.delayed(const Duration(seconds: 5));
      await _refresh(silent: true);
    } on GricAuthException catch (e) {
      if (mounted) setState(() => _cmdMsg = '${cmd.label}：${e.msg}');
    } on GricException catch (e) {
      if (mounted) setState(() => _cmdMsg = '${cmd.label}：$e');
    } catch (e) {
      if (mounted) setState(() => _cmdMsg = '${cmd.label}：网络错误 $e');
    } finally {
      if (mounted) setState(() => _cmdBusy = false);
    }
  }

  Future<void> _openDkKey() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DkKeyPage()));
  }

  Future<void> _openRpa() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => RpaPage(hasCapability: _caps?.hasRpa ?? true),
    ));
  }

  Future<void> _importTokenFromClipboard() async {
    final ok = await _tokens.importFromClipboard();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? '已导入新登录态' : '剪贴板没有有效的 JWT（先复制再点）'),
    ));
    if (ok) {
      await _updateExpLabel();
      _refresh(silent: true);
    }
  }

  /// 切换底部 tab：重置对应页面 key，让动画/车模重新加载
  void _switchTab(int i) {
    if (_tab == i) return;
    setState(() {
      _tab = i;
      if (i == 0) _vehicleGen++;
      if (i == 1) _statusGen++;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _tab,
          children: [
            VehicleTab(
              key: ValueKey('vehicle_$_vehicleGen'),
              st: _st,
              car: _car,
              loading: _loading,
              error: _error,
              cmdMsg: _cmdMsg,
              cmdBusy: _cmdBusy,
              ssoLoggedIn: _ssoLoggedIn,
              onCommand: _runCommand,
              onRefresh: () => _refresh(),
              onOpenLogin: _openLogin,
              onImportToken: _importTokenFromClipboard,
              onOpenDk: _openDkKey,
              onOpenRpa: _openRpa,
              onOpenStatus: () => _switchTab(1),
            ),
            StatusTab(
              key: ValueKey('status_$_statusGen'),
              st: _st,
              loading: _loading,
              error: _error,
              onRefresh: () => _refresh(),
            ),
            _MeTab(
              ssoLoggedIn: _ssoLoggedIn,
              tokenExpLabel: _tokenExpLabel,
              onOpenAccount: _openLogin,
              onRefreshToken: _refreshToken,
              onImportToken: _importTokenFromClipboard,
              onRefresh: () => _refresh(),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _bottomBar(),
    );
  }

  Widget _bottomBar() {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xF7FFFFFF),
        border: Border(top: BorderSide(color: AppColors.separator, width: 0.6)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 54,
          child: Row(children: [
            _navItem(0, CupertinoIcons.car_fill, '车辆'),
            _navItem(1, CupertinoIcons.chart_bar_alt_fill, '车况'),
            _navItem(2, CupertinoIcons.person_fill, '我的'),
          ]),
        ),
      ),
    );
  }

  Widget _navItem(int i, IconData icon, String label) {
    final active = _tab == i;
    final c = active ? AppColors.accent : AppColors.tertiary;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _switchTab(i),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 22, color: c),
          const SizedBox(height: 2),
          Text(label,
              style: TextStyle(
                  fontSize: 10.5, fontWeight: active ? FontWeight.w600 : FontWeight.w500, color: c, height: 1.1)),
        ]),
      ),
    );
  }
}

/// 「我的」页：账号、登录态、刷新与导入
class _MeTab extends StatelessWidget {
  final bool ssoLoggedIn;
  final String? tokenExpLabel;
  final VoidCallback onOpenAccount;
  final VoidCallback onRefreshToken;
  final VoidCallback onImportToken;
  final Future<void> Function() onRefresh;

  const _MeTab({
    required this.ssoLoggedIn,
    required this.tokenExpLabel,
    required this.onOpenAccount,
    required this.onRefreshToken,
    required this.onImportToken,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 30),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                const Expanded(
                  child: Text('我的',
                      style: TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                          color: AppColors.label,
                          letterSpacing: -0.8,
                          height: 1.05)),
                ),
                if (ssoLoggedIn)
                  StatusPill('已登录', color: AppColors.green, icon: CupertinoIcons.checkmark_circle_fill, small: true),
              ]),
              const SizedBox(height: 16),
              Material(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.card),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onOpenAccount,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 14, 16),
                    child: Row(children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: ssoLoggedIn
                                ? const [Color(0xFF3C7A67), Color(0xFF1F4A3D)]
                                : const [Color(0xFFB0B0B6), Color(0xFF8E8E93)],
                          ),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(CupertinoIcons.person_fill, size: 24, color: Colors.white),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(ssoLoggedIn ? '账号与登录会话' : '登录领克账号',
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.label)),
                          const SizedBox(height: 3),
                          Text(
                            ssoLoggedIn
                                ? (tokenExpLabel != null ? '登录态有效期至 ' + tokenExpLabel! : '已登录，点击查看账号详情')
                                : '登录后可使用云车控与更多功能',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5, color: AppColors.secondary),
                          ),
                        ]),
                      ),
                      const SizedBox(width: 6),
                      const Icon(CupertinoIcons.chevron_right, size: 16, color: AppColors.tertiary),
                    ]),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              IosCard(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(color: AppColors.teal.withValues(alpha: .12), shape: BoxShape.circle),
                      child: const Icon(CupertinoIcons.lock_fill, size: 14, color: AppColors.teal),
                    ),
                    const SizedBox(width: 9),
                    const Expanded(
                        child: Text('登录态',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.label))),
                    Text(tokenExpLabel ?? '—',
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.secondary)),
                  ]),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                        child: _actionChip(
                            icon: CupertinoIcons.arrow_clockwise, label: '续期登录态', onTap: onRefreshToken)),
                    const SizedBox(width: 10),
                    Expanded(
                        child: _actionChip(
                            icon: CupertinoIcons.doc_on_doc, label: '导入 Token', onTap: onImportToken)),
                  ]),
                  const SizedBox(height: 10),
                  Text('续期顺序：refreshToken 自主续期 → root 读取官方 App → 剪贴板 Token。凭证仅保存在本机。',
                      style: AppText.caption.copyWith(height: 1.5)),
                ]),
              ),
              const SizedBox(height: 20),
              IosCard(
                padding: EdgeInsets.zero,
                child: Column(children: [
                  SettingRow(
                    icon: CupertinoIcons.car_detailed,
                    iconBg: AppColors.label,
                    title: '车辆',
                    value: '领克 06 Remix Hero',
                  ),
                  SettingRow(
                    icon: CupertinoIcons.info_circle_fill,
                    iconBg: AppColors.secondary,
                    title: '应用',
                    value: '自用 · 本地凭证',
                    showDivider: false,
                  ),
                ]),
              ),
              const SizedBox(height: 18),
              Center(
                child: Text('仅用于本人车辆的互操作研究 · 数据来自官方车联网接口',
                    style: AppText.caption.copyWith(color: AppColors.tertiary)),
              ),
            ]),
          ),
        ),
      ],
    );
  }

  Widget _actionChip({required IconData icon, required String label, required VoidCallback onTap}) {
    return Material(
      color: AppColors.fill,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 15, color: AppColors.label),
            const SizedBox(width: 6),
            Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.label)),
            ),
          ]),
        ),
      ),
    );
  }
}
