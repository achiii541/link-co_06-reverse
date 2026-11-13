import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// 领克老协议（2020 xchanger API）—— 完全独立于 GRIC：
/// 账号密码登录（无验证码）→ accessToken → 车况 + 控制
/// 实测 2026-11-12：登录端点存活（返回业务校验错误）
class XchangerClient {
  static const host = 'https://api.xchanger.cn';
  static const appId = 'xiaokanl';

  String? accessToken;
  String? userId;
  String? refreshToken;

  XchangerClient({this.accessToken, this.userId});

  static String md5Hash(String input) =>
      md5.convert(utf8.encode(input)).toString();

  Map<String, String> _headers({bool form = false}) => {
        'Accept': 'application/json;charset=UTF-8',
        'X-APP-ID': appId,
        'X-OPERATOR-CODE': 'LYNKCO',
        'Content-Type': form
            ? 'application/x-www-form-urlencoded'
            : 'application/json',
        'User-Agent': 'okhttp/4.9.3',
        if (accessToken != null) 'authorization': accessToken!,
      };

  /// 账号密码登录（无验证码）。password 明文，内部 MD5。
  Future<XchSession> login(String username, String password) async {
    final md5 = md5Hash(password);
    final resp = await http.post(
      Uri.parse('$host/api/v1/user/login'),
      headers: _headers(form: true),
      body: 'username=$username&password=$md5',
    );
    final j = jsonDecode(resp.body) as Map<String, dynamic>;
    if (j['resultMessage'] != 'Success') {
      throw XchException('登录失败: ${j['resultMessage'] ?? resp.body}');
    }
    accessToken = j['accessToken'] as String?;
    userId = '${j['userId']}';
    refreshToken = j['refreshToken'] as String?;
    return XchSession(
      token: accessToken!,
      userId: userId!,
      refreshToken: refreshToken ?? '',
    );
  }

  /// 车辆列表（车牌/VIN/车型）
  Future<List<Map<String, dynamic>>> vehicles() async {
    final resp = await http.get(
      Uri.parse('$host/device_platform/user/vehicle?id=$userId'),
      headers: _headers(),
    );
    final j = jsonDecode(resp.body);
    final list = j['data'];
    if (list is List) {
      return list.cast<Map<String, dynamic>>();
    }
    throw XchException('车辆列表获取失败: $j');
  }

  /// 实时车况（老协议字段结构，由调用方映射）
  Future<Map<String, dynamic>> status(String vin) async {
    final resp = await http.get(
      Uri.parse('$host/geelyTCAccess/tcservices/vehicle/status/$vin'
          '?userId=$userId&latest=false&target=more%2Cbasic'),
      headers: _headers(),
    );
    if (resp.statusCode != 200) {
      throw XchException('状态获取失败 HTTP ${resp.statusCode}');
    }
    final j = jsonDecode(resp.body) as Map<String, dynamic>;
    final data = j['data'];
    if (data is Map<String, dynamic>) return data;
    throw XchException('状态响应无 data: $j');
  }

  /// 车控指令（老协议 RES/RDL/RDU/RHL/RTC 家族）
  Future<String> control(String vin, String serviceId, String command,
      {List<Map<String, String>>? serviceParameters}) async {
    final body = <String, dynamic>{
      'command': command,
      'creator': 'tc',
      'serviceId': serviceId,
      'timestamp': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'userId': userId,
      if (serviceParameters != null) 'serviceParameters': serviceParameters,
    };
    final resp = await http.put(
      Uri.parse('$host/geelyTCAccess/tcservices/vehicle/telematics/$vin'),
      headers: _headers(),
      body: jsonEncode(body),
    );
    final j = jsonDecode(resp.body) as Map<String, dynamic>;
    // resultMessage Success = 受理成功（executionStatus 等字段视车端响应）
    if (j['resultMessage'] != 'Success' && j['resultStatus'] != 0) {
      throw XchException('指令失败: ${j['resultMessage'] ?? resp.body}');
    }
    return jsonEncode(j);
  }
}

class XchSession {
  final String token;
  final String userId;
  final String refreshToken;
  XchSession({required this.token, required this.userId, required this.refreshToken});
}

class XchException implements Exception {
  final String msg;
  XchException(this.msg);
  @override
  String toString() => msg;
}
