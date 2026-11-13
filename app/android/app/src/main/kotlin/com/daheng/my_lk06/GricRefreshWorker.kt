package com.daheng.my_lk06

import android.content.Context
import android.util.Base64
import android.util.Log
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.TreeMap
import java.util.UUID
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * GRIC refreshToken 静默续期 Worker：
 * 每 15 分钟用存储的 refreshToken 调 /refresh/token 铸造新 Bearer，
 * 并存储轮换出的新 refreshToken —— 链条 24 小时滚动，App 关闭也执行。
 */
class GricRefreshWorker(ctx: Context, params: WorkerParameters) : Worker(ctx, params) {

    companion object {
        const val WORK_NAME = "gric_refresh_chain"
        const val TAG = "GricRefreshWorker"
        const val PREFS = "FlutterSharedPreferences"
        const val SECRET = "e70024ed24bda3cbd4a6295ed3fac5aa"
        const val DEVICE_ID = "a0fecfde-af37-4bee-b646-fd96ad5cae5a"
        const val XVI = "Z/6BgBWzqYz9uzNu2N9o9wAXD4Nd8kCGPAPfdc0WYts="
        const val SERIES = "QlgxMS1BMQ=="
        const val APP_ID = "GEELYCNCH001M0001"
        const val PATH = "/ms-midground-user/api/v1.0/user/auth/refresh/token"
        const val HOST = "https://gric-api.geely.com"
        const val K_JWT = "flutter.gric_jwt"
        const val K_REFRESH = "flutter.gric_refresh"
        const val K_LAST = "flutter.gric_worker_last"
        // SSO 会话（app-services 平台）：30 天 refreshToken，Worker 一并无人值守续期
        const val SSO_HOST = "https://app-services.lynkco.com.cn"
        const val SSO_PATH = "/auth/login/refresh"
        const val SSO_DEV = "1491fb5299294e13" // 与 appsecret 绑定的官方设备身份一致
        const val SSO_APPCODE = "3fa3314998bd4195a9fe2df3e85e6a12"
        const val SSO_TENANT = "569001643002"
        const val SSO_CEP = "59701c08ed454a43a9b"
        const val K_SSO_TOKEN = "flutter.app_token"
        const val K_SSO_REFRESH = "flutter.refresh_token"
        const val K_SSO_SVC = "flutter.svc_token"
    }

    override fun doWork(): Result {
        val sp = applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        refreshSso(sp)
        val refresh = sp.getString(K_REFRESH, null)
        if (refresh.isNullOrEmpty()) {
            log("skip: 无存储 refreshToken（自有链未就绪，SSO 桥铸造后 Dart 侧会存入）")
            setResultStatus(sp, "skip:no-own-chain", System.currentTimeMillis())
            return Result.success() // 无自有链时轮询无意义，但保持周期
        }
        return try {
            val body = JSONObject().put("refreshToken", refresh).toString().toByteArray()
            val resp = signedPost(PATH, body)
            val json = JSONObject(resp)
            val code = json.optString("code")
            if (code != "0") {
                val msg = json.optString("msg")
                log("mint rejected: code=$code msg=$msg")
                setResultStatus(sp, "rejected:$msg", System.currentTimeMillis())
                // 授权类失败（token 被消费/失效）→ 链断，等 Dart 侧重新注入种子
                return Result.failure()
            }
            val data = json.optJSONObject("data") ?: JSONObject()
            val newJwt = data.optString("accessToken")
            val newRefresh = data.optString("refreshToken")
            if (newJwt.isNotEmpty()) {
                sp.edit().putString(K_JWT, newJwt)
                    .putString(K_REFRESH, newRefresh)
                    .putString(K_LAST, "ok@" + System.currentTimeMillis())
                    .commit()
                log("mint OK, chain advanced (refresh rotated)")
                Result.success()
            } else {
                log("mint OK but empty accessToken")
                setResultStatus(sp, "empty-token", System.currentTimeMillis())
                Result.retry()
            }
        } catch (e: Exception) {
            log("network/parse error: $e")
            setResultStatus(sp, "error:" + e.message, System.currentTimeMillis())
            Result.retry() // 网络类瞬态 → 退避重试
        }
    }

    /** SSO 会话无人值守续期：/auth/login/refresh（APPCODE 头组，无签名复杂度） */
    private fun refreshSso(sp: android.content.SharedPreferences) {
        val rt = sp.getString(K_SSO_REFRESH, null)
        if (rt.isNullOrEmpty()) {
            setResultStatus(sp, "sso:no-session", System.currentTimeMillis())
            return
        }
        try {
            val q = "$SSO_PATH?refreshToken=$rt&deviceId=$SSO_DEV&deviceType=ANDROID"
            val conn = URL(SSO_HOST + q).openConnection() as HttpURLConnection
            conn.connectTimeout = 20000
            conn.readTimeout = 20000
            conn.setRequestProperty("User-Agent", "okhttp/4.9.3 LynkCo/4.2.3 (Android)")
            conn.setRequestProperty("Accept", "application/json, text/plain, */*")
            conn.setRequestProperty("Content-Type", "application/json; charset=utf-8")
            conn.setRequestProperty("tenantId", SSO_TENANT)
            conn.setRequestProperty("Authentication", "AppId=$SSO_CEP")
            conn.setRequestProperty("Authorization", "APPCODE $SSO_APPCODE")
            conn.setRequestProperty("X-Ca-Nonce", UUID.randomUUID().toString())
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val text = stream?.bufferedReader()?.readText() ?: ""
            conn.disconnect()
            if (code !in 200..299) throw RuntimeException("HTTP $code: ${text.take(120)}")
            val json = JSONObject(text)
            val c = json.optString("code")
            if (c != "success" && c != "200") throw RuntimeException("biz code=$c ${json.optString("message")}")
            val data = json.optJSONObject("data") ?: JSONObject()
            val ctd = data.optJSONObject("centerTokenDto") ?: data
            val token = ctd.optString("token").ifEmpty { ctd.optString("accessToken") }
            val newRt = ctd.optString("refreshToken")
            if (token.isNotEmpty()) {
                sp.edit().apply {
                    putString(K_SSO_TOKEN, token)
                    if (newRt.isNotEmpty()) putString(K_SSO_REFRESH, newRt)
                    val svc = ctd.optString("svcToken")
                    if (svc.isNotEmpty()) putString(K_SSO_SVC, svc)
                }.commit()
                log("SSO refresh OK${if (newRt.isNotEmpty() && newRt != rt) " (rotated)" else ""}")
            }
        } catch (e: Exception) {
            log("SSO refresh error: $e")
            setResultStatus(sp, "sso:error:${e.message}", System.currentTimeMillis())
        }
    }

    private fun signedPost(path: String, body: ByteArray): String {
        val nonce = UUID.randomUUID().toString()
        val ts = System.currentTimeMillis().toString()
        val hdrs = TreeMap<String, String>().apply {
            this["x-api-signature-nonce"] = nonce
            this["x-api-signature-version"] = "2.1"
            this["x-app-id"] = APP_ID
            this["x-app-version"] = "4.2.9"
            this["x-device-brand"] = "xiaomi"
            this["x-device-id"] = DEVICE_ID
            this["x-device-model"] = "M2102J2SC"
            this["x-device-os-version"] = "Android 13 (API 33)"
            this["x-platform"] = "Android"
            this["x-sales-platform"] = "LYNKCO"
            this["x-tenant-id"] = "LYNKCO"
            this["x-timestamp"] = ts
            this["x-tsp-platform"] = "2"
            this["x-vehicle-brand"] = "LYNKCO"
            this["x-vehicle-identifier"] = XVI
            this["x-vehicle-series"] = SERIES
        }
        val sts = StringBuilder("accept-language:zh_CN\n")
        for ((k, v) in hdrs) sts.append("$k:$v\n")
        val md5 = MessageDigest.getInstance("MD5").digest(body)
        sts.append(Base64.encodeToString(md5, Base64.NO_WRAP)).append("\n")
        sts.append("POST\n").append(path)
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(SECRET.toByteArray(), "HmacSHA256"))
        val sig = Base64.encodeToString(mac.doFinal(sts.toString().toByteArray()), Base64.NO_WRAP)

        val conn = URL(HOST + path).openConnection() as HttpURLConnection
        conn.requestMethod = "POST"
        conn.connectTimeout = 20000
        conn.readTimeout = 20000
        conn.doOutput = true
        for ((k, v) in hdrs) conn.setRequestProperty(k.uppercase(), v)
        conn.setRequestProperty("accept-language", "zh_CN")
        conn.setRequestProperty("X-SIGNATURE", sig)
        conn.setRequestProperty("Accept", "application/json")
        conn.setRequestProperty("Content-Type", "application/json")
        conn.setRequestProperty("User-Agent", "okhttp/3.12.6")
        conn.outputStream.use { it.write(body) }
        val code = conn.responseCode
        val stream = if (code in 200..299) conn.inputStream else conn.errorStream
        val text = stream?.bufferedReader()?.readText() ?: ""
        conn.disconnect()
        if (code !in 200..299) throw RuntimeException("HTTP $code: $text")
        return text
    }

    private fun setResultStatus(sp: android.content.SharedPreferences, s: String, ts: Long) {
        sp.edit().putString(K_LAST, "$s@$ts").commit()
    }

    private fun log(m: String) = Log.d(TAG, m)
}
