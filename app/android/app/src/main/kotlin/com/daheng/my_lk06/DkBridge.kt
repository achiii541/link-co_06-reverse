package com.daheng.my_lk06

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.service.notification.StatusBarNotification
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject

/**
 * 领克蓝牙数字钥匙桥接（无 root 方案，纯合法公开通道）：
 * 1. 扫描车辆 BLE 广播（吉利数字钥匙特征：Company ID 0x01FE / 0xFDFD 服务 UUID /
 *    GeelyVehicle 设备名），把 ScanResult 交给官方 App 已导出的 MiuiService，
 *    由官方钥匙 SDK 自动完成 V2 鉴权与蓝牙连接；
 * 2. 解析官方 App 常驻通知栏「上锁 / 解锁」按钮的 PendingIntent 并代点，
 *    实现与官方 App 相同的蓝牙 RKE 控车；
 * 3. 拉起官方 App 内的泊车 / 钥匙 / 温控页面（lynkco:// scheme）。
 *
 * 不读取官方 App 私有存储、不需要 root、不破解任何密钥。
 */
object DkBridge {
    private const val TAG = "LkDkBridge"
    const val GEELY_PKG = "com.lynkco.customer"
    private const val MIUI_SERVICE = "com.ecarx.blekey.thirdadapter.service.MiuiService"
    private const val MIUI_RECEIVER = "com.ecarx.blekey.thirdadapter.receiver.MiuiReceiver"
    private const val GLDK_SERVICE = "com.geely.lib.dk.ble.GLDkConnectionService"
    private const val DK_BG_SERVICE = "com.geely.snc.digitalkey.base.service.DigitalKeyBgService"

    private const val ACTION_MIUI_SERVICE = "com.geely.geometry.miuiservice.action"
    private const val ACTION_MIUI_CONSUMER = "com.geely.consumer.miuiservice.action"
    private const val ACTION_DK_START = "com.zeekr.snc.service.action.DK_START"
    private const val ACTION_PENDING_SCAN = "com.geely.pendintent.scanresult"
    private const val ACTION_NOTIFICATION_CTRL = "com.snc.dk.rv.notification.ctrl"
    private const val ACTION_REMOTE_VIEW_CLICK = "com.geely.cockpit.ble.RemoteViewClick"
    private const val EXTRA_CMD = "com.extra.cmd"

    // DkControlType15: Lock=1, Unlock=2
    private const val CTRL_LOCK = 1
    private const val CTRL_UNLOCK = 2

    private val main = Handler(Looper.getMainLooper())
    private var scanning = false
    private var scanCallback: ScanCallback? = null
    private var scanTimeout: Runnable? = null
    @Volatile var lastCarName: String = ""
    @Volatile var lastCarRssi: Int = 0
    @Volatile var lastCarAddress: String = ""
    private var boundKeepAlive = false

    // ===== 官方 App 检测与启动 =====
    fun isOfficialInstalled(ctx: Context): Boolean = try {
        ctx.packageManager.getPackageInfo(GEELY_PKG, 0)
        true
    } catch (_: Throwable) {
        false
    }

    fun launchOfficial(ctx: Context): Boolean {
        if (!isOfficialInstalled(ctx)) return false
        return try {
            val i = ctx.packageManager.getLaunchIntentForPackage(GEELY_PKG) ?: return false
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            ctx.startActivity(i)
            true
        } catch (e: Throwable) {
            Log.w(TAG, "launchOfficial fail: ${e.message}")
            false
        }
    }

    /** 通过 lynkco:// 深链打开官方 App 指定页面（RouteFilterActivity 处理） */
    fun openOfficialRoute(ctx: Context, url: String): Boolean {
        if (!isOfficialInstalled(ctx)) return false
        return try {
            val i = Intent(Intent.ACTION_VIEW, android.net.Uri.parse(url))
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            ctx.startActivity(i)
            true
        } catch (e: Throwable) {
            Log.w(TAG, "openRoute fail: ${e.message}")
            false
        }
    }

    fun openOfficialActivity(ctx: Context, cls: String): Boolean {
        if (!isOfficialInstalled(ctx)) return false
        return try {
            val i = Intent()
            i.component = ComponentName(GEELY_PKG, cls)
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            ctx.startActivity(i)
            true
        } catch (e: Throwable) {
            Log.w(TAG, "openActivity($cls) fail: ${e.message}")
            false
        }
    }

    // ===== 蓝牙开关状态 =====
    fun bluetoothState(ctx: Context): String {
        val bm = ctx.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = bm?.adapter ?: BluetoothAdapter.getDefaultAdapter()
        return when {
            adapter == null -> "unsupported"
            !adapter.isEnabled -> "off"
            else -> "on"
        }
    }

    fun bluetoothName(ctx: Context): String {
        val bm = ctx.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = bm?.adapter ?: BluetoothAdapter.getDefaultAdapter()
        return try { adapter?.name ?: "" } catch (_: SecurityException) { "" }
    }

    fun enableBluetooth(): Boolean {
        return try {
            val adapter = BluetoothAdapter.getDefaultAdapter() ?: return false
            if (adapter.isEnabled) return true
            @Suppress("DEPRECATION")
            adapter.enable()
        } catch (_: Throwable) { false }
    }

    /** 检查并请求运行时蓝牙权限（不弹窗；返回是否已全部授予）。由 Flutter 侧决定是否引导。 */
    fun hasBlePermissions(ctx: Context): Boolean {
        if (Build.VERSION.SDK_INT >= 31) {
            return ctx.checkSelfPermission(android.Manifest.permission.BLUETOOTH_SCAN) == PackageManager.PERMISSION_GRANTED &&
                    ctx.checkSelfPermission(android.Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
        }
        return ctx.checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
    }

    fun openNotificationAccessSettings(ctx: Context): Boolean {
        return try {
            val i = Intent("android.settings.ACTION_NOTIFICATION_LISTENER_SETTINGS")
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            ctx.startActivity(i)
            true
        } catch (e: Throwable) {
            Log.w(TAG, "openNotifSettings: ${e.message}")
            false
        }
    }

    // ===== 扫描车辆广播并唤醒官方钥匙 SDK =====
    /**
     * 吉利数字钥匙广播识别（严格版，避免把普通 BLE 设备误判成车辆）：
     * - 名称以 GeelyVehicle / LynkCo / Lynk 开头（官方钥匙广播命名）；
     * - 或厂商数据 Company ID 0x01FE 且数据长度 >= 4（吉利/UAES 数字钥匙 V2 厂商帧）；
     * - 或原始广播含 15FF 厂商帧且 vendor 字段为 6（吉利系）或名称本身是吉利车辆名。
     * 其余 0xFDFD 服务 UUID 等泛特征不足以区分车辆与其他 BLE 设备，不单独作为依据。
     */
    private fun looksLikeGeelyVehicle(r: ScanResult): Boolean {
        val rec = r.scanRecord ?: return false
        val name = (rec.deviceName ?: try { r.device?.name } catch (_: Throwable) { null } ?: "").trim()
        if (name.startsWith("GeelyVehicle", ignoreCase = true) ||
            name.startsWith("LynkCo", ignoreCase = true) ||
            name.startsWith("Lynk", ignoreCase = true)
        ) return true
        // 0x01FE 厂商数据（≥4 字节才算有效吉利钥匙帧）
        try {
            val mfg = rec.getManufacturerSpecificData(0x01FE)
            if (mfg != null && mfg.size >= 4) return true
        } catch (_: Throwable) {}
        // 原始字节中的 15FF 厂商帧：需校验 vendor=6（吉利系）或为吉利名称设备
        val bytes = rec.bytes
        if (bytes != null && bytes.size > 12) {
            val hex = bytes.joinToString("") { "%02X".format(it) }
            val idx = hex.indexOf("15FF")
            if (idx >= 0 && idx + 4 + 16 <= hex.length) {
                val payload = hex.substring(idx + 4, idx + 4 + 16)
                if (payload.length >= 8) {
                    val vendor = payload.substring(4, 6).toIntOrNull(16) ?: -1
                    if (vendor == 6) return true
                }
            }
        }
        return false
    }

    private val keepAliveConn = object : android.content.ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, service: android.os.IBinder?) {}
        override fun onServiceDisconnected(name: ComponentName?) {}
    }

    fun prepareKeepAlive(ctx: Context) {
        if (!isOfficialInstalled(ctx) || boundKeepAlive) return
        try {
            val i = Intent(ACTION_MIUI_SERVICE)
            i.component = ComponentName(GEELY_PKG, MIUI_SERVICE)
            ctx.bindService(i, keepAliveConn, Context.BIND_AUTO_CREATE or Context.BIND_IMPORTANT)
            boundKeepAlive = true
        } catch (e: Throwable) {
            Log.w(TAG, "prepareKeepAlive: ${e.message}")
        }
    }

    /** 把 ScanResult 交给官方 MiuiService / MiuiReceiver，由官方 SDK 完成鉴权连接 */
    private fun wakeOfficial(ctx: Context, r: ScanResult) {
        val carId = (r.device?.name ?: "").trim().ifEmpty { "lynkco-ble" }
        try {
            val i = Intent(ACTION_MIUI_CONSUMER)
            i.component = ComponentName(GEELY_PKG, MIUI_SERVICE)
            i.putExtra("setCarId", carId)
            i.putExtra("ScanResult", r)
            ctx.startService(i)
        } catch (e: Throwable) {
            Log.w(TAG, "MiuiService consumer: ${e.message}")
        }
        try {
            val i = Intent(ACTION_MIUI_SERVICE)
            i.component = ComponentName(GEELY_PKG, MIUI_SERVICE)
            i.putExtra("setCarId", carId)
            i.putExtra("ScanResult", r)
            ctx.startService(i)
        } catch (e: Throwable) {
            Log.w(TAG, "MiuiService: ${e.message}")
        }
        try {
            val i = Intent(ACTION_MIUI_CONSUMER)
            i.component = ComponentName(GEELY_PKG, MIUI_RECEIVER)
            i.putExtra("setCarId", carId)
            i.putExtra("ScanResult", r)
            ctx.sendBroadcast(i)
        } catch (e: Throwable) {
            Log.w(TAG, "MiuiReceiver: ${e.message}")
        }
        try {
            val i = Intent()
            i.component = ComponentName(GEELY_PKG, GLDK_SERVICE)
            i.putExtra("setCarId", carId)
            ctx.startService(i)
        } catch (_: Throwable) {}
        if (Build.VERSION.SDK_INT < 34) {
            try {
                val i = Intent(ACTION_DK_START)
                i.component = ComponentName(GEELY_PKG, DK_BG_SERVICE)
                i.putExtra("setCarId", carId)
                i.putExtra("ScanResult", r)
                ctx.startService(i)
            } catch (_: Throwable) {}
        }
        prepareKeepAlive(ctx)
    }

    /**
     * 扫描（默认 12 秒），发现车辆广播后交给官方钥匙 SDK 并返回信息。
     * 结果通过 callback 回到主线程。
     */
    fun scanAndWake(ctx: Context, timeoutMs: Int, cb: (Map<String, Any?>) -> Unit) {
        if (!isOfficialInstalled(ctx)) {
            cb(mapOf("ok" to false, "reason" to "未安装领克官方 App（com.lynkco.customer），蓝牙钥匙依赖官方 SDK"))
            return
        }
        val bm = ctx.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = bm?.adapter ?: BluetoothAdapter.getDefaultAdapter()
        if (adapter == null) {
            cb(mapOf("ok" to false, "reason" to "设备不支持蓝牙"))
            return
        }
        if (!adapter.isEnabled) {
            cb(mapOf("ok" to false, "reason" to "蓝牙未开启，请先打开手机蓝牙"))
            return
        }
        if (scanning) {
            cb(mapOf("ok" to false, "reason" to "正在扫描中"))
            return
        }
        scanning = true
        val scanner = adapter.bluetoothLeScanner
        if (scanner == null) {
            scanning = false
            cb(mapOf("ok" to false, "reason" to "蓝牙扫描器不可用"))
            return
        }
        val found = java.util.concurrent.atomic.AtomicBoolean(false)
        val filter = ScanFilter.Builder().setServiceUuid(android.os.ParcelUuid.fromString("0000fdfd-0000-1000-8000-00805f9b34fb")).build()
        val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
        val cbObj = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, result: ScanResult?) {
                val r = result ?: return
                if (found.get()) return
                if (!looksLikeGeelyVehicle(r)) return
                found.set(true)
                lastCarName = (r.scanRecord?.deviceName ?: r.device?.name ?: "").trim()
                lastCarRssi = r.rssi
                lastCarAddress = try { r.device?.address ?: "" } catch (_: Throwable) { "" }
                Log.i(TAG, "车辆广播命中: name=$lastCarName rssi=$lastCarRssi")
                wakeOfficial(ctx, r)
                stopScan(ctx)
                cb(mapOf("ok" to true, "name" to lastCarName, "rssi" to lastCarRssi, "address" to lastCarAddress))
            }
            override fun onScanFailed(errorCode: Int) {
                Log.w(TAG, "scan failed $errorCode")
                if (found.compareAndSet(false, true)) {
                    stopScan(ctx)
                    cb(mapOf("ok" to false, "reason" to "蓝牙扫描失败（$errorCode）"))
                }
            }
        }
        scanCallback = cbObj
        try {
            // 同时带 filter 与不过滤扫描（部分车机广播不带 FDFD UUID）
            scanner.startScan(null, settings, cbObj)
        } catch (e: Throwable) {
            scanning = false
            scanCallback = null
            cb(mapOf("ok" to false, "reason" to "无法启动蓝牙扫描：${e.message}"))
            return
        }
        val timeout = Runnable {
            if (found.compareAndSet(false, true)) {
                stopScan(ctx)
                cb(mapOf("ok" to false, "reason" to "附近未发现车辆蓝牙广播，请靠近车辆后重试"))
            }
        }
        scanTimeout = timeout
        main.postDelayed(timeout, timeoutMs.toLong().coerceIn(3000, 30000))
    }

    private fun stopScan(ctx: Context) {
        try {
            scanCallback?.let { cb ->
                val bm = ctx.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
                val adapter = bm?.adapter ?: BluetoothAdapter.getDefaultAdapter()
                adapter?.bluetoothLeScanner?.stopScan(cb)
            }
        } catch (_: Throwable) {}
        scanCallback = null
        scanning = false
        scanTimeout?.let { main.removeCallbacks(it) }
        scanTimeout = null
    }

    // ===== 通知栏桥接：读取官方 App 常驻通知栏的上锁/解锁按钮 =====
    /**
     * 返回官方 App 当前通知里可用的控件：
     * { connected: bool, actions: [{key, title, notificationKey, actionIndex}], statusText }
     */
    fun readDkNotification(ctx: Context): Map<String, Any?> {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return mapOf("ok" to false, "reason" to "No NotificationManager")
        return try {
            val list = nm.activeNotifications ?: emptyArray()
            val actions = JSONArray()
            var statusText = ""
            var found = false
            for (sbn in list) {
                if (sbn.packageName != GEELY_PKG) continue
                val n: Notification = sbn.notification
                val extras = n.extras
                val title = extras?.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
                val text = extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString() ?: ""
                val big = extras?.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString() ?: ""
                val sub = extras?.getCharSequence(Notification.EXTRA_SUB_TEXT)?.toString() ?: ""
                val all = listOf(title, text, big, sub).joinToString(" ")
                if (!all.contains("钥匙") && !all.contains("解锁") && !all.contains("上锁") && !all.contains("车锁")) continue
                found = true
                statusText = all.trim()
                // 通知自带的 action 按钮（若官方把按钮放进了 actions）
                n.actions?.forEachIndexed { idx, a ->
                    val t = a.title?.toString() ?: ""
                    if (t.isNotEmpty()) {
                        actions.put(JSONObject().apply {
                            put("key", sbn.key)
                            put("title", t)
                            put("index", idx)
                            put("source", "action")
                        })
                    }
                }
            }
            mapOf(
                "ok" to true,
                "found" to found,
                "statusText" to statusText,
                "actions" to actions.toString(),
                "hasCustomView" to true
            )
        } catch (e: Throwable) {
            mapOf("ok" to false, "reason" to "读取通知失败：${e.message}")
        }
    }

    /**
     * 代点官方通知栏按钮：
     * 1) 若通知 action 中有对应文本的按钮，直接 actionIntent.send()；
     * 2) 否则发官方钥匙通知控件广播（DkControlType15: 1=锁 2=解）。
     * [want] = "lock" / "unlock"
     */
    fun triggerDkControl(ctx: Context, want: String): Map<String, Any?> {
        if (!isOfficialInstalled(ctx)) return mapOf("ok" to false, "reason" to "未安装领克官方 App")
        val cmd = if (want == "unlock") CTRL_UNLOCK else CTRL_LOCK
        val titleHint = if (want == "unlock") "解锁" else "上锁"
        // 0) 通知监听服务已授权：直接让它代点官方通知里的 PendingIntent
        try {
            val l = DkNotificationListener.instance
            if (l != null) {
                val clicked = l.clickDkAction(want)
                if (clicked) {
                    Log.i(TAG, "监听服务代点通知按钮成功: $want")
                    return mapOf("ok" to true, "via" to "listener_click", "title" to titleHint)
                }
            }
        } catch (e: Throwable) {
            Log.w(TAG, "listener click fail: ${e.message}")
        }
        // 1) 再尝试直接读通知 action
        try {
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            val list = nm?.activeNotifications ?: emptyArray()
            for (sbn in list) {
                if (sbn.packageName != GEELY_PKG) continue
                val n = sbn.notification
                val actions = n.actions ?: continue
                for (a in actions) {
                    val t = a.title?.toString() ?: ""
                    if (t.contains(titleHint)) {
                        a.actionIntent.send()
                        Log.i(TAG, "通知 action 点击成功: $t")
                        return mapOf("ok" to true, "via" to "notification_action", "title" to t)
                    }
                }
            }
        } catch (e: Throwable) {
            Log.w(TAG, "notification action fail: ${e.message}")
        }
        // 2) 官方通知控件广播兜底
        try {
            val i = Intent(ACTION_NOTIFICATION_CTRL)
            i.setPackage(GEELY_PKG)
            i.putExtra(EXTRA_CMD, cmd)
            ctx.sendBroadcast(i)
            val rv = Intent(ACTION_REMOTE_VIEW_CLICK)
            rv.setPackage(GEELY_PKG)
            rv.putExtra(EXTRA_CMD, cmd)
            rv.putExtra("ctrlType", cmd)
            ctx.sendBroadcast(rv)
            Log.i(TAG, "已发送通知控制广播 cmd=$cmd")
            return mapOf("ok" to true, "via" to "notification_broadcast", "cmd" to cmd)
        } catch (e: Throwable) {
            return mapOf("ok" to false, "reason" to "发送控制失败：${e.message}")
        }
    }

    // ===== 车辆定位/蓝牙状态汇总（UI 展示）=====
    fun dkStatus(ctx: Context): Map<String, Any?> {
        val installed = isOfficialInstalled(ctx)
        val bt = bluetoothState(ctx)
        var notifFound = false
        var notifText = ""
        var connected = false
        try {
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            val list = nm?.activeNotifications ?: emptyArray()
            for (sbn in list) {
                if (sbn.packageName != GEELY_PKG) continue
                val e = sbn.notification.extras
                val title = e?.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
                val text = e?.getCharSequence(Notification.EXTRA_TEXT)?.toString() ?: ""
                val all = "$title $text"
                if (all.contains("钥匙") || all.contains("解锁") || all.contains("上锁") || all.contains("车锁")) {
                    notifFound = true
                    notifText = all.trim()
                    if (all.contains("已连接") || all.contains("连接好") || all.contains("已认证")) connected = true
                }
            }
        } catch (_: Throwable) {}
        var gattCount = 0
        try {
            val bm = ctx.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            gattCount = bm?.getConnectedDevices(android.bluetooth.BluetoothProfile.GATT)?.size ?: 0
        } catch (_: Throwable) {}
        val listenerConnected = DkNotificationListener.connected
        val listenerNotifFound = DkNotificationListener.notifFound
        if (listenerNotifFound) {
            notifFound = true
            notifText = DkNotificationListener.notifText
            if (!connected && (notifText.contains("已连接") || notifText.contains("连接好") || notifText.contains("已认证"))) {
                connected = true
            }
        }
        // 特权检测：是否已授予「通知使用权」（enabled listeners）
        var listenerEnabled = false
        try {
            val flat = android.provider.Settings.Secure.getString(
                ctx.contentResolver, "enabled_notification_listeners"
            ) ?: ""
            listenerEnabled = flat.contains(ctx.packageName)
        } catch (_: Throwable) {}
        return mapOf(
            "installed" to installed,
            "bluetooth" to bt,
            "blePermitted" to hasBlePermissions(ctx),
            "notificationFound" to notifFound,
            "notificationText" to notifText,
            "connected" to connected,
            "gattConnections" to gattCount,
            "listenerEnabled" to listenerEnabled,
            "listenerConnected" to listenerConnected,
            "lastCarName" to lastCarName,
            "lastCarRssi" to lastCarRssi,
            "sdk" to Build.VERSION.SDK_INT
        )
    }
}
