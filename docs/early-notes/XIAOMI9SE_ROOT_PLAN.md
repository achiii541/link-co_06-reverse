# 小米9SE（sirius）Root 取证方案

> 目标：在**不修改 APK** 的前提下拿到领克 App 的登录态与车控报文。
> 关键点：装**官方原版**（官方签名）→ 加固壳不触发 → root 后直接读数据 + Frida hook。
> 编制日期：2026-10-30

---

## 0. 为什么这条路能成

| 事实 | 影响 |
|---|---|
| 小米14 上改包被几维安全 `libKwProtectSDK.so` 签名校验 kill -9 | 改包路线（debuggable/Frida Gadget）**全部作废** |
| 小米9SE 可 root | 不改 APK 也能读 `/data/data` |
| APK `minSdkVersion=24`，只带 `arm64-v8a` | 小米9SE（SD712 / arm64 / Android 11）**可以装** |
| 装官方原版 → 签名一致 | 加固壳**不会**触发 |

---

## 1. 阶段一：解锁 Bootloader（**必须，7 天等待**）

> 这是整条路唯一的时间成本，越早开始越好。

1. 手机登录**小米账号**（和申请解锁的是同一个）
2. 设置 → 我的设备 → 全部参数 → 连点「MIUI 版本」7 次 → 开启开发者选项
3. 开发者选项 → 打开 **USB 调试**、**OEM 解锁**
4. 设置 → 更多设置 → 开发者选项 → **设备解锁状态** → 点「绑定账号和设备」
5. **等 168 小时（7 天）** ← 不可跳过
6. 电脑装 **Mi Unlock Tool**（小米解锁工具，官网下载）
7. 手机关机 → **音量下 + 电源** 进 fastboot → USB 连电脑
8. Mi Unlock 登录同一账号 → 解锁

⚠️ **解锁会清空手机全部数据**，先备份。
⚠️ 解锁后开机第一屏会显示「unlocked」警告，正常。

---

## 2. 阶段二：刷 TWRP + Magisk

1. 下载 `sirius` 的 TWRP（twrp.me 或 XDA 的 sirius 版块）
2. fastboot 模式：
   ```
   fastboot flash recovery twrp.img
   fastboot boot twrp.img          # 先进去看能不能正常挂载 /data
   ```
3. Root（两种任选）：
   - **简单**：TWRP 里直接刷 `Magisk-v27.x.zip`
   - **推荐**：Magisk App 里「安装 → 选择并修补 boot.img」→ `fastboot flash boot magisk_patched.img`
4. 开机装 Magisk App，确认显示已安装

验证：
```powershell
adb shell su -c id
# 期望输出 uid=0(root)
```

> 老机型注意：MIUI 12.5 / Android 11 上首次开机可能较慢；若卡 MIUI logo，重刷 boot.img 即可。

---

## 3. 阶段三：装官方 App 并登录

```powershell
# 用官方原版，绝对不要重签名
adb install -r "c:\Users\PC\Desktop\fifa\linkco\apk\lynkco-4.2.3.apk"
```

手机上打开 App，**登录绑车那个账号**（短信验证码 / 极验，正常走）。

---

## 4. 阶段四：取数据

### 4.1 直接打包 App 私有目录（最快）

```powershell
# Magisk 的 su，不是 adb root
adb shell su -c "tar cf - /data/data/com.lynkco.customer" > dump_root.tar
```

然后解包扫描：

```powershell
mkdir dump_root
tar -xf dump_root.tar -C dump_root
python tools\scan_dump.py dump_root -o dump_root_report.txt
```

**重点看 `databases/geely2c-db.db` 的三张表**（表结构我们已经在小米14 的空包里解析出来了）：

| 表 | 字段 |
|---|---|
| `CURRENT_USER` | `ACCESS_TOKEN` / `REFRESH_TOKEN` / `ID_TOKEN` / **`TC_TOKEN`** / `VIN` / `CLIENT_ID` |
| `TC_VEHICLE_PROFILE` | `VIN` / `PNO18` / `TBOX_PLATFORM` / `IHU_PLATFORM` / `MODEL_CODE` …（48 字段） |
| `TC_DICTIONARY` | 车控指令超时表：`RDL`/`RDU`/`RHL`/`RWS`/`RSH`/`RES`/`RTL`/`JOU`/`RPC` |

用 `tools/dbdump.py` 同样的方法读：

```powershell
python -c "import sqlite3;c=sqlite3.connect(r'dump_root\geely2c-db.db')"
```

### 4.2 Frida hook（拿到真实车控报文，这是最终目标）

```powershell
# 1) 推 frida-server（arm64）到设备
adb push frida-server-16.x-android-arm64 /data/local/tmp/fs
adb shell su -c "chmod 755 /data/local/tmp/fs"
adb shell su -c "/data/local/tmp/fs &"
adb forward tcp:27042 tcp:27042

# 2) hook OkHttp，打印完整 URL + 请求体 + 响应体
frida -U -f com.lynkco.customer -l hook_okhttp.js
```

hook 目标（按优先级）：

1. `okhttp3.internal.http.RealInterceptorChain.proceed` → 完整 URL + headers + body
2. `okhttp3.CertificatePinner.check$okhttp` → 顺便绕过 pin，可配合 mitmproxy
3. `com.ecarx.open.http.JNIUtils` 的 native 方法 → 拿到 `sign` 的输入输出对，**这是复刻请求的最后一块拼图**
4. `com.lynkco.vehicle.usp.http.control.*` → 车控请求对象

---

## 5. 拿到数据后的判断

```
CURRENT_USER 有 ACCESS_TOKEN / TC_TOKEN？
├─ 有 ──► PC 上直接 curl 试：
│           GET https://iov-service.lynkco.com/iov/api/v1/car/list
│           Header: Authorization: Bearer <ACCESS_TOKEN>
│         通了 → 车况可读，先做「车况 App」
│         不通 → 需要 sign，继续 4.2
│
└─ 没有 ──► App 没登录成功 / 数据在别处（看 mmkv、no_backup）
```

---

## 6. 风险与边界

- **只动自己的设备、自己的账号、自用不分发**。一旦分发或用于他人车辆，性质就变了。
- 解锁清数据；刷机有变砖风险（sirius 资料齐全，风险低）。
- 数字钥匙（BLE/DK/ICCE/CCC）涉及车辆物理安全，**建议直接放弃这条线**，只做远程 HTTP 车控。
- 主力机（小米14）保持官方原样，别动。

---

## 7. 时间线建议

| 时间 | 动作 |
|---|---|
| **今天** | 完成阶段一第 1~4 步，把 168 小时倒计时启动（免费，不用等在场） |
| 7 天后 | 解锁 → TWRP → Magisk（1 小时内完成） |
| 装完 | 装官方 App → 登录 → 取数据（半小时） |
| 拿到 token | PC 实测接口（半小时出结论） |

> 等待这 7 天里，可以并行推进「静态 patch `libKwProtectSDK.so`」，两条路谁先通走谁。
