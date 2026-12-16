import 'dart:async';
import 'package:flutter/services.dart';

/// 蓝牙数字钥匙桥接（Dart 侧）：与 Android 原生 DkBridge 通信。
/// 依赖官方领克 App（com.lynkco.customer）已安装且登录过——蓝牙钥匙凭证由官方 SDK 持有，
/// 本 App 只负责：扫广播 → 交给官方 SDK 鉴权连接 → 代点官方通知栏解锁/上锁 → 拉起官方泊车/钥匙页。
class DkBridge {
  static const _ch = MethodChannel('lk06/native');

  /// 状态：installed / bluetooth(on|off|unsupported) / blePermitted / notificationFound /
  /// notificationText / connected / gattConnections / listenerEnabled / listenerConnected /
  /// lastCarName / lastCarRssi / sdk
  static Future<DkStatus> status() async {
    try {
      final m = await _ch.invokeMethod<Map>('dkStatus');
      return DkStatus.fromMap(m ?? {});
    } on MissingPluginException {
      return const DkStatus(unsupported: true);
    } catch (_) {
      return const DkStatus(unsupported: true);
    }
  }

  static Future<bool> enableBluetooth() async {
    try {
      return await _ch.invokeMethod<bool>('dkEnableBluetooth') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestBlePermissions() async {
    try {
      return await _ch.invokeMethod<bool>('requestBlePermissions') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 扫描车辆 BLE 广播并唤醒官方钥匙 SDK。返回 Map {ok, name?, rssi?, address?, reason?}
  static Future<DkScanResult> scanAndWake({int timeoutMs = 12000}) async {
    try {
      final m = await _ch.invokeMethod<Map>('dkScanAndWake', {'timeoutMs': timeoutMs});
      final mm = m ?? {};
      return DkScanResult(
        ok: mm['ok'] == true,
        name: '${mm['name'] ?? ''}',
        rssi: (mm['rssi'] as num?)?.toInt() ?? 0,
        address: '${mm['address'] ?? ''}',
        reason: '${mm['reason'] ?? ''}',
      );
    } on MissingPluginException {
      return const DkScanResult(ok: false, reason: '当前平台不支持蓝牙桥接');
    } catch (e) {
      return DkScanResult(ok: false, reason: '扫描失败：$e');
    }
  }

  /// 代点官方通知栏的解锁/上锁按钮。want = 'lock' | 'unlock'
  static Future<DkCtrlResult> triggerControl(String want) async {
    try {
      final m = await _ch.invokeMethod<Map>('dkTriggerControl', {'want': want});
      final mm = m ?? {};
      return DkCtrlResult(
        ok: mm['ok'] == true,
        via: '${mm['via'] ?? ''}',
        title: '${mm['title'] ?? ''}',
        reason: '${mm['reason'] ?? ''}',
      );
    } catch (e) {
      return DkCtrlResult(ok: false, reason: '下发失败：$e');
    }
  }

  static Future<Map<String, dynamic>> readNotification() async {
    try {
      final m = await _ch.invokeMethod<Map>('dkReadNotification');
      return Map<String, dynamic>.from(m ?? {});
    } catch (_) {
      return {};
    }
  }

  static Future<bool> openNotificationSettings() async {
    try {
      return await _ch.invokeMethod<bool>('openNotificationSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openBlePermissionSettings() async {
    try {
      return await _ch.invokeMethod<bool>('openBlePermissionSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openOfficialApp() async {
    try {
      return await _ch.invokeMethod<bool>('openOfficialApp') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 通过 lynkco:// 深链打开官方 App 页面
  static Future<bool> openOfficialRoute(String url) async {
    try {
      return await _ch.invokeMethod<bool>('openOfficialRoute', {'url': url}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 直接拉起官方 Activity（需官方未导出则失败）
  static Future<bool> openOfficialActivity(String cls) async {
    try {
      return await _ch.invokeMethod<bool>('openOfficialActivity', {'cls': cls}) ?? false;
    } catch (_) {
      return false;
    }
  }
}

class DkStatus {
  final bool unsupported;
  final bool installed;
  final String bluetooth; // on | off | unsupported
  final bool blePermitted;
  final bool notificationFound;
  final String notificationText;
  final bool connected;
  final int gattConnections;
  final bool listenerEnabled;
  final bool listenerConnected;
  final String lastCarName;
  final int lastCarRssi;

  const DkStatus({
    this.unsupported = false,
    this.installed = false,
    this.bluetooth = 'off',
    this.blePermitted = false,
    this.notificationFound = false,
    this.notificationText = '',
    this.connected = false,
    this.gattConnections = 0,
    this.listenerEnabled = false,
    this.listenerConnected = false,
    this.lastCarName = '',
    this.lastCarRssi = 0,
  });

  factory DkStatus.fromMap(Map m) => DkStatus(
        installed: m['installed'] == true,
        bluetooth: '${m['bluetooth'] ?? 'off'}',
        blePermitted: m['blePermitted'] == true,
        notificationFound: m['notificationFound'] == true,
        notificationText: '${m['notificationText'] ?? ''}',
        connected: m['connected'] == true,
        gattConnections: (m['gattConnections'] as num?)?.toInt() ?? 0,
        listenerEnabled: m['listenerEnabled'] == true,
        listenerConnected: m['listenerConnected'] == true,
        lastCarName: '${m['lastCarName'] ?? ''}',
        lastCarRssi: (m['lastCarRssi'] as num?)?.toInt() ?? 0,
      );
}

class DkScanResult {
  final bool ok;
  final String name;
  final int rssi;
  final String address;
  final String reason;
  const DkScanResult({required this.ok, this.name = '', this.rssi = 0, this.address = '', this.reason = ''});
}

class DkCtrlResult {
  final bool ok;
  final String via;
  final String title;
  final String reason;
  const DkCtrlResult({required this.ok, this.via = '', this.title = '', this.reason = ''});
}
