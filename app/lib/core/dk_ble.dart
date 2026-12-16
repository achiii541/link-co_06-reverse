import 'package:flutter/services.dart';

/// 自研蓝牙数字钥匙直连桥（Dart 侧）——与原生 DkBleManager 通信。
/// 在 App 内直连车辆 BLE 完成握手与本车控车/遥控泊车（RPA），不跳官方 App。
class DkBle {
  static const _ch = MethodChannel('lk06/native');

  /// 用云端拉取的钥匙凭证启动连接。返回 {ok, reason?}
  static Future<BleResult> start(Map<String, String> key) async {
    try {
      final m = await _ch.invokeMethod<Map>('bleStart', {'key': key});
      return BleResult.fromMap(m ?? {});
    } on MissingPluginException {
      return const BleResult(ok: false, reason: '当前平台不支持蓝牙直连');
    } catch (e) {
      return BleResult(ok: false, reason: '启动失败：$e');
    }
  }

  static Future<void> stop() async {
    try {
      await _ch.invokeMethod('bleStop');
    } catch (_) {}
  }

  static Future<BleStatus> status() async {
    try {
      final m = await _ch.invokeMethod<Map>('bleStatus');
      return BleStatus.fromMap(m ?? {});
    } catch (_) {
      return const BleStatus();
    }
  }

  /// 控车：1 锁 2 解 3 关窗 4 开窗 5 关尾门 6 开尾门 7 寻车
  static Future<BleResult> control(int cmd) async {
    try {
      final m = await _ch.invokeMethod<Map>('bleControl', {'cmd': cmd});
      return BleResult.fromMap(m ?? {});
    } catch (e) {
      return BleResult(ok: false, reason: '$e');
    }
  }

  static Future<BleResult> rpaPrepare() async {
    try {
      final m = await _ch.invokeMethod<Map>('bleRpaPrepare');
      return BleResult.fromMap(m ?? {});
    } catch (e) {
      return BleResult(ok: false, reason: '$e');
    }
  }

  static Future<BleResult> rpaParkIn() async {
    try {
      final m = await _ch.invokeMethod<Map>('bleRpaParkIn');
      return BleResult.fromMap(m ?? {});
    } catch (e) {
      return BleResult(ok: false, reason: '$e');
    }
  }

  /// dir: 1 前进 -1 后退
  static Future<BleResult> rpaHoldStart(int dir) async {
    try {
      final m = await _ch.invokeMethod<Map>('bleRpaHoldStart', {'dir': dir});
      return BleResult.fromMap(m ?? {});
    } catch (e) {
      return BleResult(ok: false, reason: '$e');
    }
  }

  static Future<BleResult> rpaHoldStop() async {
    try {
      final m = await _ch.invokeMethod<Map>('bleRpaHoldStop');
      return BleResult.fromMap(m ?? {});
    } catch (e) {
      return BleResult(ok: false, reason: '$e');
    }
  }

  static Future<BleResult> rpaPause() async => _simple('bleRpaPause');
  static Future<BleResult> rpaContinue() async => _simple('bleRpaContinue');

  static Future<BleResult> rpaExit(String mode) async {
    try {
      final m = await _ch.invokeMethod<Map>('bleRpaExit', {'mode': mode});
      return BleResult.fromMap(m ?? {});
    } catch (e) {
      return BleResult(ok: false, reason: '$e');
    }
  }

  static Future<BleResult> _simple(String method) async {
    try {
      final m = await _ch.invokeMethod<Map>(method);
      return BleResult.fromMap(m ?? {});
    } catch (e) {
      return BleResult(ok: false, reason: '$e');
    }
  }
}

class BleResult {
  final bool ok;
  final String reason;
  final bool pending;
  const BleResult({required this.ok, this.reason = '', this.pending = false});
  factory BleResult.fromMap(Map m) => BleResult(
        ok: m['ok'] == true,
        reason: '${m['reason'] ?? ''}',
        pending: m['pending'] == true,
      );
}

class BleStatus {
  final String state; // idle|scanning|connecting|handshaking|ready|disconnected|error
  final String message;
  final bool ready;
  final bool carLocked;
  final bool hasVehicleStatus;
  final int engine;
  final int doorOpenMask;
  final int trunkOpen;
  final int hoodOpen;
  final int rssi;
  // RPA
  final bool rpaArmed;
  final int rpaMode;
  final bool rpaRspaReady;
  final bool rpaParkInActive;
  final bool rpaParkInPaused;
  final bool rpaSessionStarted;
  final int rpaHoldDir;
  final int rpaStatus;
  final String rpaStatusName;
  final int rpaReason;
  final String rpaReasonText;
  final int rpaAux;
  final bool hasRpaData;
  final int rpaGear;
  final int rpaSpeed;
  final int rpaSlotType;
  final int rpaQuartile;
  final int rpaUpX;
  final int rpaUpY;
  final int rpaDownX;
  final int rpaDownY;
  final int rpaSteer;
  final List<int> rpaPdc;
  final List<String> log;

  const BleStatus({
    this.state = 'idle',
    this.message = '',
    this.ready = false,
    this.carLocked = true,
    this.hasVehicleStatus = false,
    this.engine = 0,
    this.doorOpenMask = 0,
    this.trunkOpen = 0,
    this.hoodOpen = 0,
    this.rssi = 0,
    this.rpaArmed = false,
    this.rpaMode = 0,
    this.rpaRspaReady = false,
    this.rpaParkInActive = false,
    this.rpaParkInPaused = false,
    this.rpaSessionStarted = false,
    this.rpaHoldDir = 0,
    this.rpaStatus = -1,
    this.rpaStatusName = '',
    this.rpaReason = 0,
    this.rpaReasonText = '',
    this.rpaAux = 0,
    this.hasRpaData = false,
    this.rpaGear = 0,
    this.rpaSpeed = 0,
    this.rpaSlotType = 0,
    this.rpaQuartile = 0,
    this.rpaUpX = 0,
    this.rpaUpY = 0,
    this.rpaDownX = 0,
    this.rpaDownY = 0,
    this.rpaSteer = 0,
    this.rpaPdc = const [],
    this.log = const [],
  });

  factory BleStatus.fromMap(Map m) {
    int iv(String k) => (m[k] as num?)?.toInt() ?? 0;
    final pdc = (m['rpaPdc'] is List) ? (m['rpaPdc'] as List).map((e) => (e as num).toInt()).toList() : <int>[];
    final logs = (m['log'] is List) ? (m['log'] as List).map((e) => '$e').toList() : <String>[];
    return BleStatus(
      state: '${m['state'] ?? 'idle'}',
      message: '${m['message'] ?? ''}',
      ready: m['ready'] == true,
      carLocked: m['carLocked'] == true,
      hasVehicleStatus: m['hasVehicleStatus'] == true,
      engine: iv('engine'),
      doorOpenMask: iv('doorOpenMask'),
      trunkOpen: iv('trunkOpen'),
      hoodOpen: iv('hoodOpen'),
      rssi: iv('rssi'),
      rpaArmed: m['rpaArmed'] == true,
      rpaMode: iv('rpaMode'),
      rpaRspaReady: m['rpaRspaReady'] == true,
      rpaParkInActive: m['rpaParkInActive'] == true,
      rpaParkInPaused: m['rpaParkInPaused'] == true,
      rpaSessionStarted: m['rpaSessionStarted'] == true,
      rpaHoldDir: iv('rpaHoldDir'),
      rpaStatus: m['rpaStatus'] is num ? (m['rpaStatus'] as num).toInt() : -1,
      rpaStatusName: '${m['rpaStatusName'] ?? ''}',
      rpaReason: iv('rpaReason'),
      rpaReasonText: '${m['rpaReasonText'] ?? ''}',
      rpaAux: iv('rpaAux'),
      hasRpaData: m['hasRpaData'] == true,
      rpaGear: iv('rpaGear'),
      rpaSpeed: iv('rpaSpeed'),
      rpaSlotType: iv('rpaSlotType'),
      rpaQuartile: iv('rpaQuartile'),
      rpaUpX: iv('rpaUpX'),
      rpaUpY: iv('rpaUpY'),
      rpaDownX: iv('rpaDownX'),
      rpaDownY: iv('rpaDownY'),
      rpaSteer: iv('rpaSteer'),
      rpaPdc: pdc,
      log: logs,
    );
  }
}
