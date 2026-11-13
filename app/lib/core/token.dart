import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'appauth.dart';
import 'bundled_token.dart';

/// 凭证中心：
/// - GRIC JWT（调车况/车控）：有效期约 7 天
///   来源顺序：root 读取官方App → SSO 桥铸造（需已登录+appsecret）→ 缓存 → 内置兜底
/// - SSO 会话（app-services token/refreshToken）：refreshToken 约 30 天，可无限续
class TokenStore {
  static const _ch = MethodChannel('lk06/native');
  static const _kGric = 'gric_jwt';
  static const _kGricRefresh = 'gric_refresh';
  static const _kAppToken = 'app_token';
  static const _kRefresh = 'refresh_token';
  static const _kSvc = 'svc_token';
  static const _kDevice = 'device_id';
  static const _kMobile = 'mobile';

  String? _gric;

  // ===== GRIC JWT（车控数据面）=====
  Future<String> getJwt() async {
    if (_gric != null && !_expired(_gric!)) return _gric!;
    final cached = await _spGetString(_kGric);
    if (cached != null && !_expired(cached)) {
      _gric = cached;
      return cached;
    }
    // 1）自有 GRIC 刷新链（SSO 桥铸造的独立会话，与官方 App 互不影响）
    final refreshed = await refreshGric();
    if (refreshed) return _gric!;
    // 2）SSO 桥铸造（登录过且配置了 appsecret 时全自动）
    final minted = await mintFromSso();
    if (minted != null) return minted;
    // 3）root 读取官方 App（兜底：只借 JWT，不碰其刷新链）
    final live = await tryRootRead();
    if (live != null) return live;
    // 4）内置兜底（静态值，终会过期）
    if (!_expired(bundledJwt)) return bundledJwt;
    throw GricAuthException('登录态已过期。请点右上角「登录」用手机号+短信重新登录，'
        '或在 root 机上打开一次官方App后刷新。');
  }

  /// GRIC refreshToken 刷新链：成功后更新本地 JWT 与（若轮换）refreshToken。
  /// 只续「自有链」（SSO 桥铸造的独立会话）。不回退 bundledRefresh —— 那是
  /// 官方 App 会话的 token，消费它会毒死官方 App 的刷新链（一次性轮换）。
  Future<bool> refreshGric() async {
    final rt = await _spGetString(_kGricRefresh);
    if (rt == null || rt.isEmpty) return false;
    final mint = _mintRefresh;
    if (mint == null) return false;
    try {
      final data = await mint(rt);
      final jwt =
          '${data['accessToken'] ?? data['token'] ?? data['access_token'] ?? ''}';
      if (jwt.isEmpty || _expired(jwt)) return false;
      _gric = jwt;
      await _spSet(_kGric, jwt);
      final newRt = '${data['refreshToken'] ?? ''}';
      if (newRt.isNotEmpty && newRt != rt) await _spSet(_kGricRefresh, newRt);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 注入 GRIC 刷新函数（GricClient.refreshByRefreshToken）
  Future<Map<String, dynamic>> Function(String refreshToken)? _mintRefresh;
  set mintRefresh(Future<Map<String, dynamic>> Function(String) f) =>
      _mintRefresh = f;

  Future<void> saveGricRefresh(String rt) => _spSet(_kGricRefresh, rt);
  Future<String?> getGricRefresh() => _spGetString(_kGricRefresh);

  // ===== 老协议（xchanger）会话：无 root 手机的主数据源 =====
  static const _kXchToken = 'xch_token';
  static const _kXchUser = 'xch_user';
  static const _kXchRefresh = 'xch_refresh';

  Future<void> saveXch({required String token, required String userId, String? refresh}) async {
    await _spSet(_kXchToken, token);
    await _spSet(_kXchUser, userId);
    if (refresh != null && refresh.isNotEmpty) await _spSet(_kXchRefresh, refresh);
  }

  Future<String?> getXchToken() => _spGetString(_kXchToken);
  Future<String?> getXchUser() => _spGetString(_kXchUser);
  Future<String?> getXchRefresh() => _spGetString(_kXchRefresh);
  Future<bool> hasXch() async => (await getXchToken()) != null;

  /// SSO 会话 → accessCode → GRIC 会话。任一条件不满足返回 null。
  /// 铸出的 refreshToken（若服务端下发）存入自有刷新链 —— 该链与官方 App
  /// 会话相互独立，续期消费互不影响（2026-11-12 桥打通后的免维护根基）。
  Future<String?> mintFromSso() async {
    if (AppAuth.lynkcoAppsecret.isEmpty) return null;
    final appToken = await _spGetString(_kAppToken);
    if (appToken == null || appToken.isEmpty) return null;
    final mint = _mintClient;
    if (mint == null) return null;
    try {
      final code = await AppAuth.getAccessCode(appToken);
      final data = await mint(code);
      final jwt =
          '${data['token'] ?? data['accessToken'] ?? data['access_token'] ?? ''}';
      if (jwt.isEmpty) return null;
      final rt = '${data['refreshToken'] ?? ''}';
      if (rt.isNotEmpty) await _spSet(_kGricRefresh, rt);
      await _spSet(_kGric, jwt);
      _gric = jwt;
      return jwt;
    } on AuthStepException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 注入铸造函数（GricClient.mintGricJwt，返回完整会话 data），避免循环依赖
  Future<Map<String, dynamic>> Function(String authCode)? _mintClient;
  set mintClient(Future<Map<String, dynamic>> Function(String) f) =>
      _mintClient = f;

  // ===== SSO 会话 =====
  Future<bool> hasSsoSession() async {
    final t = await _spGetString(_kRefresh);
    return t != null && t.isNotEmpty;
  }

  Future<String?> get mobile async => _spGetString(_kMobile);

  /// 完整登录流程（登录页调用）：极验结果 → 短信 → 登录 → 存储
  Future<String> loginWithSms(String mobile, String code, String certifyId) async {
    final sp = await SharedPreferences.getInstance();
    // 设备身份使用官方 App 的 gl_dev_id（appsecret 绑定此设备，必须一致）
    final deviceId = AppAuth.officialDevId;
    await sp.setString(_kDevice, deviceId);
    final tokens = await AppAuth.mobileCodeLogin(mobile, code, deviceId);
    await _spSet(_kAppToken, tokens['token']!);
    await _spSet(_kRefresh, tokens['refreshToken'] ?? '');
    await _spSet(_kSvc, tokens['svcToken'] ?? '');
    await _spSet(_kMobile, mobile);
    // 登录后立即尝试铸造 GRIC JWT（桥可用时全自动）
    await mintFromSso();
    return tokens['token']!;
  }

  /// 账号密码登录（当前平台，AES 加密密码 + GeeTest challenge）。
  /// 会话绑定官方设备身份（1491fb52），与 access-code 桥的 appsecret 匹配。
  Future<String> loginWithPassword(
      String mobile, String password, String certifyId) async {
    final deviceId = AppAuth.officialDevId;
    final enc = AppAuth.encryptPassword(password);
    final tokens =
        await AppAuth.passwordLogin(mobile, enc, certifyId, deviceId: deviceId);
    await saveSession(
        Map<String, String>.from(tokens), mobile: mobile);
    // 密码会话与短信会话同族 → access-code 桥（appsecret 已静态嵌入）
    await mintFromSso();
    return tokens['token']!;
  }

  /// 存储会话三件套
  Future<void> saveSession(Map<String, String> tokens, {String? mobile}) async {
    if ((tokens['token'] ?? '').isNotEmpty) await _spSet(_kAppToken, tokens['token']!);
    if ((tokens['refreshToken'] ?? '').isNotEmpty) {
      await _spSet(_kRefresh, tokens['refreshToken']!);
    }
    if ((tokens['svcToken'] ?? '').isNotEmpty) await _spSet(_kSvc, tokens['svcToken']!);
    if (mobile != null) await _spSet(_kMobile, mobile);
  }

  /// 发验证码（登录页调用）：certifyId 来自极验 WebView
  Future<void> sendSms(String mobile, String certifyId) =>
      AppAuth.sendSms(mobile, certifyId);

  /// SSO 会话续期（app 启动时调用；refreshToken 约 30 天有效，可无限续）
  Future<bool> refreshSsoSession() async {
    final rt = await _spGetString(_kRefresh);
    if (rt == null || rt.isEmpty) return false;
    final deviceId = await _spGetString(_kDevice) ?? '';
    try {
      final tokens = await AppAuth.refresh(rt, deviceId: deviceId);
      await _spSet(_kAppToken, tokens['token']!);
      if ((tokens['refreshToken'] ?? '').isNotEmpty) {
        await _spSet(_kRefresh, tokens['refreshToken']!);
      }
      await mintFromSso();
      return true;
    } on AuthStepException {
      return false;
    }
  }

  Future<String?> getAppToken() => _spGetString(_kAppToken);

  /// 当前 GRIC JWT 来源（账号页展示）
  Future<String> gricSource() async {
    final refreshed = await refreshGric();
    if (refreshed) return '自有链自主续期';
    final minted = await mintFromSso();
    if (minted != null) return 'SSO 会话自动铸造';
    final live = await tryRootRead();
    if (live != null) return 'root 读取官方 App';
    final cached = await _spGetString(_kGric);
    if (cached != null && !_expired(cached)) return '本地缓存';
    if (!_expired(bundledJwt)) return '内置兜底';
    return '无';
  }

  Future<void> logoutSso() async {
    final sp = await SharedPreferences.getInstance();
    for (final k in [_kAppToken, _kRefresh, _kSvc, _kMobile]) {
      await sp.remove(k);
    }
  }

  // ===== root 读取（仅 root 机可用）=====
  Future<String?> tryRootRead() async {
    if (_gric != null && !_expired(_gric!)) return _gric;
    try {
      final r = await _ch.invokeMethod<Map<dynamic, dynamic>>('readLoginToken');
      final jwt = r?['jwt'] as String?;
      if (jwt != null && jwt.isNotEmpty && !_expired(jwt)) {
        _gric = jwt;
        await _spSet(_kGric, jwt);
        // 注意：绝不把官方 App 的 refreshToken 存入 _kGricRefresh —— 它是一次性
        // 轮换链，我们消费一步官方 App 就断链一次（曾导致官方 App 掉登录）。
        return jwt;
      }
    } on PlatformException catch (e) {
      _lastRootError = '${e.code}: ${e.message}';
    } on MissingPluginException {
      _lastRootError = 'platform 缺少 root 通道';
    }
    return null;
  }

  String? _lastRootError;
  String? get lastRootError => _lastRootError;

  // ===== 剪贴板导入（兜底保留）=====
  Future<bool> importFromClipboard() async {
    final clip = await Clipboard.getData('text/plain');
    final t = clip?.text?.trim() ?? '';
    return importJwt(t);
  }

  Future<bool> importJwt(String jwt) async {
    if (!_looksLikeJwt(jwt) || _expired(jwt)) return false;
    _gric = jwt;
    await _spSet(_kGric, jwt);
    return true;
  }

  // ===== 工具 =====
  /// 清除 GRIC JWT 缓存（签名失败时调用，下次走重新获取）
  Future<void> clearGric() async {
    _gric = null;
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_kGric);
  }

  /// 当前生效的 GRIC JWT（UI 显示有效期用）
  Future<String?> currentJwt() async {
    if (_gric != null) return _gric;
    final cached = await _spGetString(_kGric);
    if (cached != null) _gric = cached;
    return _gric ?? bundledJwt;
  }

  Future<String?> _spGetString(String k) async {
    final sp = await SharedPreferences.getInstance();
    return sp.getString(k);
  }

  Future<void> _spSet(String k, String v) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(k, v);
  }

  static String _newUuid() {
    const hex = '0123456789abcdef';
    final r = DateTime.now().microsecondsSinceEpoch;
    String s = '';
    for (var i = 0; i < 32; i++) {
      s += hex[(r >> (i % 28)) % 16];
      if (i == 7 || i == 11 || i == 15 || i == 19) s += '-';
    }
    return s;
  }

  static bool _looksLikeJwt(String t) =>
      t.startsWith('eyJ') && t.split('.').length == 3 && t.length > 200;

  static bool _expired(String jwt) {
    final exp = _expEpoch(jwt);
    return exp == null || exp * 1000 < DateTime.now().millisecondsSinceEpoch;
  }

  static int? _expEpoch(String jwt) {
    final parts = jwt.split('.');
    if (parts.length != 3) return null;
    try {
      var p = parts[1];
      p += '=' * (-p.length % 4);
      final payload = jsonDecode(utf8.decode(base64Url.decode(p)));
      return (payload['exp'] as num?)?.toInt();
    } catch (_) {
      return null;
    }
  }

  static String expiryLabel(String? jwt) {
    if (jwt == null) return '未知';
    final e = _expEpoch(jwt);
    if (e == null) return '未知';
    final d = DateTime.fromMillisecondsSinceEpoch(e * 1000);
    return '${d.month}-${d.day} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }
}

class GricAuthException implements Exception {
  final String msg;
  GricAuthException(this.msg);
  @override
  String toString() => msg;
}
