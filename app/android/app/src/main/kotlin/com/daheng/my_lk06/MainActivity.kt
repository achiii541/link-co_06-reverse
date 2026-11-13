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
