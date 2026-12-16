package com.daheng.my_lk06

import android.content.Context
import android.util.Log
import java.io.BufferedReader
import java.io.IOException
import java.io.InputStreamReader
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.util.concurrent.Executors

/**
 * 极简本地 HTTP 静态服务：把 APK assets 里的 hero3d/ 目录以 http://127.0.0.1:port/ 暴露给 WebView。
 *
 * 为什么不用 file://：WebView 在 file:// 下禁止 fetch() 读本地 json/glb，而 3D 车模脚本需要
 * fetch(website/render.json)、加载 .glb/.dds/.png。只监听回环地址、只读 assets，且带
 * Content-Length + 可复用连接，保证多次拖动/切漆时请求快。
 */
object AssetServer {
    private const val TAG = "LkAssetServer"
    private const val PREFIX = "flutter_assets/assets/hero3d/"
    @Volatile private var server: ServerSocket? = null
    @Volatile var port: Int = 0
    private val pool = Executors.newFixedThreadPool(8)

    fun ensureStarted(ctx: Context): Int {
        val cur = port
        if (cur > 0 && server != null) return cur
        synchronized(this) {
            if (port > 0) return port
            try {
                val ss = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
                server = ss
                port = ss.localPort
                val appCtx = ctx.applicationContext
                Thread {
                    while (!ss.isClosed) {
                        try {
                            val sock = ss.accept()
                            pool.execute { handle(appCtx, sock) }
                        } catch (e: Throwable) {
                            if (!ss.isClosed) Log.w(TAG, "accept: ${e.message}")
                        }
                    }
                }.apply { isDaemon = true; name = "lk-asset-server"; start() }
                Log.i(TAG, "started on 127.0.0.1:$port")
                return port
            } catch (e: Throwable) {
                Log.e(TAG, "start fail: ${e.message}")
                return 0
            }
        }
    }

    private fun handle(ctx: Context, sock: Socket) {
        try {
            sock.soTimeout = 15000
            sock.tcpNoDelay = true
            val input = sock.getInputStream()
            val reader = BufferedReader(InputStreamReader(input, Charsets.ISO_8859_1))
            // 支持 keep-alive：一个连接上处理多个请求（页面会连续要几十个纹理/材质）
            while (true) {
                val reqLine = reader.readLine() ?: break
                if (reqLine.isEmpty()) continue
                val parts = reqLine.split(" ")
                var keepAlive = true
                while (true) {
                    val line = reader.readLine() ?: break
                    if (line.isEmpty()) break
                    if (line.lowercase().startsWith("connection: close")) keepAlive = false
                }
                if (parts.size < 2) break
                val rawPath = parts[1].substringBefore('?')
                val path = try { URLDecoder.decode(rawPath, "UTF-8") } catch (_: Throwable) { rawPath }
                if (path.contains("..")) {
                    respond(sock, 400, "text/plain", ByteArray(0), false)
                    break
                }
                val assetPath = PREFIX + path.trimStart('/')
                val data = try {
                    ctx.assets.open(assetPath).use { it.readBytes() }
                } catch (_: Throwable) {
                    respond(sock, 404, "text/plain", ByteArray(0), false)
                    break
                }
                respond(sock, 200, mimeOf(path), data, keepAlive)
                if (!keepAlive) break
            }
        } catch (_: IOException) {
            // 客户端主动断开（切换页面/刷新）属正常
        } catch (e: Throwable) {
            Log.w(TAG, "handle: ${e.message}")
        } finally {
            try { sock.close() } catch (_: Throwable) {}
        }
    }

    private fun respond(sock: Socket, status: Int, mime: String, data: ByteArray, keepAlive: Boolean) {
        val out: OutputStream = sock.getOutputStream()
        val header = "HTTP/1.1 $status ${if (status == 200) "OK" else "Not Found"}\r\n" +
                "Content-Type: $mime\r\n" +
                "Content-Length: ${data.size}\r\n" +
                "Cache-Control: max-age=86400\r\n" +
                "Connection: ${if (keepAlive) "keep-alive" else "close"}\r\n\r\n"
        out.write(header.toByteArray(Charsets.ISO_8859_1))
        out.write(data)
        out.flush()
    }

    private fun mimeOf(p: String): String = when (p.substringAfterLast('.', "").lowercase()) {
        "html" -> "text/html; charset=utf-8"
        "js" -> "application/javascript; charset=utf-8"
        "json" -> "application/json; charset=utf-8"
        "png" -> "image/png"
        "jpg", "jpeg" -> "image/jpeg"
        "webp" -> "image/webp"
        "glb" -> "model/gltf-binary"
        "dds" -> "application/octet-stream"
        "css" -> "text/css"
        "svg" -> "image/svg+xml"
        else -> "application/octet-stream"
    }

    fun stop() {
        try { server?.close() } catch (_: Throwable) {}
        server = null
        port = 0
    }
}
