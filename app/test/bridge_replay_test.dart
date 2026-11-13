// 决定性实验：完整 appsecret（136字符）+ 有效 SSO token → access-code → GRIC JWT
// 运行: flutter test test/bridge_replay_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_lk06/core/appauth.dart';
import 'package:my_lk06/core/gric.dart';
import 'package:my_lk06/core/token.dart';

void main() {
  test('ACCESS-CODE bridge replay with FULL appsecret', () async {
    // STEP 0: SSO refreshToken 续期（HANDOFF 记录值；若已被登出吊销则此步失败）
    const ssorRefresh =
        'bearerea35dbdb-6315-40b7-80e7-ae8702050de1';
    Map<String, dynamic> sso;
    try {
      sso = await AppAuth.refresh(ssorRefresh, deviceId: AppAuth.officialDevId);
      stderr.writeln('[OK] SSO refresh: token=${sso['token']!.substring(0, 24)}... '
          'newRefresh=${sso['refreshToken']}');
    } catch (e) {
      stderr.writeln('[FAIL] SSO refresh（refreshToken 可能已被吊销）: $e');
      rethrow;
    }

    // STEP 1: access-code（关键：现在用的是完整 136 字符 appsecret）
    String accessCode;
    try {
      accessCode = await AppAuth.getAccessCode(sso['token']!);
      stderr.writeln('[OK] accessCode=$accessCode');
    } catch (e) {
      stderr.writeln('[FAIL] access-code: $e');
      rethrow;
    }

    // STEP 2: accessCode → GRIC 会话（token + 可能的 refreshToken 自有链）
    final gric = GricClient(TokenStore());
    String jwt;
    try {
      final data = await gric.mintGricJwt(accessCode);
      jwt = '${data['token'] ?? data['accessToken'] ?? ''}';
      final rtInfo = '${data['refreshToken'] ?? '<未下发>'}';
      stderr.writeln('[OK] GRIC JWT minted, length=${jwt.length}, '
          'refreshToken=${rtInfo.substring(0, rtInfo.length.clamp(0, 40))}');
      stderr.writeln('[KEYS] get/token data keys: ${data.keys.toList()}');
    } catch (e) {
      stderr.writeln('[FAIL] get/token: $e');
      rethrow;
    }

    // STEP 3: 解码 JWT 载荷确认身份与有效期
    final parts = jwt.split('.');
    final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))))
        as Map<String, dynamic>;
    stderr.writeln('[OK] JWT payload: sub=${payload['sub']} openId=${payload['openId']} '
        'exp=${DateTime.fromMillisecondsSinceEpoch((payload['exp'] as num).toInt() * 1000)}');

    // 落盘供后续使用/持久化
    final out = File('tools/bridge_result.json');
    out.writeAsStringSync(const JsonEncoder.withIndent('  ').convert({
      'time': DateTime.now().toIso8601String(),
      'appToken': sso['token'],
      'ssoRefreshToken': sso['refreshToken'],
      'accessCode': accessCode,
      'gricJwt': jwt,
      'jwtPayload': payload,
    }));
    stderr.writeln('[DONE] 已写入 tools/bridge_result.json');
  }, timeout: const Timeout(Duration(seconds: 60)));
}
