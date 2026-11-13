import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:encrypt/encrypt.dart' as encrypt;

/// 领克 app-services 网关认证栈（与官方 App 同构）。
/// 常量来源：JackyCZJ/lynkco-checkin（MIT，生产值）+ LynkCoHelper 逆向记录。
class AppAuth {
  static const base = 'https://app-services.lynkco.com.cn';
  static const appcode = '3fa3314998bd4195a9fe2df3e85e6a12';
  static const xCaKey = '204644386';
  static const xCaSecret = 'QCl7udM3PB9cOIOwquwPglikFQnzJRsX';
  static const tenantId = '569001643002';
  static const cepAppId = '59701c08ed454a43a9b';
  static const appVersion = '4.2.3';
  static const geetestCaptchaId = 'c0c2cbf62cbea3fab121d32a6389585a';
  static const geetestApi = 'https://captcha4.geely.com';
  // access-code 桥的 appsecret 头（从官方 App 抓包提取的静态设备凭证）
  static const officialDevId = '1491fb5299294e13';
  static const officialUserId = '3694882463269585268';
  // access-code 桥的 appsecret 头（从官方 App 抓包/提取；空 = 桥不可用）
  // 注意：必须是完整 136 字符值（解码 102 位 hex）。早期记录截断了结尾 3 字节，
  // 截断值会导致业务层 NPE（13 次 MITM 捕获值一致，见 tools/accesscode_capture.jsonl）。
  static const lynkcoAppsecret =
      'OTc1NTY3NjUxNDg4RjUzQ0UzMTUxRERDN0I5QzJBNDBGOTZBRkQ5NDJGMDk1RTg3MDNDRDU4NUJDMUEwNjVGRDBCNzRERkMxQUE3RDFCMzI5MjI4NTU4NUM2RURCRDI2';

  static const _ua = 'okhttp/4.9.3 LynkCo/$appVersion (Android)';

  static Map<String, String> _baseHeaders() => {
        'User-Agent': _ua,
        'Accept': 'application/json, text/plain, */*',
        'Content-Type': 'application/json; charset=utf-8',
        'tenantId': tenantId,
        'Authentication': 'AppId=$cepAppId',
      };

  /// 阿里云 API 网关 HmacSHA256 签名（Weex buildApiSigature 还原）。
  /// STS: METHOD\naccept\n\ncontent-type\n\n + x-ca 头(插入序) + path?query
  static Map<String, String> _caSign(String method, String pathWithQuery,
      {String accept = '*/*',
      String contentType = 'application/json'}) {
    final nonce = DateTime.now().microsecondsSinceEpoch.toString();
    final ts = DateTime.now().millisecondsSinceEpoch.toString();
    final signed = <String, String>{
      'X-Ca-Key': xCaKey,
      'X-Ca-Nonce': nonce,
      'X-Ca-Signature-Method': 'HmacSHA256',
      'X-Ca-Timestamp': ts,
    };
    final lines = <String>[
      method.toUpperCase(),
      accept,
      '',
      contentType,
      '',
      for (final e in signed.entries) '${e.key}:${e.value}',
      pathWithQuery,
    ];
    final sts = lines.join('\n');
    final sig =
        base64Encode(Hmac(sha256, utf8.encode(xCaSecret)).convert(utf8.encode(sts)).bytes);
    return {
      ...signed,
      'X-Ca-Signature-Headers': 'X-Ca-Key,X-Ca-Timestamp,X-Ca-Nonce,X-Ca-Signature-Method',
      'X-Ca-Signature': sig,
      'Accept': accept,
      'Content-Type': contentType,
    };
  }

  /// appcode 模式请求。path 以 / 开头。返回解析后的 JSON。
  static Future<Map<String, dynamic>> request(String method, String path,
      {Object? body,
      String? token,
      bool useSecurity = false,
      Map<String, String>? extra}) async {
    final headers = _baseHeaders();
    headers['Authorization'] = 'APPCODE $appcode';
    headers['X-Ca-Nonce'] =
        DateTime.now().microsecondsSinceEpoch.toString();
    if (useSecurity) headers['use_security'] = 'true';
    if (token != null) headers['token'] = token;
    if (extra != null) headers.addAll(extra);
    final url = '$base$path';
    final bodyStr = body == null ? (method == 'GET' ? null : '{}') : jsonEncode(body);
    final resp = await http.Client()
        .send(http.Request(method, Uri.parse(url))
          ..headers.addAll(headers)
          ..body = bodyStr ?? '');
    final text = await resp.stream.bytesToString();
    return _parse(text, resp.statusCode);
  }

  static Map<String, dynamic> _parse(String text, int status) {
    try {
      final j = jsonDecode(text);
      if (j is Map<String, dynamic>) return j;
      return {'raw': text, 'http_status': status};
    } catch (_) {
      return {'raw': text, 'http_status': status};
    }
  }

  static bool ok(Map<String, dynamic> r) =>
      '${r['code'] ?? ''}' == 'success' || '${r['code'] ?? ''}' == '200' || r['success'] == true;

  // ===== 极验 =====
  static Future<Map<String, dynamic>> geetestConfig() =>
      request('GET', '/auth/v1/security/config?type=GEE_TEST_V4');

  /// 服务端校验极验结果 → certifyId（发短信用）
  static Future<String> geetestValidate({
    required String lotNumber,
    required String captchaOutput,
    required String passToken,
    required String genTime,
  }) async {
    final r = await request('POST', '/auth/v1/security/geeTestV4/validate',
        body: {
          'lotNumber': lotNumber,
          'captchaOutput': captchaOutput,
          'passToken': passToken,
          'genTime': genTime,
          'scene': 'mobileChangeSendsms',
        },
        useSecurity: true);
    if (!ok(r)) throw AuthStepException('极验服务端校验失败', '${r['message'] ?? r}');
    final d = r['data'];
    if (d is Map) {
      return '${d['certifyId'] ?? d['challenge'] ?? d['certify_id'] ?? ''}';
    }
    if (d is String && d.isNotEmpty) return d;
    throw AuthStepException('极验校验通过但没有 certifyId', '$r');
  }

  // ===== 短信 =====
  static Future<void> sendSms(String mobile, String challenge) async {
    final signed = _caSign('POST', '/auth/login/sliding/sendSms');
    final r = await request('POST', '/auth/login/sliding/sendSms',
        body: {'mobile': mobile, 'challenge': challenge},
        useSecurity: true,
        extra: signed);
    if (!ok(r)) throw AuthStepException('短信发送失败', '${r['message'] ?? r}');
  }

  // ===== 登录 =====
  static Future<Map<String, dynamic>> mobileCodeLogin(
      String mobile, String code, String deviceId,
      {String deviceModel = 'Pixel 7'}) async {
    final q = Uri(queryParameters: {
      'deviceId': deviceId,
      'hardwareDeviceId': deviceId,
      'deviceModel': deviceModel,
      'deviceType': 'ANDROID',
      'appVersion': appVersion,
      'mobile': mobile,
      'verificationCode': code,
    }).query;
    final r = await request('POST', '/auth/login/mobileCodeLogin?$q',
        body: {}, useSecurity: true);
    if (!ok(r)) throw AuthStepException('登录失败', '${r['message'] ?? r}');
    final tokens = extractTokens(r);
    if ((tokens['token'] ?? '').isEmpty) {
      throw AuthStepException('登录成功但未解析到 token', '$r');
    }
    return tokens;
  }

  // ===== 续期 =====
  static Future<Map<String, dynamic>> refresh(String refreshToken,
      {String deviceId = ''}) async {
    final r = await request('GET',
        '/auth/login/refresh?refreshToken=$refreshToken&deviceId=$deviceId&deviceType=ANDROID');
    if (!ok(r)) throw AuthStepException('token 续期失败', '${r['message'] ?? r}');
    var tokens = extractTokens(r);
    if ((tokens['token'] ?? '').isEmpty && r['data'] is Map) {
      tokens = extractTokens({'data': {'centerTokenDto': r['data']}});
    }
    if ((tokens['token'] ?? '').isEmpty) {
      throw AuthStepException('续期响应无 token', '$r');
    }
    return tokens;
  }

  static Map<String, String> extractTokens(Map<String, dynamic> login) {
    final data = (login['data'] is Map) ? login['data'] as Map : login;
    final ctd = (data['centerTokenDto'] is Map) ? data['centerTokenDto'] as Map : data;
    return {
      'token': '${ctd['token'] ?? ctd['accessToken'] ?? data['token'] ?? data['accessToken'] ?? ''}',
      'refreshToken': '${ctd['refreshToken'] ?? data['refreshToken'] ?? ''}',
      'svcToken': '${ctd['svcToken'] ?? data['svcToken'] ?? ''}',
    };
  }

  // ===== 账号资料 =====
  static Future<Map<String, dynamic>> userInfo(String token) async {
    final t = token.startsWith('bearer') ? token : 'bearer$token';
    return request('GET', '/auth/user/info', token: t);
  }

  // ===== 账号密码登录（当前平台，AES-CBC 加密，无需短信）=====
  /// 与 Weex getEncryptPwd 一致：AES-128-CBC，key=iv=db2139561c9fe068，PKCS7，输出 hex
  static String encryptPassword(String password) {
    final key = encrypt.Key.fromUtf8('db2139561c9fe068');
    final iv = encrypt.IV.fromUtf8('db2139561c9fe068');
    final encrypter = encrypt.Encrypter(
        encrypt.AES(key, mode: encrypt.AESMode.cbc, padding: 'PKCS7'));
    final encrypted = encrypter.encrypt(password, iv: iv);
    return encrypted.bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  /// 账号密码登录（GeeTest challenge + AES 加密密码）
  static Future<Map<String, dynamic>> passwordLogin(
      String mobile, String encryptedPasswordHex, String challenge,
      {String deviceId = '', String deviceModel = 'M2102J2SC'}) async {
    final q = Uri(queryParameters: {
      'deviceId': deviceId,
      'hardwareDeviceId': deviceId,
      'deviceModel': deviceModel,
      'deviceType': 'ANDROID',
      'appVersion': appVersion,
      'username': mobile,
      'password': encryptedPasswordHex,
      'challenge': challenge,
    }).query;
    final r = await request('POST', '/auth/login/sliding/login?$q',
        body: {}, useSecurity: true);
    if (!ok(r)) throw AuthStepException('密码登录失败', '${r['message'] ?? r}');
    final tokens = extractTokens(r);
    if ((tokens['token'] ?? '').isEmpty) {
      throw AuthStepException('密码登录成功但未解析到 token', '$r');
    }
    return tokens;
  }

  // ===== GRIC 桥：token → authCode → GRIC JWT =====
  /// 第 1 步：领克 token 换一次性 accessCode（需 lynkcoAppsecret 头 + 原生签名）
  static Future<String> getAccessCode(String bearerToken) async {
    if (lynkcoAppsecret.isEmpty) {
      throw AuthStepException('GRIC 桥未配置',
          '缺少 lynkcoAppsecret 常量（从官方 App 抓包提取，见 LynkCoHelper geely_env.json）');
    }
    final t = bearerToken.startsWith('bearer') ? bearerToken : 'bearer$bearerToken';
    final path = '/auth/oauth2/access-code';
    // 原生签名 STS: GET\naccept\n\ncontent-type\n\nx-ca-key..\nx-ca-nonce..\nx-ca-timestamp..\npath?query
    final nonce = DateTime.now().microsecondsSinceEpoch.toString();
    final ts = DateTime.now().millisecondsSinceEpoch.toString();
    final date = DateTime.now().toUtc().toHttpDate();
    final query = 'scope=openid&state=vehiclenet';
    final sts = [
      'GET', 'application/json; charset=utf-8', '', 
      'application/x-www-form-urlencoded; charset=utf-8', date,
      'x-ca-key:$xCaKey', 'x-ca-nonce:$nonce', 'x-ca-timestamp:$ts',
      '$path?$query',
    ].join('\n');
    final sig =
        base64Encode(Hmac(sha256, utf8.encode(xCaSecret)).convert(utf8.encode(sts)).bytes);
    final headers = _baseHeaders();
    headers.addAll({
      'Accept': 'application/json; charset=utf-8',
      'Content-Type': 'application/x-www-form-urlencoded; charset=utf-8',
      'x-ca-key': xCaKey,
      'x-ca-nonce': nonce,
      'x-ca-timestamp': ts,
      'x-ca-signature-headers': 'x-ca-nonce,x-ca-timestamp,x-ca-key',
      'x-ca-signature': sig,
      'date': date,
      'appsecret': lynkcoAppsecret,
      'token': t,
      'ca_version': '1',
      'appVersionCode': '4.2.9',
      'appVersionName': '402090100',
      'publicPlatform': 'android',
      'gl_dev_name': 'thyme',
      'gl_dev_model': 'M2102J2SC',
      'gl_dev_brand': 'Xiaomi',
      'gl_dev_platform': 'android',
      'gl_os_version': '33',
      'gl_app_version': '4.2.9',
      'gl_app_build': '402090100',
      'gl_dev_id': officialDevId,
      'gl_user_id': officialUserId,
    });
    final resp = await http.get(Uri.parse('$base$path?scope=openid&state=vehiclenet'),
        headers: headers);
    final j = _parse(resp.body, resp.statusCode);
    final data = j['data'];
    final accessCode = data is Map ? '${data['accessCode'] ?? ''}' : '';
    if (resp.statusCode != 200 || accessCode.isEmpty) {
      throw AuthStepException('access-code 获取失败（HTTP ${resp.statusCode}）', '$j');
    }
    return accessCode;
  }
}

extension HttpDate on DateTime {
  String toHttpDate() {
    const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const mo = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final d = toUtc();
    return '${wd[d.weekday - 1]}, ${d.day.toString().padLeft(2, '0')} ${mo[d.month - 1]} ${d.year} '
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}:${d.second.toString().padLeft(2, '0')} GMT';
  }
}

class AuthStepException implements Exception {
  final String step;
  final String detail;
  AuthStepException(this.step, this.detail);
  @override
  String toString() => '$step: $detail';
}
