package com.daheng.my_lk06

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.util.Base64
import android.util.Log
import org.json.JSONObject
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        const val CHANNEL = "lk06/native"
        const val MOD_LOGIN = "/data/data/com.lynkco.customer/files/mmkv/MOD_LOGIN"
        val JWT_RE = Regex("eyJ[A-Za-z0-9+/_-]{50,}\\.[A-Za-z0-9+/_-]{50,}\\.[A-Za-z0-9+/_-]{50,}")

        fun jwtField(jwt: String, field: String): Any? = try {
            val seg = jwt.split(".")[1]
            val normalized = seg.replace('-', '+').replace('_', '/')
            val pad = "=".repeat((4 - normalized.length % 4) % 4)
            val json = String(Base64.decode(normalized + pad, Base64.DEFAULT))
            when (field) {
                "typ" -> JSONObject(json).optString("typ")
                "exp" -> JSONObject(json).optLong("exp")
                else -> null
            }
        } catch (e: Exception) { null }
    }

    private val io = Executors.newSingleThreadExecutor()

    /** 每 15 分钟静默滚动 refreshToken 链（网络可用时；重启后 WorkManager 自动恢复） */
    private fun scheduleGricRefreshChain() {
        try {
            val req = androidx.work.PeriodicWorkRequestBuilder<GricRefreshWorker>(
                15, java.util.concurrent.TimeUnit.MINUTES
            )
                .setConstraints(
                    androidx.work.Constraints.Builder()
                        .setRequiredNetworkType(androidx.work.NetworkType.CONNECTED)
                        .build()
                )
                .build()
            androidx.work.WorkManager.getInstance(applicationContext).enqueueUniquePeriodicWork(
                GricRefreshWorker.WORK_NAME,
                androidx.work.ExistingPeriodicWorkPolicy.KEEP,
                req
            )
            Log.i("GricRefreshWorker", "periodic chain renewal scheduled (15min)")
        } catch (e: Exception) {
            Log.e("GricRefreshWorker", "schedule failed: $e")
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 2026-11-12 access-code 桥打通：App 的 SSO 登录可铸造「自有」GRIC 会话，
        // 其刷新链与官方 App 相互独立 → Worker 续期只消费自有链，不影响官方 App。
        // Dart 侧 refreshGric 只读 flutter.gric_refresh（自有链），root 读取不再写入它。
        scheduleGricRefreshChain()
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // ===== 蓝牙数字钥匙桥接（无 root）=====
                    "dkStatus" -> {
                        try {
                            result.success(DkBridge.dkStatus(applicationContext))
                        } catch (e: Exception) {
                            result.error("DK_STATUS_FAIL", e.message, null)
                        }
                    }
                    "dkEnableBluetooth" -> {
                        try {
                            result.success(DkBridge.enableBluetooth())
                        } catch (e: Exception) {
                            result.error("DK_BT_FAIL", e.message, null)
                        }
                    }
                    "dkScanAndWake" -> {
                        val timeout = call.argument<Int>("timeoutMs") ?: 12000
                        DkBridge.scanAndWake(applicationContext, timeout) { map ->
                            runOnUiThread { result.success(map) }
                        }
                    }
                    "dkReadNotification" -> {
                        try {
                            result.success(DkBridge.readDkNotification(applicationContext))
                        } catch (e: Exception) {
                            result.error("DK_NOTIF_FAIL", e.message, null)
                        }
                    }
                    "dkTriggerControl" -> {
                        val want = call.argument<String>("want") ?: "lock"
                        try {
                            result.success(DkBridge.triggerDkControl(applicationContext, want))
                        } catch (e: Exception) {
                            result.error("DK_CTRL_FAIL", e.message, null)
                        }
                    }
                    "openOfficialApp" -> result.success(DkBridge.launchOfficial(applicationContext))
                    "openOfficialRoute" -> {
                        val url = call.argument<String>("url") ?: ""
                        val ok = if (url.isNotEmpty()) DkBridge.openOfficialRoute(applicationContext, url) else false
                        result.success(ok)
                    }
                    "openOfficialActivity" -> {
                        val cls = call.argument<String>("cls") ?: ""
                        val ok = if (cls.isNotEmpty()) DkBridge.openOfficialActivity(applicationContext, cls) else false
                        result.success(ok)
                    }
                    "openNotificationSettings" -> result.success(DkBridge.openNotificationAccessSettings(applicationContext))
                    "openBlePermissionSettings" -> {
                        try {
                            val i = android.content.Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                            i.data = android.net.Uri.parse("package:$packageName")
                            i.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(i)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "requestBlePermissions" -> {
                        try {
                            if (android.os.Build.VERSION.SDK_INT >= 31) {
                                requestPermissions(
                                    arrayOf(
                                        android.Manifest.permission.BLUETOOTH_SCAN,
                                        android.Manifest.permission.BLUETOOTH_CONNECT
                                    ), 9401
                                )
                            } else {
                                @Suppress("DEPRECATION")
                                requestPermissions(
                                    arrayOf(android.Manifest.permission.ACCESS_FINE_LOCATION), 9401
                                )
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    // ===== BLE 数字钥匙直连（RPA 自动泊车，不依赖官方 App）=====
                    "bleStart" -> {
                        val key = HashMap<String, String>()
                        (call.argument<Map<String, String>>("key") ?: emptyMap()).forEach { (k, v) -> key[k] = v }
                        DkBleManager.start(applicationContext, key) { map -> runOnUiThread { result.success(map) } }
                    }
                    "bleStop" -> {
                        DkBleManager.stop()
                        result.success(true)
                    }
                    "bleStatus" -> result.success(DkBleManager.status())
                    "bleControl" -> {
                        val cmd = call.argument<Int>("cmd") ?: 0
                        DkBleManager.sendControlCmd(cmd) { map -> runOnUiThread { result.success(map) } }
                    }
                    "bleRpaPrepare" -> DkBleManager.prepareRpa { map -> runOnUiThread { result.success(map) } }
                    "bleRpaParkIn" -> DkBleManager.startParkIn { map -> runOnUiThread { result.success(map) } }
                    "bleRpaHoldStart" -> {
                        val dir = call.argument<Int>("dir") ?: 1
                        DkBleManager.startHold(dir) { map -> runOnUiThread { result.success(map) } }
                    }
                    "bleRpaHoldStop" -> DkBleManager.stopHold { map -> runOnUiThread { result.success(map) } }
                    "bleRpaPause" -> DkBleManager.pauseRpa { map -> runOnUiThread { result.success(map) } }
                    "bleRpaContinue" -> DkBleManager.continueRpa { map -> runOnUiThread { result.success(map) } }
                    "bleRpaExit" -> {
                        val mode = call.argument<String>("mode") ?: "cancel"
                        DkBleManager.exitRpa(mode) { map -> runOnUiThread { result.success(map) } }
                    }
                    // ===== 本地 3D 车模资源服务（WebView 通过 http://127.0.0.1:port/ 访问 hero3d）=====
                    "assetServerUrl" -> {
                        val p = AssetServer.ensureStarted(applicationContext)
                        result.success(if (p > 0) "http://127.0.0.1:$p" else "")
                    }
                    "readLoginToken" -> io.execute {
                        try {
                            val p = ProcessBuilder("su", "-c", "cat $MOD_LOGIN")
                                .redirectErrorStream(true)
                                .start()
                            val raw = p.inputStream.readBytes()
                            val errTail = String(raw, Charsets.ISO_8859_1).take(0) // stdout
                            p.waitFor()
                            val text = String(raw, Charsets.ISO_8859_1)
                            // 同一 key 可能有多条历史条目（含过期/被篡改的旧值），
                            // MMKV last-writer-wins 语义 = 取 exp 最新的那条
                            var bestBearer: String? = null
                            var bestBearerExp = 0L
                            var bestRefresh: String? = null
                            var bestRefreshExp = 0L
                            JWT_RE.findAll(text).forEach { m ->
                                val v = m.value
                                val exp = (jwtField(v, "exp") as? Long) ?: 0L
                                when (jwtField(v, "typ")) {
                                    "Bearer" -> if (exp > bestBearerExp) {
                                        bestBearer = v; bestBearerExp = exp
                                    }
                                    "Refresh" -> if (exp > bestRefreshExp) {
                                        bestRefresh = v; bestRefreshExp = exp
                                    }
                                }
                            }
                            if (bestBearer != null) {
                                val map = HashMap<String, String>()
                                map["jwt"] = bestBearer!!
                                if (bestRefresh != null) map["refresh"] = bestRefresh!!
                                map["exp"] = bestBearerExp.toString()
                                result.success(map)
                            } else {
                                result.error("NO_TOKEN",
                                    "bytes=${raw.size} matches=${JWT_RE.findAll(text).count()} exit=${p.exitValue()} head=${text.take(110)}",
                                    null)
                            }
                        } catch (e: Exception) {
                            result.error("ROOT_FAIL", e.message ?: "su 执行失败", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
