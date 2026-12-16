package com.daheng.my_lk06

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanRecord
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * 领克蓝牙数字钥匙协议（在自研 App 内直连车机 BLE，不依赖官方 App）。
 *
 * 协议来源：对第三方蓝牙钥匙实现的协议分析（与 06 实车指令一致）：
 *  - GATT 服务 02362AF7-CF3A-11E1-EFDE-0002A5D5C51B，写 02362A10 / 通知 02362A11
 *  - 帧格式：FE 03 len(2 BE) cmd(2 BE) seq(2 BE) body CRC16/XMODEM(2 BE)
 *  - 握手：0001→0005（txKey/idKey/dk 分层 AES-GCM），派生 sessionKey
 *  - 控车：0100（1 锁 / 2 解 / ...），RPA：0113（控制字节见 RPA_* 常量）
 *  - 车端上行：0102 车辆状态、0114 RPA 状态、0117 泊车遥测（PDC/车位/车速）
 */
object DkBleManager {
    private const val TAG = "LkDkBle"

    private val SVC_UUID: UUID = UUID.fromString("02362AF7-CF3A-11E1-EFDE-0002A5D5C51B")
    private val WRITE_UUID: UUID = UUID.fromString("02362A10-CF3A-11E1-EFDE-0002A5D5C51B")
    private val NOTIFY_UUID: UUID = UUID.fromString("02362A11-CF3A-11E1-EFDE-0002A5D5C51B")
    private val CCCD_UUID: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    private val IV = byteArrayOf(1, 2, 3, 4, 5, 6, 7, 8, 1, 2, 3, 4, 5, 6, 7, 8)

    // RPA 控制字节（写入 0x0113 帧）
    const val RPA_REQ_MODE: Byte = 1
    const val RPA_RSPA_REQ: Byte = 2
    const val RPA_START: Byte = 3
    const val RPA_PAUSE: Byte = 4
    const val RPA_CONTINUE: Byte = 5
    const val RPA_STOP: Byte = 6
    const val RPA_FINISH: Byte = 7
    const val RPA_STRAIGHT_FWD: Byte = 10
    const val RPA_STRAIGHT_BWD: Byte = 11
    const val RPA_CANCEL: Byte = 16

    // 车辆控制字节（写入 0x0100 帧）
    const val CMD_LOCK: Byte = 1
    const val CMD_UNLOCK: Byte = 2

    private const val STATE_IDLE = "idle"
    private const val STATE_SCANNING = "scanning"
    private const val STATE_CONNECTING = "connecting"
    private const val STATE_HANDSHAKING = "handshaking"
    private const val STATE_READY = "ready"
    private const val STATE_DISCONNECTED = "disconnected"
    private const val STATE_ERROR = "error"

    private val main = Handler(Looper.getMainLooper())
    private val rng = SecureRandom()

    @Volatile var state: String = STATE_IDLE
    @Volatile var stateMsg: String = ""
    @Volatile var isReady: Boolean = false

    // 车辆状态（0102）
    @Volatile var hasVehicleStatus = false
    @Volatile var carAllLocked = true
    @Volatile var stDoorOpenMask = 0
    @Volatile var stDoorLockMask = 0
    @Volatile var stWinMask = 0
    @Volatile var stTrunkOpen = 0
    @Volatile var stHoodOpen = 0
    @Volatile var stSunroof = 0
    @Volatile var stEngine = 0
    @Volatile var stEptReady = 0
    @Volatile var lastRssi = 0

    // RPA 状态
    @Volatile var rpaArmed = false
    @Volatile var rpaMode = 0          // 0 none, 1 park-in, 2 rspa
    @Volatile var rpaRspaReady = false
    @Volatile var rpaParkInActive = false
    @Volatile var rpaParkInPaused = false
    @Volatile var rpaSessionStarted = false
    @Volatile var rpaHoldDir = 0       // 1 forward, -1 backward, 0 none
    @Volatile var rpaStatusCode = -1
    @Volatile var rpaReasonCode = 0
    @Volatile var rpaAuxInfo = 0
    @Volatile var hasRpaData = false
    @Volatile var last0117Ms = 0L
    @Volatile var rpaGear = 0
    @Volatile var rpaSpeedKmh = 0
    @Volatile var rpaSlotType = 0
    @Volatile var rpaQuartile = 0
    @Volatile var rpaUpCorX = 0
    @Volatile var rpaUpCorY = 0
    @Volatile var rpaDownCorX = 0
    @Volatile var rpaDownCorY = 0
    @Volatile var rpaSteerDeg10 = 0
    val rpaPdc = IntArray(12)

    private val logLines = ArrayDeque<String>()
    private fun log(s: String) {
        val line = s
        main.post {
            logLines.addLast(line)
            while (logLines.size > 40) logLines.removeFirst()
        }
        Log.i(TAG, line)
    }

    // ===== 密钥材料 =====
    private var txKey: ByteArray? = null
    private var idKey: ByteArray? = null
    private var mobileId: ByteArray? = null
    private var dk: ByteArray? = null
    private var vinBytes: ByteArray? = null
    private var bleRadioRandom: ByteArray? = null
    private var mRand: ByteArray? = null
    private var vRand: ByteArray? = null
    private var authKey: ByteArray? = null
    private var mk1: ByteArray? = null
    private var vk2: ByteArray? = null
    private var sessionKey: ByteArray? = null
    private var ctrlCounter = 0
    private var nseq = 1

    private var ctx: Context? = null
    private var scanner: BluetoothLeScanner? = null
    private var scanning = false
    private var gatt: BluetoothGatt? = null
    private var writeChar: BluetoothGattCharacteristic? = null
    private var notifyChar: BluetoothGattCharacteristic? = null
    private var handshakeTimer: Runnable? = null
    private var holdHeartbeat: Runnable? = null
    private var pendingHoldDir = 0

    // ===== 对外入口 =====

    /** 启动：用云端下拉的钥匙凭证扫描并连接车辆 BLE */
    fun start(ctx: Context, key: Map<String, String>, cb: (Map<String, Any?>) -> Unit) {
        this.ctx = ctx.applicationContext
        main.post {
            try {
                disconnectInternal()
                txKey = hex(key["txKey"] ?: "")
                idKey = hex(key["idKey"] ?: "")
                mobileId = hex(key["phoneId"] ?: "")
                dk = hex(key["dkHex"] ?: "")
                vinBytes = (key["vin"] ?: "").toByteArray(Charsets.UTF_8)
                if (txKey == null || txKey!!.size != 16 || idKey == null || idKey!!.size != 16 ||
                    mobileId == null || mobileId!!.size != 16 || dk == null || dk!!.size < 60 || vinBytes!!.size != 17) {
                    state = STATE_ERROR
                    stateMsg = "蓝牙钥匙凭证不完整"
                    cb(mapOf("ok" to false, "reason" to stateMsg))
                    return@post
                }
                resetRpaState()
                startScan(cb)
            } catch (e: Throwable) {
                state = STATE_ERROR
                stateMsg = "启动失败：${e.message}"
                cb(mapOf("ok" to false, "reason" to stateMsg))
            }
        }
    }

    fun stop() {
        main.post {
            stopHoldInternal(false)
            disconnectInternal()
            state = STATE_IDLE
            stateMsg = "已断开"
        }
    }

    /** 激活遥控泊车（等价于 blekey 的 prepareRpaMode） */
    fun prepareRpa(cb: (Map<String, Any?>) -> Unit) {
        main.post {
            if (!isReady || sessionKey == null || gatt == null) {
                cb(mapOf("ok" to false, "reason" to "请先连接车辆蓝牙"))
                return@post
            }
            if (hasVehicleStatus && (stDoorOpenMask != 0 || stTrunkOpen != 0 || stHoodOpen != 0)) {
                cb(mapOf("ok" to false, "reason" to "请先关好车门/尾门"))
                return@post
            }
            stopHoldInternal(false)
            rpaArmed = true
            rpaMode = 0
            rpaRspaReady = false
            rpaParkInActive = false
            rpaParkInPaused = false
            rpaSessionStarted = false
            rpaStatusCode = -1
            rpaReasonCode = 0
            pendingHoldDir = 0
            stateMsg = "遥控泊车初始化..."
            var delay = 0L
            val running = stEngine == 1 || stEptReady == 1
            val slotPicked = rpaSlotType == 1 || rpaSlotType == 2
            if (!running && !slotPicked && hasVehicleStatus && !carAllLocked) {
                log("[RPA] 车辆未锁，先发送锁车")
                sendControl(CMD_LOCK, false)
                delay = 1200L
            }
            main.postDelayed({
                if (sessionKey == null || !rpaArmed) return@postDelayed
                sendPeSwitch(0)
            }, delay)
            main.postDelayed({
                if (sessionKey == null || !rpaArmed) return@postDelayed
                sendRpaCmd(RPA_REQ_MODE, true)
            }, delay + 200L)
            cb(mapOf("ok" to true))
        }
    }

    /** 自动泊入（若已暂停则继续） */
    fun startParkIn(cb: (Map<String, Any?>) -> Unit) {
        main.post {
            if (!isReady || sessionKey == null || gatt == null) {
                cb(mapOf("ok" to false, "reason" to "请先连接车辆蓝牙"))
                return@post
            }
            if (rpaParkInPaused || (rpaSessionStarted && (rpaStatusCode == 10 || rpaStatusCode == 11))) {
                rpaParkInPaused = false
                sendRpaCmd(RPA_CONTINUE, true)
                stateMsg = "继续自动泊入..."
            } else {
                rpaMode = 1
                rpaArmed = true
                rpaSessionStarted = true
                rpaParkInPaused = false
                sendRpaCmd(RPA_START, true)
                stateMsg = "正在启动自动泊入..."
            }
            cb(mapOf("ok" to true))
        }
    }

    /** 长按直进直出开始；dir: 1=前进 -1=后退 */
    fun startHold(dir: Int, cb: (Map<String, Any?>) -> Unit) {
        main.post {
            if (sessionKey == null || gatt == null) {
                cb(mapOf("ok" to false, "reason" to "请先连接车辆蓝牙"))
                return@post
            }
            if (!rpaArmed) {
                cb(mapOf("ok" to false, "reason" to "请先激活遥控泊车"))
                return@post
            }
            if (rpaHoldDir != 0) {
                cb(mapOf("ok" to true))
                return@post
            }
            holdHeartbeat?.let { main.removeCallbacks(it) }
            // 若尚未进入直进直出就绪态，则先发 RSPA 请求，等的过程中车端就绪后自动开始
            if (!rpaRspaReady) {
                pendingHoldDir = dir
                if (rpaStatusCode == 38) {
                    rpaMode = 2
                    sendRpaCmd(RPA_RSPA_REQ, true)
                }
                cb(mapOf("ok" to true, "pending" to true))
                return@post
            }
            beginHold(dir)
            cb(mapOf("ok" to true))
        }
    }

    private fun beginHold(dir: Int) {
        rpaHoldDir = dir
        pendingHoldDir = 0
        if (!rpaSessionStarted) {
            rpaSessionStarted = true
            sendRpaCmd(RPA_START, true)
        } else {
            sendRpaCmd(RPA_CONTINUE, true)
        }
        val hb = object : Runnable {
            override fun run() {
                if (sessionKey != null && gatt != null && rpaHoldDir != 0) {
                    sendRpaCmd(if (rpaHoldDir > 0) RPA_STRAIGHT_FWD else RPA_STRAIGHT_BWD, false)
                    main.postDelayed(this, 150L)
                } else {
                    rpaHoldDir = 0
                }
            }
        }
        holdHeartbeat = hb
        main.postDelayed(hb, 120L)
    }

    fun stopHold(cb: (Map<String, Any?>) -> Unit) {
        main.post {
            stopHoldInternal(true)
            cb(mapOf("ok" to true))
        }
    }

    private fun stopHoldInternal(sendPause: Boolean) {
        holdHeartbeat?.let { main.removeCallbacks(it) }
        holdHeartbeat = null
        pendingHoldDir = 0
        if (rpaHoldDir != 0) {
            rpaHoldDir = 0
            if (sendPause && rpaSessionStarted && sessionKey != null && gatt != null) {
                sendRpaCmd(RPA_PAUSE, true)
            }
        }
    }

    fun pauseRpa(cb: (Map<String, Any?>) -> Unit) {
        main.post {
            stopHoldInternal(false)
            if (sessionKey != null && gatt != null) {
                sendRpaCmd(RPA_PAUSE, true)
                if (rpaMode == 1) {
                    rpaParkInActive = false
                    rpaParkInPaused = true
                    stateMsg = "已请求暂停泊入"
                }
            }
            cb(mapOf("ok" to true))
        }
    }

    fun continueRpa(cb: (Map<String, Any?>) -> Unit) {
        main.post {
            if (sessionKey != null && gatt != null) {
                sendRpaCmd(RPA_CONTINUE, true)
                if (rpaMode == 1) {
                    rpaParkInPaused = false
                    stateMsg = "已请求继续泊入"
                }
            }
            cb(mapOf("ok" to true))
        }
    }

    /** 退出遥控泊车：mode = 'stop'(熄火锁车 6) / 'finish'(完成驻车 7) / 'cancel'(取消 16) */
    fun exitRpa(mode: String, cb: (Map<String, Any?>) -> Unit) {
        main.post {
            stopHoldInternal(false)
            val wasParkIn = rpaParkInActive
            if (sessionKey != null && gatt != null) {
                when (mode) {
                    "stop" -> {
                        sendRpaCmd(RPA_STOP, true)
                        stateMsg = "正在熄火并锁车..."
                    }
                    "finish" -> {
                        sendRpaCmd(RPA_FINISH, true)
                        stateMsg = "正在完成驻车..."
                    }
                    else -> {
                        if (wasParkIn) {
                            sendRpaCmd(RPA_PAUSE, true)
                            main.postDelayed({
                                if (sessionKey != null) sendRpaCmd(RPA_CANCEL, true)
                            }, 300L)
                        } else {
                            sendRpaCmd(RPA_CANCEL, true)
                        }
                        stateMsg = "正在取消并退出..."
                    }
                }
            }
            cb(mapOf("ok" to true))
        }
    }

    /** 车辆控制（0100）：1=锁车 2=解锁 3=关窗 4=开窗 5=关尾门 6=开后备箱 7=寻车 */
    fun sendControlCmd(cmd: Int, cb: (Map<String, Any?>) -> Unit) {
        main.post {
            if (sessionKey == null || gatt == null) {
                cb(mapOf("ok" to false, "reason" to "蓝牙钥匙尚未连接"))
                return@post
            }
            sendControl(cmd.toByte(), true)
            cb(mapOf("ok" to true))
        }
    }

    /** 状态快照（Flutter 轮询展示） */
    fun status(): Map<String, Any?> = mapOf(
        "state" to state,
        "message" to stateMsg,
        "ready" to isReady,
        "carLocked" to carAllLocked,
        "hasVehicleStatus" to hasVehicleStatus,
        "engine" to stEngine,
        "doorOpenMask" to stDoorOpenMask,
        "trunkOpen" to stTrunkOpen,
        "hoodOpen" to stHoodOpen,
        "rssi" to lastRssi,
        "rpaArmed" to rpaArmed,
        "rpaMode" to rpaMode,
        "rpaRspaReady" to rpaRspaReady,
        "rpaParkInActive" to rpaParkInActive,
        "rpaParkInPaused" to rpaParkInPaused,
        "rpaSessionStarted" to rpaSessionStarted,
        "rpaHoldDir" to rpaHoldDir,
        "rpaStatus" to rpaStatusCode,
        "rpaStatusName" to rpaStatusName(rpaStatusCode),
        "rpaReason" to rpaReasonCode,
        "rpaReasonText" to rpaReasonText(rpaReasonCode),
        "rpaAux" to rpaAuxInfo,
        "hasRpaData" to hasRpaData,
        "rpaGear" to rpaGear,
        "rpaSpeed" to rpaSpeedKmh,
        "rpaSlotType" to rpaSlotType,
        "rpaQuartile" to rpaQuartile,
        "rpaUpX" to rpaUpCorX,
        "rpaUpY" to rpaUpCorY,
        "rpaDownX" to rpaDownCorX,
        "rpaDownY" to rpaDownCorY,
        "rpaSteer" to rpaSteerDeg10,
        "rpaPdc" to rpaPdc.toList(),
        "log" to logLines.toList()
    )

    // ===== 内部：扫描 =====
    private fun startScan(cb: (Map<String, Any?>) -> Unit) {
        val c = ctx ?: return
        val bm = c.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = bm?.adapter ?: BluetoothAdapter.getDefaultAdapter()
        if (adapter == null) {
            state = STATE_ERROR
            stateMsg = "设备不支持蓝牙"
            cb(mapOf("ok" to false, "reason" to stateMsg))
            return
        }
        if (!adapter.isEnabled) {
            state = STATE_ERROR
            stateMsg = "蓝牙未开启"
            cb(mapOf("ok" to false, "reason" to stateMsg))
            return
        }
        scanner = adapter.bluetoothLeScanner
        if (scanner == null) {
            state = STATE_ERROR
            stateMsg = "蓝牙扫描器不可用"
            cb(mapOf("ok" to false, "reason" to stateMsg))
            return
        }
        state = STATE_SCANNING
        stateMsg = "正在扫描车辆蓝牙..."
        scanning = true
        val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
        val cbObj = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, result: ScanResult?) {
                val r = result ?: return
                val sr = r.scanRecord ?: return
                lastRssi = r.rssi
                if (gatt != null) return
                val mfg = sr.manufacturerSpecificData ?: return
                if (mfg.size() == 0) return
                val vin = vinBytes ?: return
                val tx = txKey ?: return
                for (i in 0 until mfg.size()) {
                    val v = mfg.valueAt(i) ?: continue
                    var off = -1
                    if (v.size == 19 && v.getOrNull(5) == vin[15]) off = 5
                    else if (v.size == 23 && v.getOrNull(9) == vin[15]) off = 9
                    if (off == -1) continue
                    if (off + 14 > v.size) continue
                    val challenge = v.copyOfRange(off + 2, off + 6)      // 4 bytes
                    val rand = v.copyOfRange(off + 6, off + 14)          // 8 bytes
                    if (calcCryptedId(rand, tx).contentEquals(challenge)) {
                        bleRadioRandom = rand
                        val addr = r.device?.address
                        log("[SCAN] 匹配本车 $addr rssi=${r.rssi}")
                        stopScan()
                        connectGatt(r.device)
                        return
                    }
                }
            }

            override fun onScanFailed(errorCode: Int) {
                log("[SCAN] onScanFailed code=$errorCode")
                if (state == STATE_SCANNING) {
                    state = STATE_ERROR
                    stateMsg = "蓝牙扫描失败（$errorCode）"
                }
            }
        }
        scanCb = cbObj
        try {
            scanner?.startScan(null, settings, cbObj)
        } catch (e: Throwable) {
            state = STATE_ERROR
            stateMsg = "无法启动扫描：${e.message}"
            scanning = false
            cb(mapOf("ok" to false, "reason" to stateMsg))
            return
        }
        // 扫描超时 18 秒
        main.postDelayed({
            if (scanning && gatt == null) {
                stopScan()
                state = STATE_ERROR
                stateMsg = "附近未发现车辆蓝牙，请靠近车辆后重试"
            }
        }, 18000L)
        cb(mapOf("ok" to true))
    }

    private var scanCb: ScanCallback? = null
    private fun stopScan() {
        scanning = false
        try {
            scanCb?.let { scanner?.stopScan(it) }
        } catch (_: Throwable) {}
        scanCb = null
    }

    private fun calcCryptedId(rand: ByteArray, tx: ByteArray): ByteArray {
        return try {
            val block = ByteArray(16)
            System.arraycopy(rand, 0, block, 0, 8)
            for (i in 0 until 8) block[i + 8] = (rand[i].toInt().inv() and 0xFF).toByte()
            val c = Cipher.getInstance("AES/CBC/NoPadding")
            c.init(Cipher.ENCRYPT_MODE, SecretKeySpec(tx, "AES"), IvParameterSpec(IV))
            val out = c.doFinal(block)
            out.copyOfRange(3, 7)
        } catch (_: Throwable) {
            ByteArray(4)
        }
    }

    // ===== 内部：GATT =====
    @SuppressLint("MissingPermission")
    private fun connectGatt(device: BluetoothDevice?) {
        if (device == null) return
        state = STATE_CONNECTING
        stateMsg = "正在连接车辆..."
        try {
            gatt = if (Build.VERSION.SDK_INT >= 23) {
                device.connectGatt(ctx, false, gattCb, BluetoothDevice.TRANSPORT_LE)
            } else device.connectGatt(ctx, false, gattCb)
        } catch (e: Throwable) {
            state = STATE_ERROR
            stateMsg = "连接失败：${e.message}"
        }
    }

    private val gattCb = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            log("[GATT] state=$status → $newState")
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                stateMsg = "已连接，发现服务..."
                try { g.discoverServices() } catch (_: Throwable) {}
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                try { g.close() } catch (_: Throwable) {}
                gatt = null
                writeChar = null
                notifyChar = null
                sessionKey = null
                isReady = false
                if (state != STATE_IDLE) {
                    state = STATE_DISCONNECTED
                    stateMsg = "蓝牙连接已断开"
                }
            }
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            log("[GATT] onServicesDiscovered status=$status")
            if (status != 0) return
            val svc = g.getService(SVC_UUID)
            if (svc == null) {
                stateMsg = "未找到车辆蓝牙钥匙服务，600ms 后重试"
                main.postDelayed({
                    try { gatt?.discoverServices() } catch (_: Throwable) {}
                }, 600L)
                return
            }
            writeChar = svc.getCharacteristic(WRITE_UUID)
            notifyChar = svc.getCharacteristic(NOTIFY_UUID)
            if (writeChar == null || notifyChar == null) {
                for (ch in svc.characteristics) {
                    val p = ch.properties
                    if (writeChar == null && (p and (BluetoothGattCharacteristic.PROPERTY_WRITE or BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE)) != 0) writeChar = ch
                    if (notifyChar == null && (p and (BluetoothGattCharacteristic.PROPERTY_NOTIFY or BluetoothGattCharacteristic.PROPERTY_INDICATE)) != 0) notifyChar = ch
                }
            }
            val nc = notifyChar
            if (writeChar == null || nc == null) {
                state = STATE_ERROR
                stateMsg = "车辆蓝牙服务缺少读写通道"
                return
            }
            try { g.setCharacteristicNotification(nc, true) } catch (_: Throwable) {}
            val desc = nc.getDescriptor(CCCD_UUID)
            if (desc != null) {
                val value = if ((nc.properties and BluetoothGattCharacteristic.PROPERTY_NOTIFY) != 0) {
                    BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                } else {
                    BluetoothGattDescriptor.ENABLE_INDICATION_VALUE
                }
                if (Build.VERSION.SDK_INT >= 33) {
                    g.writeDescriptor(desc, value)
                } else {
                    @Suppress("DEPRECATION")
                    desc.value = value
                    @Suppress("DEPRECATION")
                    g.writeDescriptor(desc)
                }
            } else {
                try { g.requestMtu(247) } catch (_: Throwable) {}
            }
        }

        override fun onDescriptorWrite(g: BluetoothGatt, d: BluetoothGattDescriptor, status: Int) {
            log("[GATT] onDescriptorWrite status=$status")
            try { g.requestMtu(247) } catch (_: Throwable) {}
        }

        override fun onMtuChanged(g: BluetoothGatt, mtu: Int, status: Int) {
            log("[GATT] MTU=$mtu status=$status，开始握手")
            state = STATE_HANDSHAKING
            stateMsg = "正在鉴权握手..."
            writeRaw("123456".toByteArray())
            main.postDelayed({ startHandshake() }, 1000L)
        }

        @Deprecated("Deprecated in Java")
        override fun onCharacteristicChanged(g: BluetoothGatt, characteristic: BluetoothGattCharacteristic) {
            @Suppress("DEPRECATION")
            handleRx(characteristic.value ?: return)
        }

        override fun onCharacteristicChanged(g: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray) {
            handleRx(value)
        }
    }

    @SuppressLint("MissingPermission")
    private fun writeRaw(bytes: ByteArray) {
        val g = gatt ?: return
        val ch = writeChar ?: return
        try {
            if (Build.VERSION.SDK_INT >= 33) {
                g.writeCharacteristic(ch, bytes, BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE)
            } else {
                @Suppress("DEPRECATION")
                ch.writeType = BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
                @Suppress("DEPRECATION")
                ch.value = bytes
                @Suppress("DEPRECATION")
                g.writeCharacteristic(ch)
            }
        } catch (e: Throwable) {
            log("[ERR] write: ${e.message}")
        }
    }

    // ===== 握手 =====
    private fun startHandshake() {
        val tx = txKey ?: return
        val rr = bleRadioRandom ?: return
        try {
            val md = MessageDigest.getInstance("SHA-256")
            md.update(tx)
            md.update(rr)
            val body = md.digest().copyOfRange(0, 8)
            writeRaw(packFrame(byteArrayOf(0, 1), body))
            log("[TX 0001] 发起确认")
            handshakeTimer?.let { main.removeCallbacks(it) }
            val hb = Runnable {
                if (sessionKey == null && gatt != null) {
                    log("[ERR] 车机 10s 内无握手回应")
                    state = STATE_ERROR
                    stateMsg = "车机未响应握手，请确认钥匙可用且无其他设备占用蓝牙"
                    try { gatt?.disconnect() } catch (_: Throwable) {}
                }
            }
            handshakeTimer = hb
            main.postDelayed(hb, 10000L)
        } catch (e: Throwable) {
            log("[ERR] 0001: ${e.message}")
        }
    }

    // ===== 帧编解码 =====
    private fun nextSeq(): Int {
        val s = nseq
        nseq = (nseq + 1) and 0xFFFF
        return s
    }

    private fun packFrame(cmd: ByteArray, body: ByteArray): ByteArray = packFrameWithSeq(cmd, body, nextSeq())

    private fun packFrameWithSeq(cmd: ByteArray, body: ByteArray, seq: Int): ByteArray {
        val len = body.size + 8
        val buf = ByteArray(len + 2)
        buf[0] = 0xFE.toByte()
        buf[1] = 0x03
        buf[2] = ((len shr 8) and 0xFF).toByte()
        buf[3] = (len and 0xFF).toByte()
        buf[4] = cmd[0]
        buf[5] = cmd[1]
        buf[6] = ((seq shr 8) and 0xFF).toByte()
        buf[7] = (seq and 0xFF).toByte()
        System.arraycopy(body, 0, buf, 8, body.size)
        var crc = 0
        for (i in 0 until len) {
            crc = crc xor ((buf[i].toInt() and 0xFF) shl 8)
            for (b in 0 until 8) {
                crc = if ((crc and 0x8000) != 0) ((crc shl 1) xor 0x1021) else (crc shl 1)
                crc = crc and 0xFFFF
            }
        }
        buf[len] = ((crc shr 8) and 0xFF).toByte()
        buf[len + 1] = (crc and 0xFF).toByte()
        return buf
    }

    private fun gcmEncrypt(key: ByteArray, plain: ByteArray): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, IV))
        return c.doFinal(plain)
    }

    private fun gcmDecrypt(key: ByteArray, cipherBytes: ByteArray): ByteArray? {
        return try {
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, IV))
            c.doFinal(cipherBytes)
        } catch (e: Throwable) {
            log("[ERR] GCM: ${e.message}")
            null
        }
    }

    private fun hmacSha256(key: ByteArray, data: ByteArray): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(key, "HmacSHA256"))
        return mac.doFinal(data)
    }

    private fun sha256(data: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(data)

    private fun toHex(b: ByteArray): String = b.joinToString("") { "%02x".format(it) }

    private fun hex(s: String): ByteArray? {
        val c = s.replace(Regex("[^0-9a-fA-F]"), "")
        if (c.isEmpty() || c.length % 2 != 0) return null
        return ByteArray(c.length / 2) { i -> c.substring(i * 2, i * 2 + 2).toInt(16).toByte() }
    }

    private fun getBatteryPct(): Int {
        return try {
            val bm = ctx?.getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
            val v = bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: 80
            if (v in 0..100) v else 80
        } catch (_: Throwable) {
            80
        }
    }

    // ===== 接收处理 =====
    private fun handleRx(b: ByteArray?) {
        if (b == null || b.size < 10) return
        if (b[0] != 0xFE.toByte()) return
        val len = ((b[2].toInt() and 0xFF) shl 8) or (b[3].toInt() and 0xFF)
        if (len < 8 || len + 2 > b.size) return
        val cmdHi = b[4].toInt() and 0xFF
        val cmdLo = b[5].toInt() and 0xFF
        val body = b.copyOfRange(8, len)
        try {
            if (sessionKey == null) {
                handleHandshakeRx(cmdHi, cmdLo, body)
                return
            }
            val sk = sessionKey ?: return
            when {
                cmdHi == 0 && cmdLo == 0 -> log("[RX 0100] ${toHex(body)}")
                cmdHi == 0 && cmdLo == 1 -> {
                    sendAck2000()
                    log("[RX 0101] ${toHex(gcmDecrypt(sk, body) ?: ByteArray(0))}")
                }
                cmdHi == 0 && cmdLo == 2 -> {
                    val p = gcmDecrypt(sk, body)
                    if (p != null) parseVehicleStatus(p)
                }
                cmdHi == 0 && cmdLo == 9 -> log("[RX 0109] ok")
                cmdHi == 5 && cmdLo == 1 -> log("[RX 0501 PE] ${toHex(body)}")
                cmdHi == 1 && cmdLo == 19 -> {
                    // 0113 ack
                    if (body.size >= 4 && (body[2] != 0x90.toByte() || body[3] != 0.toByte())) {
                        log("[ERR 0113] ${toHex(body)}")
                    } else {
                        log("[RX 0113] ack")
                    }
                }
                cmdHi == 1 && cmdLo == 20 -> {
                    sendAck2000()
                    val p = gcmDecrypt(sk, body)
                    if (p != null) parseRpaStatus(p)
                }
                cmdHi == 1 && cmdLo == 23 -> {
                    val p = gcmDecrypt(sk, body)
                    if (p != null) parseRpaVehicleData(p)
                }
                else -> log("[RX $cmdHi/$cmdLo] len=${body.size}")
            }
        } catch (e: Throwable) {
            log("[ERR] RX: ${e.message}")
        }
    }

    private fun handleHandshakeRx(cmdHi: Int, cmdLo: Int, body: ByteArray) {
        if (cmdHi == 0 && body.size == 2 && (body[0] != 0x90.toByte() || body[1] != 0x00.toByte())) {
            log("[ERR] $cmdHi/$cmdLo code=${toHex(body)}")
            return
        }
        when {
            cmdHi == 0 && cmdLo == 1 -> {
                val tx = txKey ?: return
                val mid = mobileId ?: return
                val d = dk ?: return
                mRand = ByteArray(8).also { rng.nextBytes(it) }
                val plain = ByteArray(40)
                System.arraycopy(mid, 0, plain, 0, 16)
                System.arraycopy(mRand, 0, plain, 16, 8)
                System.arraycopy(d, 0, plain, 24, 16)
                writeRaw(packFrame(byteArrayOf(0, 2), gcmEncrypt(tx, plain)))
                log("[TX 0002] 发送随机数与密钥标识")
            }
            cmdHi == 0 && cmdLo == 2 -> {
                val tx = txKey ?: return
                val ik = idKey ?: return
                val vin = vinBytes ?: return
                val dec = gcmDecrypt(tx, body.copyOfRange(2, body.size)) ?: return
                if (dec.size < 25) return
                vRand = dec.copyOfRange(17, 25)
                val plain = ByteArray(25)
                System.arraycopy(vin, 0, plain, 0, 17)
                System.arraycopy(vRand, 0, plain, 17, 8)
                writeRaw(packFrame(byteArrayOf(0, 3), gcmEncrypt(ik, plain)))
                log("[TX 0003] 发送车辆随机数签名")
            }
            cmdHi == 0 && cmdLo == 3 -> {
                val ik = idKey ?: return
                val d = dk ?: return
                gcmDecrypt(ik, body.copyOfRange(2, body.size))
                writeRaw(packFrame(byteArrayOf(0, 4), gcmEncrypt(ik, d)))
                log("[TX 0004] 发送数字钥匙")
            }
            cmdHi == 0 && cmdLo == 4 -> {
                val ik = idKey ?: return
                val mid = mobileId ?: return
                val mr = mRand ?: return
                val vin = vinBytes ?: return
                val vr = vRand ?: return
                val d = dk ?: return
                val buf = ByteBuffer.allocate(67)
                buf.put(mid).put(mr).put(vin).put(vr).put(d, 49, 2).put(d, 0, 16)
                authKey = hmacSha256(ik, buf.array()).copyOfRange(0, 16)
                mk1 = ByteArray(32).also { rng.nextBytes(it) }
                writeRaw(packFrame(byteArrayOf(0, 5), gcmEncrypt(authKey!!, mk1!!)))
                log("[TX 0005] 发送手机随机数")
            }
            cmdHi == 0 && cmdLo == 5 -> {
                val ak = authKey ?: return
                val mk = mk1 ?: return
                val mid = mobileId ?: return
                val vin = vinBytes ?: return
                val vk = gcmDecrypt(ak, body.copyOfRange(2, body.size)) ?: return
                vk2 = vk
                val buf = ByteBuffer.allocate(vk.size + mk.size + vin.size + mid.size)
                buf.put(vk).put(mk).put(vin).put(mid)
                sessionKey = sha256(hmacSha256(ak, buf.array())).copyOfRange(0, 16)
                val dg = sha256(mk + vk)
                val tail = (((dg[28].toLong() and 0xFF) shl 24) or ((dg[29].toLong() and 0xFF) shl 16) or
                        ((dg[30].toLong() and 0xFF) shl 8) or (dg[31].toLong() and 0xFF)) and 0xFFFFFFFFL
                ctrlCounter = (tail % 1000000L).toInt()
                handshakeTimer?.let { main.removeCallbacks(it) }
                isReady = true
                state = STATE_READY
                stateMsg = "蓝牙钥匙已连接"
                log("[READY] 握手成功 ctr=$ctrlCounter")
                sendPreSync()
            }
            else -> log("[RX hs $cmdHi/$cmdLo] ${toHex(body)}")
        }
    }

    // ===== 发送业务帧 =====
    private fun sendPreSync() {
        val sk = sessionKey ?: return
        val mid = mobileId ?: return
        val seq = nextSeq()
        val t = (System.currentTimeMillis() / 1000).toInt()
        val plain = byteArrayOf(
            ((seq shr 8) and 0xFF).toByte(), (seq and 0xFF).toByte(),
            ((t shr 24) and 0xFF).toByte(), ((t shr 16) and 0xFF).toByte(),
            ((t shr 8) and 0xFF).toByte(), (t and 0xFF).toByte(),
            1, 1, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0
        )
        System.arraycopy(mid, 0, plain, 12, 8)
        writeRaw(packFrameWithSeq(byteArrayOf(1, 9), gcmEncrypt(sk, plain), seq))
        log("[TX 0109] pre-sync seq=$seq")
    }

    private fun sendPeSwitch(b: Int) {
        val sk = sessionKey ?: return
        writeRaw(packFrame(byteArrayOf(5, 1), gcmEncrypt(sk, byteArrayOf(b.toByte()))))
        log("[TX 0501] PE=$b")
    }

    private fun sendAck2000() {
        writeRaw(packFrameWithSeq(byteArrayOf(32, 0), byteArrayOf(-1), 0))
    }

    private fun sendControl(cmd: Byte, verbose: Boolean) {
        val sk = sessionKey ?: return
        val rand = ByteArray(8).also { rng.nextBytes(it) }
        val buf = ByteBuffer.allocate(14)
        buf.put(0).put(cmd).putInt(ctrlCounter).put(rand)
        ctrlCounter++
        writeRaw(packFrame(byteArrayOf(1, 0), gcmEncrypt(sk, buf.array())))
        if (verbose) log("[TX 0100] 控制 cmd=$cmd")
    }

    private fun sendRpaCmd(cmd: Byte, verbose: Boolean) {
        val sk = sessionKey ?: return
        val seq = nextSeq()
        val t = (System.currentTimeMillis() / 1000).toInt()
        val plain = byteArrayOf(
            ((seq shr 8) and 0xFF).toByte(), (seq and 0xFF).toByte(),
            ((t shr 24) and 0xFF).toByte(), ((t shr 16) and 0xFF).toByte(),
            ((t shr 8) and 0xFF).toByte(), (t and 0xFF).toByte(),
            cmd, 0, 0, getBatteryPct().toByte(), 0, 0, 0, 0, 0, 0, 0
        )
        writeRaw(packFrameWithSeq(byteArrayOf(1, 19), gcmEncrypt(sk, plain), seq))
        if (verbose) log("[TX 0113] rpaCmd=$cmd seq=$seq")
    }

    // ===== 解析车端状态 =====
    private fun parseVehicleStatus(p: ByteArray) {
        if (p.size < 8) return
        hasVehicleStatus = true
        val b0 = p[0].toInt() and 0xFF
        val b1 = p[1].toInt() and 0xFF
        val b2 = p[2].toInt() and 0xFF
        val b3 = p[3].toInt() and 0xFF
        val b4 = p[4].toInt() and 0xFF
        val b5 = p[5].toInt() and 0xFF
        val b7 = p[7].toInt() and 0xFF
        val openMask = (if ((b0 and 3) != 0) 1 else 0) or (if (((b0 shr 2) and 3) != 0) 2 else 0) or
                (if (((b0 shr 4) and 3) != 0) 4 else 0) or (if (((b0 shr 6) and 3) != 0) 8 else 0)
        val l0 = b1 and 3
        val l1 = (b1 shr 2) and 3
        val l2 = (b1 shr 4) and 3
        val l3 = (b1 shr 6) and 3
        val allLocked = l0 == 1 && l1 == 1 && l2 == 1 && l3 == 1
        val winMask = (if ((b2 and 3) != 0) 1 else 0) or (if (((b2 shr 2) and 3) != 0) 2 else 0) or
                (if (((b2 shr 4) and 3) != 0) 4 else 0) or (if (((b2 shr 6) and 3) != 0) 8 else 0)
        stDoorOpenMask = openMask
        stDoorLockMask = b1
        carAllLocked = allLocked
        stWinMask = winMask
        stHoodOpen = (b3 shr 2) and 3
        stTrunkOpen = (b3 shr 4) and 3
        stSunroof = b4 and 7
        stEptReady = (b5 shr 3) and 3
        stEngine = (b5 shr 5) and 3
        // b7 没用上但保留读取
        val _v = b7
        log("[0102] ${if (allLocked) "全锁" else "未锁"} 门=$openMask 窗=$winMask 尾=$stTrunkOpen ENG=$stEngine")
    }

    private fun parseRpaStatus(p: ByteArray) {
        if (p.size < 10) return
        rpaStatusCode = p[6].toInt() and 0xFF
        rpaReasonCode = p[7].toInt() and 0xFF
        rpaAuxInfo = p[8].toInt() and 0xFF
        log("[0114] status=${rpaStatusName(rpaStatusCode)}($rpaStatusCode) reason=$rpaReasonCode aux=$rpaAuxInfo")
        when (rpaStatusCode) {
            1 -> {
                rpaMode = 1
                rpaArmed = true
                rpaRspaReady = false
                rpaParkInActive = false
                rpaParkInPaused = false
                rpaSessionStarted = false
                stateMsg = "车位已就绪 · 可开始自动泊入"
            }
            38 -> {
                if (rpaArmed && !rpaRspaReady && rpaMode != 1) {
                    main.postDelayed({
                        if (sessionKey != null && rpaArmed && !rpaRspaReady && rpaMode != 1) {
                            rpaMode = 2
                            sendRpaCmd(RPA_RSPA_REQ, true)
                        }
                    }, 350L)
                }
            }
            5, 7 -> {
                if (rpaMode == 1 && rpaStatusCode == 7) {
                    rpaParkInActive = false
                    rpaParkInPaused = false
                    stateMsg = "自动泊入准备就绪"
                } else {
                    rpaMode = 2
                    rpaRspaReady = true
                    stateMsg = "直进直出已就绪"
                    if (pendingHoldDir != 0) {
                        val d = pendingHoldDir
                        pendingHoldDir = 0
                        beginHold(d)
                    }
                }
            }
            39 -> {
                if (rpaMode == 1) {
                    rpaParkInActive = true
                    rpaParkInPaused = false
                    rpaSessionStarted = true
                    stateMsg = "自动泊入进行中..."
                } else {
                    rpaRspaReady = true
                    if (pendingHoldDir != 0) {
                        val d = pendingHoldDir
                        pendingHoldDir = 0
                        beginHold(d)
                    }
                }
            }
            10, 11 -> {
                if (rpaMode == 1) {
                    rpaParkInActive = false
                    rpaParkInPaused = true
                    stateMsg = if (rpaStatusCode == 10) "泊入已暂停" else "可继续泊入"
                } else {
                    rpaRspaReady = true
                    if (pendingHoldDir != 0) {
                        val d = pendingHoldDir
                        pendingHoldDir = 0
                        beginHold(d)
                    }
                }
            }
            8, 9, 12, 15 -> {
                val prevMode = rpaMode
                holdHeartbeat?.let { main.removeCallbacks(it) }
                holdHeartbeat = null
                rpaHoldDir = 0
                pendingHoldDir = 0
                rpaSessionStarted = false
                rpaRspaReady = false
                rpaParkInActive = false
                rpaParkInPaused = false
                rpaArmed = false
                rpaMode = 0
                stateMsg = when (rpaStatusCode) {
                    9 -> if (rpaReasonText(rpaReasonCode).isEmpty()) "已熄火并锁车设防" else "已熄火锁车：${rpaReasonText(rpaReasonCode)}"
                    12 -> if (prevMode == 1) "自动泊入已完成" else "驻车完成"
                    15 -> if (rpaReasonText(rpaReasonCode).isEmpty()) "泊车失败 (reason=$rpaReasonCode)" else "泊车失败：${rpaReasonText(rpaReasonCode)}"
                    else -> "已退出遥控泊车"
                }
            }
        }
    }

    private fun parseRpaVehicleData(p: ByteArray) {
        if (p.size < 31) return
        hasRpaData = true
        last0117Ms = System.currentTimeMillis()
        rpaGear = p[6].toInt() and 0xFF
        var sp = ((((p[7].toInt() and 0xFF) shl 8) or (p[8].toInt() and 0xFF)) * 0.05625)
        if (sp > 3.0) sp = sp * 1.03 + 1.25
        rpaSpeedKmh = sp.toInt()
        rpaSlotType = p[9].toInt() and 0xFF
        rpaQuartile = p[10].toInt() and 0xFF
        rpaUpCorX = ((p[11].toInt() and 0xFF) shl 8) or (p[12].toInt() and 0xFF)
        rpaUpCorY = ((p[13].toInt() and 0xFF) shl 8) or (p[14].toInt() and 0xFF)
        rpaDownCorX = ((p[15].toInt() and 0xFF) shl 8) or (p[16].toInt() and 0xFF)
        rpaDownCorY = ((p[17].toInt() and 0xFF) shl 8) or (p[18].toInt() and 0xFF)
        for (i in 0 until 12) {
            rpaPdc[i] = if (19 + i < p.size) p[19 + i].toInt() and 0xFF else 0
        }
        if (p.size >= 33) {
            rpaSteerDeg10 = (((p[32].toInt() and 0xFF) or ((p[31].toInt() and 0xFF) shl 8)).toShort()).toInt()
        }
    }

    // ===== 文案 =====
    private fun rpaStatusName(i: Int): String = when (i) {
        0 -> "正常"
        1 -> "泊入模式"
        2 -> "连接并泊入"
        3 -> "泊出模式"
        5 -> "直进直出就绪"
        7 -> "泊车准备就绪"
        8 -> "已取消"
        9 -> "已退出"
        10 -> "已暂停"
        11 -> "暂停恢复"
        12 -> "泊车完成"
        14 -> "状态同步"
        15 -> "泊车失败"
        16 -> "提示"
        38 -> "模式初始化"
        39 -> "泊车激活中"
        else -> "状态$i"
    }

    private fun rpaReasonText(i: Int): String = when (i) {
        1 -> "泊车中断，请挂断电话"
        2 -> "泊车中断，请关闭车门"
        3 -> "泊车中断，请关闭行李箱盖"
        4 -> "泊车中断，请关闭引擎盖"
        5 -> "泊车中断，请移除障碍物"
        6 -> "已达到最大距离，请再次长按"
        7 -> "泊车中断，请清理摄像头"
        8 -> "泊车中断，请清理前雷达探头"
        9 -> "泊车中断，请清理后雷达探头"
        10 -> "泊车中断，请清理雷达探头"
        11 -> "泊车中断，请锁车门"
        12 -> "泊车中断，请等待通讯恢复后继续"
        13 -> "泊车中断，车辆未设防，请锁车后继续"
        14 -> "泊车中断，请保持泊车页在前台"
        48 -> "泊车终止，用户长时间未响应"
        49 -> "泊车终止，泊车系统关闭"
        50 -> "泊车终止，中断恢复超时"
        51 -> "泊车终止，手机电量低"
        52 -> "泊车终止，油门踏板干预"
        53 -> "泊车终止，方向盘干预"
        54 -> "泊车终止，泊车系统受限"
        55 -> "泊车终止，关联系统受限"
        56 -> "泊车终止，坡度受限"
        57 -> "泊车终止，速度超限"
        58 -> "泊车终止，功能冲突"
        59 -> "泊车终止，泊车超时"
        60 -> "泊车终止，中断次数过多"
        61 -> "泊车终止，揉库次数超限"
        62 -> "泊车终止，通讯超时"
        63 -> "泊车终止，空间车位受限"
        64 -> "泊车终止，整车动力受限"
        65 -> "泊车终止，整车掉电"
        66 -> "发动机熄火或者掉电"
        67 -> "泊车终止，电子手刹干预"
        68 -> "泊车终止，档位干预"
        69 -> "泊车终止，制动干预"
        70 -> "泊车终止，恶劣天气"
        71 -> "泊车终止，巡航条件不满足"
        72 -> "泊车终止，搜索车位超限"
        73 -> "泊车终止，轨迹超出规划"
        74 -> "泊车终止，巡航超时"
        75 -> "泊车终止，车辆无法移动"
        76 -> "泊车终止"
        77 -> "泊车终止，不满足泊车需求"
        78 -> "泊车终止，摄像头被覆盖"
        80 -> "泊车终止，前超声波雷达被覆盖"
        81 -> "泊车终止，后超声波雷达被覆盖"
        82 -> "泊车终止，前后超声波雷达被覆盖"
        96 -> "发动机点火失败，请锁车重试"
        120 -> "蓝牙连接断开"
        144 -> "进入遥控泊车模式失败，请退出后重试"
        else -> ""
    }

    private fun resetRpaState() {
        rpaArmed = false
        rpaMode = 0
        rpaRspaReady = false
        rpaParkInActive = false
        rpaParkInPaused = false
        rpaSessionStarted = false
        rpaHoldDir = 0
        rpaStatusCode = -1
        rpaReasonCode = 0
        rpaAuxInfo = 0
        hasRpaData = false
        rpaGear = 0
        rpaSpeedKmh = 0
        rpaSlotType = 0
        rpaQuartile = 0
        rpaUpCorX = 0
        rpaUpCorY = 0
        rpaDownCorX = 0
        rpaDownCorY = 0
        rpaSteerDeg10 = 0
        for (i in rpaPdc.indices) rpaPdc[i] = 0
        hasVehicleStatus = false
        carAllLocked = true
        stDoorOpenMask = 0
        stEngine = 0
        stEptReady = 0
        pendingHoldDir = 0
    }

    @SuppressLint("MissingPermission")
    private fun disconnectInternal() {
        stopScan()
        holdHeartbeat?.let { main.removeCallbacks(it) }
        holdHeartbeat = null
        handshakeTimer?.let { main.removeCallbacks(it) }
        handshakeTimer = null
        try { gatt?.disconnect() } catch (_: Throwable) {}
        try { gatt?.close() } catch (_: Throwable) {}
        gatt = null
        writeChar = null
        notifyChar = null
        sessionKey = null
        authKey = null
        mk1 = null
        vk2 = null
        isReady = false
    }
}
