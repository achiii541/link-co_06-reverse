import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'appauth.dart';

/// 蓝牙数字钥匙云端凭证获取（免官方 App）：
/// 1) 用已登录的领克 SSO 会话 appToken 换 api.xchanger.cn 的 TSP 会话
/// 2) 查询 /api/digitalkey-manager-15/v1/activeStatus → digitalKeyId
/// 3) 拉取 digitalkey/{id} → 蓝牙钥匙凭证（phoneId/txKey/idKey/digitalKey）
/// 4) 凭证落盘，供原生 DkBleManager 直连车机 BLE 使用
///
/// 该链路与第三方蓝牙钥匙 App 同源（xchanger 网关 APP_ID=lynkco / APP_SECRET=lynkcNETS）。
class DkCloud {
  static const _base = 'https://api.xchanger.cn';
  static const _appId = 'lynkco';
  static const _appSecret = 'lynkcNETS';
  static const _accept = 'application/json;responseformat=3';
  static const _prefs = 'lk_dk_cloud';

  static const _kToken = 'tsp_token';
  static const _kRefresh = 'tsp_refresh';
  static const _kUid = 'tsp_uid';
  static const _kVin = 'vin';
  static const _kTemId = 'tem_id';
  static const _kDkId = 'dk_id';
  static const _kPhoneId = 'phone_id';
  static const _kTxKey = 'tx_key';
  static const _kIdKey = 'id_key';
  static const _kDkHex = 'dk_hex';
  static const _kDeviceId = 'device_id';

  // ===== 本地状态 =====
  static Future<String> _deviceId() async {
    final sp = await SharedPreferences.getInstance();
    final old = sp.getString('$_prefs.$_kDeviceId');
    if (old != null && old.length == 32) return old;
    final rand = List<int>.generate(16, (_) => DateTime.now().microsecondsSinceEpoch % 256 ^ (DateTime.now().microsecond));
    final id = md5.convert(utf8.encode('LynkDev|${rand.join(',')}|${DateTime.now().millisecondsSinceEpoch}')).toString();
    await sp.setString('$_prefs.$_kDeviceId', id);
    return id;
  }

  static Future<Map<String, String>> _session() async {
    final sp = await SharedPreferences.getInstance();
    return {
      'token': sp.getString('$_prefs.$_kToken') ?? '',
      'refresh': sp.getString('$_prefs.$_kRefresh') ?? '',
      'uid': sp.getString('$_prefs.$_kUid') ?? '',
      'vin': sp.getString('$_prefs.$_kVin') ?? '',
      'temId': sp.getString('$_prefs.$_kTemId') ?? '',
    };
  }

  static Future<void> _saveSession({String? token, String? refresh, String? uid, String? vin, String? temId}) async {
    final sp = await SharedPreferences.getInstance();
    if (token != null && token.isNotEmpty) await sp.setString('$_prefs.$_kToken', token);
    if (refresh != null && refresh.isNotEmpty) await sp.setString('$_prefs.$_kRefresh', refresh);
    if (uid != null && uid.isNotEmpty) await sp.setString('$_prefs.$_kUid', uid);
    if (vin != null && vin.isNotEmpty) await sp.setString('$_prefs.$_kVin', vin);
    if (temId != null && temId.isNotEmpty) await sp.setString('$_prefs.$_kTemId', temId);
  }

  /// 是否已有可用的 TSP 会话
  static Future<bool> hasSession() async => (await _session())['token']!.isNotEmpty;

  /// 是否已拉取到完整蓝牙钥匙凭证
  static Future<bool> hasKey() async {
    final sp = await SharedPreferences.getInstance();
    return (sp.getString('$_prefs.$_kDkHex') ?? '').length > 100 && (sp.getString('$_prefs.$_kTxKey') ?? '').isNotEmpty;
  }

  /// 读取本地保存的蓝牙钥匙凭证（传给原生 BLE 管理器）
  static Future<Map<String, String>> loadKey() async {
    final sp = await SharedPreferences.getInstance();
    return {
      'vin': sp.getString('$_prefs.$_kVin') ?? '',
      'phoneId': sp.getString('$_prefs.$_kPhoneId') ?? '',
      'txKey': sp.getString('$_prefs.$_kTxKey') ?? '',
      'idKey': sp.getString('$_prefs.$_kIdKey') ?? '',
      'dkHex': sp.getString('$_prefs.$_kDkHex') ?? '',
      'dkId': sp.getString('$_prefs.$_kDkId') ?? '',
    };
  }

  static Future<void> clearKey() async {
    final sp = await SharedPreferences.getInstance();
    for (final k in [_kDkId, _kPhoneId, _kTxKey, _kIdKey, _kDkHex]) {
      await sp.remove('$_prefs.$k');
    }
  }

  // ===== TSP 网关签名 =====
  static String _sign(String method, String path, Map<String, String> query, String timestamp, String nonce, String body) {
    final sortedQuery = query.keys.toList()..sort();
    final qs = sortedQuery.map((k) {
      final v = Uri.encodeQueryComponent(query[k] ?? '')
          .replaceAll('+', '%20')
          .replaceAll('*', '%2A')
          .replaceAll('%7E', '~')
          .replaceAll(',', '%2C');
      return '$k=$v';
    }).join('&');
    // 注意 1：Android Base64.DEFAULT 编码结果末尾带换行符，服务端验签基于同一实现
    // 注意 2：header 区块本身以 \n 结尾，后面再拼一个 \n（即 ...version:1.0\n\n{query}）
    final md5b64 = '${base64Encode(md5.convert(utf8.encode(body)).bytes)}\n';
    final sts = '$_accept\n'
        'x-api-signature-nonce:$nonce\n'
        'x-api-signature-version:1.0\n'
        '\n$qs\n$md5b64$timestamp\n$method\n$path';
    final hmac = Hmac(sha1, utf8.encode(_appSecret)).convert(utf8.encode(sts));
    return base64Encode(hmac.bytes);
  }

  static Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, String>? query,
    String body = '',
    bool needAuth = true,
    bool authApi = false,
  }) async {
    final s = await _session();
    final ts = DateTime.now().millisecondsSinceEpoch.toString();
    final nonce = _uuid();
    final q = query ?? {};
    final sig = _sign(method, path, q, ts, nonce, body);
    final qs = q.keys.toList()..sort();
    final url = Uri.parse('$_base$path${qs.isEmpty ? '' : '?${qs.map((k) => '${Uri.encodeQueryComponent(k)}=${Uri.encodeQueryComponent(q[k] ?? '')}').join('&')}'}');
    final headers = <String, String>{
      'X-APP-ID': _appId,
      'Accept': _accept,
      'Accept-Language': 'zh-CN',
      'X-AGENT-TYPE': 'android',
      'X-DEVICE-TYPE': 'mobile',
      'X-OPERATOR-CODE': 'LYNKCO',
      'X-ENV-TYPE': 'production',
      'X-VERSION': 'lidNew',
      'X-DEVICE-IDENTIFIER': await _deviceId(),
      'X-TIMEZONE': '+08:00',
      'Content-Type': 'application/json; charset=utf-8',
      'X-api-signature-version': '1.0',
      'X-api-signature-nonce': nonce,
      'PLATFORM': 'CMA',
      'X-SIGNATURE': sig,
      'X-TIMESTAMP': ts,
    };
    if (needAuth && s['token']!.isNotEmpty) {
      headers['Authorization'] = s['token']!;
      if (authApi) {
        headers['X-AUTH-API'] = _aesCbcHex('1', _deriveAesKey(s['token']!), '1234567812345678');
      }
    }
    final http.Response resp;
    if (method == 'GET') {
      resp = await http.get(url, headers: headers).timeout(const Duration(seconds: 15));
    } else if (method == 'PUT') {
      resp = await http.put(url, headers: headers, body: body).timeout(const Duration(seconds: 15));
    } else {
      resp = await http.post(url, headers: headers, body: body).timeout(const Duration(seconds: 15));
    }
    final text = utf8.decode(resp.bodyBytes);
    try {
      return jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {
      return {'code': '${resp.statusCode}', 'message': text.length > 120 ? text.substring(0, 120) : text};
    }
  }

  static bool _isOk(Map<String, dynamic> j) =>
      j['success'] == true || '${j['code']}' == '1000';

  static String _uuid() {
    final r = DateTime.now().microsecondsSinceEpoch;
    const hex = '0123456789abcdef';
    String s = '';
    for (var i = 0; i < 32; i++) {
      s += hex[(r >> (i % 28) + (i * 7)) & 15];
      if (i == 7 || i == 11 || i == 15 || i == 19) s += '-';
    }
    return s;
  }

  static String _deriveAesKey(String token) {
    if (token.length < 8) throw Exception('无效 token');
    return token.substring(token.length - 8) + '1qaz2wsx';
  }

  static String _aesCbcHex(String plain, String key, String iv) {
    final e = enc.Encrypter(enc.AES(enc.Key.fromUtf8(key), mode: enc.AESMode.cbc, padding: 'PKCS7'));
    final ct = e.encrypt(plain, iv: enc.IV.fromUtf8(iv));
    return ct.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _aesCbcDecryptHex(String hex, String key, String iv) {
    final bytes = <int>[];
    for (var i = 0; i + 1 < hex.length; i += 2) {
      bytes.add(int.parse(hex.substring(i, i + 2), radix: 16));
    }
    final e = enc.Encrypter(enc.AES(enc.Key.fromUtf8(key), mode: enc.AESMode.cbc, padding: 'PKCS7'));
    return e.decrypt(enc.Encrypted(Uint8List.fromList(bytes)), iv: enc.IV.fromUtf8(iv));
  }

  // ===== 会话 =====
  /// 用已登录的领克 SSO appToken 换 TSP 会话。
  /// 优先走 access-code 桥（与 App 登录后铸造 GRIC JWT 同一通道），失败再尝试直接换 TSP。
  static Future<void> loginWithSsoToken(String appToken) async {
    if (appToken.isEmpty) throw Exception('SSO token 为空');
    Object? lastErr;
    // 路径 1：appToken → accessCode → authCode 换 TSP 会话（对标 blekey exchangeAppTokenForTsp）
    try {
      final accessCode = await AppAuth.getAccessCode(appToken);
      if (accessCode.isNotEmpty) {
        await _loginWithAuthCode(accessCode);
        await _refreshVehicles();
        return;
      }
    } catch (e) {
      lastErr = e;
    }
    // 路径 2：直接拿 appToken 换 TSP 会话
    for (final identity in const ['haowu', 'lid']) {
      try {
        final j = await _request(
          'POST',
          '/auth/account/session/secure',
          query: {'identity_type': identity},
          body: jsonEncode({'accessToken': appToken}),
          needAuth: false,
        );
        if (!_isOk(j) || j['data'] is! Map) {
          lastErr = Exception('换取TSP令牌失败: ${j['message'] ?? j['code']}');
          continue;
        }
        final d = j['data'] as Map;
        var uid = '${d['userId'] ?? ''}';
        if (uid.isEmpty) uid = _parseUidFromJwt('${d['accessToken'] ?? ''}');
        await _saveSession(
          token: '${d['accessToken'] ?? ''}',
          refresh: '${d['refreshToken'] ?? ''}',
          uid: uid,
        );
        await _refreshVehicles();
        return;
      } catch (e) {
        lastErr = e;
      }
    }
    throw lastErr ?? Exception('换取TSP令牌失败');
  }

  static const _redirectUri = 'http://www.abcde.com';

  /// authCode 换 TSP 会话（对标 blekey loginWithAuthCode）
  static Future<void> _loginWithAuthCode(String authCode) async {
    Object? lastErr;
    for (final path in const ['/auth/account/session/secure', '/auth/account/token']) {
      try {
        final j = await _request(
          'POST',
          path,
          query: {'identity_type': 'lid'},
          body: jsonEncode({'authCode': authCode, 'redirectUri': _redirectUri}),
          needAuth: false,
        );
        if (!_isOk(j) || j['data'] is! Map) {
          lastErr = Exception('${j['message'] ?? j['code']}');
          continue;
        }
        final d = j['data'] as Map;
        var uid = '${d['userId'] ?? ''}';
        if (uid.isEmpty) uid = _parseUidFromJwt('${d['accessToken'] ?? ''}');
        final token = '${d['accessToken'] ?? ''}';
        if (token.isEmpty) {
          lastErr = Exception('未返回有效 TSP token');
          continue;
        }
        await _saveSession(token: token, refresh: '${d['refreshToken'] ?? ''}', uid: uid);
        return;
      } catch (e) {
        lastErr = e;
      }
    }
    throw lastErr ?? Exception('authCode 换 TSP 令牌失败');
  }

  static String _parseUidFromJwt(String jwt) {
    try {
      final parts = jwt.split('.');
      if (parts.length < 2) return '';
      var p = parts[1].replaceAll('-', '+').replaceAll('_', '/');
      p = p.padRight(p.length + (4 - p.length % 4) % 4, '=');
      final d = jsonDecode(utf8.decode(base64Decode(p)));
      return d is Map ? '${d['uid'] ?? ''}' : '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> _refreshVehicles() async {
    final s = await _session();
    if (s['token']!.isEmpty || s['uid']!.isEmpty) return;
    final j = await _request('GET', '/gid/vehicle/${s['uid']}');
    if (!_isOk(j)) return;
    final list = (j['data'] is Map) ? (j['data'] as Map)['list'] : null;
    if (list is List && list.isNotEmpty) {
      final v = list.first as Map;
      await _saveSession(vin: '${v['vin'] ?? ''}', temId: '${v['temId'] ?? ''}');
    }
  }

  static Future<bool> _refreshSession() async {
    final s = await _session();
    if (s['refresh']!.isEmpty) return false;
    try {
      final j = await _request('PUT', '/auth/account/session/secure',
          body: jsonEncode({'refreshToken': s['refresh']}), needAuth: true);
      if (!_isOk(j) || j['data'] is! Map) return false;
      final d = j['data'] as Map;
      final t = '${d['accessToken'] ?? ''}';
      if (t.isEmpty) return false;
      await _saveSession(token: t, refresh: '${d['refreshToken'] ?? s['refresh']}', uid: _parseUidFromJwt(t));
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<Map<String, dynamic>> _authRequest(String method, String path,
      {Map<String, String>? query, String body = ''}) async {
    var j = await _request(method, path, query: query, body: body, authApi: true);
    if ('${j['code']}' == '1402') {
      if (await _refreshSession()) {
        j = await _request(method, path, query: query, body: body, authApi: true);
      }
    }
    return j;
  }

  // ===== 蓝牙钥匙云端获取 =====
  /// 从云端拉取蓝牙钥匙凭证并落盘；返回错误信息（成功为 null）。
  /// 前提：已在官方 App 开通过蓝牙钥匙并用过至少一次（钥匙已下发到账号）。
  static Future<String?> fetchDigitalKey() async {
    try {
      var s = await _session();
      if (s['token']!.isEmpty) return '尚未换取 TSP 令牌';
      if (s['vin']!.isEmpty || s['temId']!.isEmpty) {
        await _refreshVehicles();
        s = await _session();
      }
      if (s['vin']!.isEmpty || s['temId']!.isEmpty) return '未找到车辆 VIN 或 temId';
      // 1) activeStatus
      final a = await _authRequest('GET', '/api/digitalkey-manager-15/v1/activeStatus',
          query: {'vin': s['vin']!, 'temId': s['temId']!});
      if (!_isOk(a)) return '查询钥匙状态失败: ${a['message'] ?? a['code']}';
      final aDataRaw = a['data'];
      if (aDataRaw == null || '$aDataRaw'.isEmpty) return '钥匙状态为空: ${a['message'] ?? ''}';
      final aData = jsonDecode(_aesCbcDecryptHex('$aDataRaw', _deriveAesKey(s['token']!), '1234567812345678')) as Map;
      final dkId = '${aData['digitalKeyId'] ?? ''}';
      if (dkId.isEmpty) {
        return '这个账号的蓝牙钥匙还没开通 (activeStatus=${aData['activeStatus'] ?? '?'})。请先在领克官方 App 里打开一次蓝牙钥匙，在车旁用它解锁一次，再回来点获取。';
      }
      // 2) digitalkey/{id}
      final k = await _authRequest('GET', '/api/digitalkey-manager-15/v1/digitalkey/$dkId');
      if (!_isOk(k)) return '获取钥匙失败: ${k['message'] ?? k['code']}';
      final kDataRaw = k['data'];
      if (kDataRaw == null || '$kDataRaw'.isEmpty) return '钥匙数据为空';
      final kd = jsonDecode(_aesCbcDecryptHex('$kDataRaw', _deriveAesKey(s['token']!), '1234567812345678')) as Map;
      final phoneId = '${kd['phoneId'] ?? kd['mobileId'] ?? ''}';
      final txKey = '${kd['communicateKey'] ?? kd['communicationKey'] ?? ''}';
      final idKey = '${kd['identityKey'] ?? ''}';
      final dkBase64 = '${kd['digitalKey'] ?? ''}';
      if (phoneId.isEmpty || txKey.isEmpty || idKey.isEmpty || dkBase64.isEmpty) {
        return '钥匙凭证不完整（phoneId/txKey/idKey/digitalKey 有缺）';
      }
      final dkBytes = base64Decode(dkBase64);
      final dkHex = dkBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      final sp = await SharedPreferences.getInstance();
      await sp.setString('$_prefs.$_kDkId', dkId);
      await sp.setString('$_prefs.$_kPhoneId', phoneId);
      await sp.setString('$_prefs.$_kTxKey', txKey);
      await sp.setString('$_prefs.$_kIdKey', idKey);
      await sp.setString('$_prefs.$_kDkHex', dkHex);
      await sp.setString('$_prefs.$_kVin', '${kd['vin'] ?? s['vin']}');
      return null;
    } catch (e) {
      return '获取蓝牙钥匙失败: $e';
    }
  }
}
