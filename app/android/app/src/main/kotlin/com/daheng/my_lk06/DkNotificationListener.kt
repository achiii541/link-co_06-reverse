package com.daheng.my_lk06

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log

/**
 * 监听并缓存官方领克 App 的蓝牙钥匙常驻通知（仅匹配 com.lynkco.customer）。
 * 连接官方蓝牙钥匙后，官方 App 会在通知栏显示「上锁 / 解锁」按钮（RemoteViews / actions），
 * 获得通知使用权后可读取并代点其 PendingIntent，实现与官方 App 相同的蓝牙控车。
 * 不保存任何通知内容到磁盘。
 */
class DkNotificationListener : NotificationListenerService() {
    companion object {
        const val TAG = "LkDkListener"
        private const val GEELY_PKG = "com.lynkco.customer"

        @Volatile var connected: Boolean = false
        @Volatile var notifFound: Boolean = false
        @Volatile var notifText: String = ""
        @Volatile var lastClickResult: String? = null
        @Volatile var instance: DkNotificationListener? = null
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        connected = true
        instance = this
        refresh()
    }

    override fun onListenerDisconnected() {
        super.onListenerDisconnected()
        connected = false
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn?.packageName == GEELY_PKG) refresh()
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?) {
        if (sbn?.packageName == GEELY_PKG) refresh()
    }

    private fun refresh() {
        try {
            val list = activeNotifications ?: return
            var found = false
            var textOut = ""
            for (sbn in list) {
                if (sbn.packageName != GEELY_PKG) continue
                val n = sbn.notification ?: continue
                val extras = n.extras
                val title = extras?.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
                val text = extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString() ?: ""
                val big = extras?.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString() ?: ""
                val sub = extras?.getCharSequence(Notification.EXTRA_SUB_TEXT)?.toString() ?: ""
                val all = listOf(title, text, big, sub).joinToString(" ").trim()
                if (all.contains("钥匙") || all.contains("解锁") || all.contains("上锁") || all.contains("车锁") || all.contains("已连接")) {
                    found = true
                    textOut = all
                    break
                }
            }
            notifFound = found
            notifText = textOut
        } catch (e: Throwable) {
            Log.w(TAG, "refresh fail: ${e.message}")
        }
    }

    /** 代点官方通知中「上锁 / 解锁」按钮，返回是否成功（以 lastClickResult 记录） */
    fun clickDkAction(want: String): Boolean {
        return try {
            val list = activeNotifications ?: return false
            val hint = if (want == "unlock") "解锁" else "上锁"
            for (sbn in list) {
                if (sbn.packageName != GEELY_PKG) continue
                val n = sbn.notification ?: continue
                val actions = n.actions ?: continue
                for (a in actions) {
                    val t = a.title?.toString() ?: ""
                    if (t.contains(hint) || (want == "lock" && t.contains("锁车"))) {
                        a.actionIntent.send()
                        lastClickResult = "clicked:$t"
                        return true
                    }
                }
            }
            false
        } catch (e: Throwable) {
            lastClickResult = "err:" + (e.message ?: "unknown")
            false
        }
    }

    override fun onDestroy() {
        connected = false
        if (instance === this) instance = null
        super.onDestroy()
    }
}
