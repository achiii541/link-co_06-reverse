import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'token.dart';

// ===== GRIC 网关常量（与官方 App 同设备身份，2026-11-11 实测打通）=====
const gricSecret = 'e70024ed24bda3cbd4a6295ed3fac5aa';
const gricAppId = 'GEELYCNCH001M0001';
const gricAppVersion = '4.2.9';
const gricTenantId = 'LYNKCO';
const gricDeviceId = 'a0fecfde-af37-4bee-b646-fd96ad5cae5a';
const gricVinEnc = 'Z/6BgBWzqYz9uzNu2N9o9wAXD4Nd8kCGPAPfdc0WYts=';
const gricVinSeries = 'QlgxMS1BMQ==';
const gricHfHost = 'https://gric-hf-api.geely.com';
const gricApiHost = 'https://gric-api.geely.com';
const vin = 'L6T7622ZXNF077355';

class GricException implements Exception {
  final String code;
  final String msg;
  GricException(this.code, this.msg);
  @override
  String toString() => '[$code] $msg';
}

/// X-SIGNATURE v2.1（顺序已实测：头 → md5(body) → query → METHOD → path）
Map<String, String> _signedHeaders(String method, String path,
    {String query = '', String? bodyStr, required String jwt}) {
  final nonce = DateTime.now().microsecondsSinceEpoch.toString();
  final ts = DateTime.now().millisecondsSinceEpoch.toString();
  final xh = <String, String>{
    'x-tenant-id': gricTenantId,
    'x-platform': 'Android',
    'x-sales-platform': 'LYNKCO',
    'x-device-brand': 'xiaomi',
    'x-device-model': 'M2102J2SC',
    'x-device-os-version': 'Android 13 (API 33)',
    'x-app-version': gricAppVersion,
    'x-app-id': gricAppId,
    'x-device-id': gricDeviceId,
    'x-vehicle-brand': 'LYNKCO',
    'x-tsp-platform': '2',
    'x-vehicle-series': gricVinSeries,
    'x-vehicle-identifier': gricVinEnc,
    'x-timestamp': ts,
    'x-api-signature-nonce': nonce,
    // 注意：必须在 STS 的 x- 头清单里按字母序参与签名，漏掉 = 网关 00A06
    'x-api-signature-version': '2.1',
  };
  final lines = <String>[
    'accept-language:zh_CN',
    'authorization:$jwt',
    for (final k in (xh.keys.toList()..sort())) '$k:${xh[k]}',
    if (bodyStr != null) base64Encode(md5.convert(utf8.encode(bodyStr)).bytes),
    if (query.isNotEmpty) query,
    method.toUpperCase(),
    path,
  ];
  final sig = base64Encode(
      Hmac(sha256, utf8.encode(gricSecret)).convert(utf8.encode(lines.join('\n'))).bytes);
  return {
    ...xh.map((k, v) => MapEntry(k.toUpperCase(), v)),
    'ACCEPT': 'application/json; charset=UTF-8',
    'ACCEPT-LANGUAGE': 'zh_CN',
    'AUTHORIZATION': jwt,
    'X-SIGNATURE': sig,
    'User-Agent': 'okhttp/3.12.6',
    if (bodyStr != null) 'Content-Type': 'application/json; charset=UTF-8',
  };
}

class GricClient {
  final TokenStore tokens;
  GricClient(this.tokens);

  Future<Map<String, dynamic>> _run(String method, String path,
      {String query = '', String? bodyStr, String? host}) async {
    final jwt = await tokens.getJwt();
    final headers =
        _signedHeaders(method, path, query: query, bodyStr: bodyStr, jwt: jwt);
    final base = host ?? gricHfHost;
    final url = Uri.parse('$base$path${query.isEmpty ? '' : '?$query'}');
    final resp = method == 'GET'
        ? await http.get(url, headers: headers)
        : await http.post(url, headers: headers, body: bodyStr);
    if (resp.statusCode != 200) {
      throw GricException('HTTP${resp.statusCode}', resp.body.substring(0, resp.body.length.clamp(0, 120)));
    }
    final j = jsonDecode(resp.body) as Map<String, dynamic>;
    final code = '${j['code']}';
    if (code == '00A06') {
      await tokens.clearGric();
      throw GricException(code, '${j['msg']}（token 可能已过期，请刷新登录态）');
    }
    return j;
  }

  /// 实时车况
  Future<Map<String, dynamic>> fetchStatus() async {
    final j = await _run('GET', '/ms-vehicle-status/api/v2.0/vehicle/status/latest',
        query: 'latest=&target=new');
    if (j['code'] != '0' || j['data'] == null) {
      throw GricException('${j['code']}', '${j['msg']}');
    }
    return j['data'] as Map<String, dynamic>;
  }

  /// 车辆档案（车牌/车型/颜色/车图）
  Future<Map<String, dynamic>?> fetchVehicleInfo() async {
    try {
      final j = await _run('GET', '/ms-vehicle-core/api/v1.0/vehicle/favorite-vehicles',
          host: gricApiHost);
      final list = j['data'];
      if (j['code'] == '0' && list is List && list.isNotEmpty) {
        return list.first as Map<String, dynamic>;
      }
    } catch (_) {
      // 档案失败不影响车况
    }
    return null;
  }

  /// GRIC 桥第 2 步：accessCode 换 GRIC 会话（无 authorization 头，租户必须 LYNKCO）。
  /// 返回完整 data（token + 可能的 refreshToken；refreshToken 存在时可建立自有刷新链）。
  Future<Map<String, dynamic>> mintGricJwt(String authCode) async {
    const path = '/ms-midground-user/api/v1.0/user/auth/get/token';
    final bodyStr = jsonEncode({'authCode': authCode, 'identityType': '1'});
    final headers = _signedNoAuth('POST', path, bodyStr: bodyStr);
    final resp = await http.post(Uri.parse('$gricApiHost$path'),
        headers: headers, body: bodyStr);
    if (resp.statusCode != 200) {
      throw GricException('HTTP${resp.statusCode}',
          resp.body.substring(0, resp.body.length.clamp(0, 120)));
    }
    final j = jsonDecode(resp.body) as Map<String, dynamic>;
    final data = j['data'];
    final token = data is Map
        ? '${data['token'] ?? data['accessToken'] ?? data['access_token'] ?? ''}'
        : '';
    if ('${j['code']}' != '0' || token.isEmpty) {
      throw GricException('${j['code']}', 'get/token 换取 JWT 失败: ${j['msg']}');
    }
    final out = (data is Map<String, dynamic>) ? data : <String, dynamic>{'token': token};
    out['token'] = token;
    return out;
  }

  /// 不含 authorization 行的签名（get/token 专用：JWT 尚未持有）
  Map<String, String> _signedNoAuth(String method, String path,
      {String query = '', String? bodyStr}) {
    final nonce = DateTime.now().microsecondsSinceEpoch.toString();
    final ts = DateTime.now().millisecondsSinceEpoch.toString();
    final xh = <String, String>{
      'x-tenant-id': gricTenantId,
      'x-platform': 'Android',
      'x-sales-platform': 'LYNKCO',
      'x-device-brand': 'xiaomi',
      'x-device-model': 'M2102J2SC',
      'x-device-os-version': 'Android 13 (API 33)',
      'x-app-version': gricAppVersion,
      'x-app-id': gricAppId,
      'x-device-id': gricDeviceId,
      'x-vehicle-brand': 'LYNKCO',
      'x-tsp-platform': '2',
      'x-vehicle-series': gricVinSeries,
      'x-vehicle-identifier': gricVinEnc,
      'x-timestamp': ts,
      'x-api-signature-nonce': nonce,
      'x-api-signature-version': '2.1',
    };
    final lines = <String>[
      'accept-language:zh_CN',
      for (final k in (xh.keys.toList()..sort())) '$k:${xh[k]}',
      if (bodyStr != null) base64Encode(md5.convert(utf8.encode(bodyStr)).bytes),
      if (query.isNotEmpty) query,
      method.toUpperCase(),
      path,
    ];
    final sig = base64Encode(
        Hmac(sha256, utf8.encode(gricSecret)).convert(utf8.encode(lines.join('\n'))).bytes);
    return {
      ...xh.map((k, v) => MapEntry(k.toUpperCase(), v)),
      'ACCEPT': 'application/json',
      'ACCEPT-LANGUAGE': 'zh_CN',
      'X-SIGNATURE': sig,
      'User-Agent': 'okhttp/3.12.6',
      'Content-Type': 'application/json',
    };
  }

  /// GRIC refresh：refreshToken 直接换新 Bearer JWT（无需 access-code/appsecret）。
  /// 端点实测 2026-11-12：/ms-midground-user/api/v1.0/user/auth/refresh/token
  /// 返回 data 内含 accessToken（且可能轮换 refreshToken）
  Future<Map<String, dynamic>> refreshByRefreshToken(String refreshToken) async {
    const path = '/ms-midground-user/api/v1.0/user/auth/refresh/token';
    final bodyStr = jsonEncode({'refreshToken': refreshToken});
    final headers = _signedNoAuth('POST', path, bodyStr: bodyStr);
    final resp = await http.post(Uri.parse('$gricApiHost$path'),
        headers: headers, body: bodyStr);
    if (resp.statusCode != 200) {
      throw GricException('HTTP${resp.statusCode}',
          resp.body.substring(0, resp.body.length.clamp(0, 120)));
    }
    final j = jsonDecode(resp.body) as Map<String, dynamic>;
    if ('${j['code']}' != '0') {
      throw GricException('${j['code']}', '${j['msg'] ?? '刷新失败'}');
    }
    final data = j['data'];
    return data is Map<String, dynamic> ? data : <String, dynamic>{};
  }

  /// 下发车控指令，返回 sessionId
  Future<String> sendCommand(String serviceId, {String? command}) async {
    final body = <String, dynamic>{'vin': vin, 'serviceId': serviceId};
    if (command != null) body['command'] = command;
    final bodyStr = jsonEncode(body);
    final j = await _run('POST', '/ms-remote-control/api/v1.0/remoteControl/control',
        bodyStr: bodyStr);
    final data = j['data'];
    if (data is Map<String, dynamic> && data['sessionId'] is String) {
      return data['sessionId'] as String;
    }
    if (j['code'] == '0') return '';
    throw GricException('${j['code']}', '${j['msg'] ?? '指令下发失败'}');
  }

  /// 查询指令执行结果（status: 0=处理中）
  Future<int> queryProcess(String sessionId) async {
    final j = await _run('GET',
        '/ms-remote-control/api/v1.0/remoteControl/queryProcessResult',
        query: 'sessionId=$sessionId');
    if (j['code'] != '0') throw GricException('${j['code']}', '${j['msg']}');
    final d = j['data'];
    return d is Map<String, dynamic> ? (d['status'] as num? ?? 0).toInt() : 0;
  }
}
