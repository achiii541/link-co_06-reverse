// 用 bridge_result.json 里铸出的 GRIC JWT 实调车况接口（黄金验证）
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:crypto/crypto.dart';
import 'package:my_lk06/core/gric.dart';

Map<String, String> signed(String method, String path,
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
  final sig = base64Encode(Hmac(sha256, utf8.encode(gricSecret))
      .convert(utf8.encode(lines.join('\n')))
      .bytes);
  return {
    ...xh.map((k, v) => MapEntry(k.toUpperCase(), v)),
    'AUTHORIZATION': jwt,
    'ACCEPT': 'application/json; charset=UTF-8',
    'ACCEPT-LANGUAGE': 'zh_CN',
    'X-SIGNATURE': sig,
    'User-Agent': 'okhttp/3.12.6',
    'Content-Type': 'application/json; charset=UTF-8',
  };
}

void main() {
  test('minted JWT fetches live vehicle status', () async {
    final r =
        jsonDecode(File('tools/bridge_result.json').readAsStringSync());
    final jwt = r['gricJwt'] as String;
    final resp = await http.get(
        Uri.parse(
            '$gricHfHost/ms-vehicle-status/api/v2.0/vehicle/status/latest?latest=&target=new'),
        headers: signed('GET', '/ms-vehicle-status/api/v2.0/vehicle/status/latest',
            query: 'latest=&target=new', jwt: jwt));
    final j = jsonDecode(resp.body) as Map<String, dynamic>;
    print('[status] code=${j['code']} msg=${j['msg']}');
    final d = j['data'];
    if (d is Map) {
      print('[fuel]     ${d['fuelLevel'] ?? d['fuel']}');
      print('[range]    ${d['fuelRange'] ?? d['range']}');
      print('[odometer] ${d['odometer'] ?? d['totalDistance']}');
      print('[keys]     ${d.keys.take(30).toList()}');
    }
    expect('${j['code']}', '0');
  }, timeout: const Timeout(Duration(seconds: 30)));
}
