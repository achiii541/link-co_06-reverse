# 免 root 取证方案（A + B）执行清单

> 目标：在不 root 的前提下，拿到领克 App 的**认证凭据**与**车况/车控报文的真实结构**，
> 用来判断 Flutter 自用车控 App 能做到哪一步。
> 编制日期：2026-10-30

---

## 0. 结论先行：为什么不需要 root

| 手段 | 需要 root | 需要改包 | 说明 |
|---|---|---|---|
| **A. `adb backup`** | ❌ | ❌ | `allowBackup="true"`，但**实测导出为空**（见 §2.1），优先级已下调 |
| **B. `debuggable=true` + 重签** | ❌ | ✅ | 拿到 `run-as`，可整包拖私有数据 |
| C. Frida Gadget 注入 | ❌ | ✅ | 被 dex 布局扰动卡住（apktool 出不了 smali） |
| D. frida-server | ✅ | ❌ | 唯一必须 root 的 |

**真正的卡点不是 root，是 dex 布局被扰动导致无法 smali 注入**（见 `VEHICLE_CONTROL_API.md` §13.6）。

### 环境已就绪（本轮已确认/补齐）

| 工具 | 路径 | 状态 |
|---|---|---|
| JDK 21 | `tools/jdk/jdk-21.0.12.1+1/bin/java.exe` | ✅ |
| apktool 2.11.1 | `tools/apktool/apktool.jar` | ✅ |
| uber-apk-signer 1.3.0 | `tools/uber-apk-signer.jar` | ✅ 本轮下载（自带 zipalign + v1/v2/v3 签名） |
| Python 3.14.3 | `C:\Users\PC\.workbuddy\binaries\python\versions\3.14.3\python.exe` | ✅ |
| adb | PATH | 待确认 |

---

## 1. 前置确认（做一次）

```powershell
adb devices -l
```

### ⚠ 当前实测环境（2026-10-30）

```
adb-DB8124CB40363-CmtB9o._adb-tls-connect._tcp   device  D1s_2nd-M    ← 没装领克
emulator-5554                                     device  NX789J       ← 装了领克 ✅
```

**连着两台设备，所有命令必须带 `-s`，否则报 `more than one device/emulator`。**
脚本已支持：

```powershell
.\tools\stepA_backup.ps1          -Serial emulator-5554
.\tools\stepB_patch_install.ps1   -Serial emulator-5554
.\tools\stepB_pull_data.ps1       -Serial emulator-5554
```

---

## 2. 方案 A：`adb backup`（先做这个，零风险）

```powershell
.\tools\stepA_backup.ps1                  # 多设备加 -Serial xxxx
```

### 手机上必须这么做

1. 会弹出「完整备份」确认界面 → 点 **「备份我的数据」**
2. **密码框保持为空** —— 设了密码就解不开，`ab_unpack.py` 会要求重做

### 脚本会做

1. 触发 `adb backup -f backup.ab -noapk com.lynkco.customer`
2. 校验大小（<1KB = 失败，通常是手机上没点确认）
3. `ab_unpack.py` 解包成 `backup.tar`（失败会 `backup.ab` 只有 47 字节，这是历史遗留的失败样本）
4. `tar -xf` 到 `dump_a/`
5. `scan_dump.py` 扫描 → `dump_a_report.txt`

### 2.1 ⚠ 已实测：A 在这台机器上是「空备份」

工作区里那份历史 `backup.ab`（47 字节）**不是失败，而是有效的空备份**：

```
[info] version=5 compressed=1 encryption=none
[OK] 已写出 backup.tar (1024 字节 tar)     ← 1024 字节 = 只有 tar 结束标记，零内容
```

根因已定位：`apk/decoded/res/xml/data_extraction_rules.xml` 内容是一个**空规则**：

```xml
<data-extraction-rules>
    <cloud-backup />          ← 没有任何 include，等于全部排除
</data-extraction-rules>
```

Android 12+ 上 `dataExtractionRules` 会覆盖 `allowBackup`，所以 `adb backup` 拿不到东西。

> **结论：方案 A 在这台 Android 12+ 设备上基本没戏，直接走方案 B。**
> 脚本仍然保留（换台老设备/老系统可能能用），但不要再在 A 上耗时间。

### 失败处理

| 现象 | 原因 | 处理 |
|---|---|---|
| `backup.ab` = 47 字节 | 空备份（dataExtractionRules 排除）或手机上取消 | 重跑一次确认；仍为空 → 走方案 B |
| 提示「备份是加密的」 | 设了密码 | 重做，密码留空 |
| 备份成功但内容很少 | App 用规则排除了数据 | 转方案 B |

---

## 3. 方案 B：改 `debuggable` + 重签（A 不够时再做）

```powershell
.\tools\stepB_patch_install.ps1           # 会提示确认；加 -Force 跳过
```

### 脚本会做

1. `apk/decoded/AndroidManifest.xml`：`android:debuggable="false"` → `"true"`（自动备份 `.bak`）
2. `apktool b` 重新打包 → `out/patched-debuggable-unsigned.apk`
3. 若无密钥则生成 `tools/debug.keystore`（alias `lynkco` / 口令 `android123`）
4. `uber-apk-signer` 做 zipalign + v1/v2/v3 签名 → `out/*-aligned-*Signed.apk`
5. `adb uninstall` → `adb install`

### ⚠ 两个必须知道的代价

1. **改签名后无法覆盖安装**，必须先 `uninstall` → **App 数据清空，装完要重新登录一次**。
2. 几维安全（KiwiSec）壳如果校验签名，**改包后 App 可能闪退/打不开**。
   若发生 → 回退方案 A，或只能上 root（方案 D）。

### 装完取数

```powershell
# 1) 手机上打开 App，登录一次
# 2) 回到电脑：
.\tools\stepB_pull_data.ps1
```

流程：验证 `run-as` 可用 → 在设备内 `tar` 打包 → `adb pull` → 解到 `dump_b/` → 扫描 → `dump_b_report.txt`。

---

## 4. 拿到 dump 后，我们要找什么

`scan_dump.py` 会自动按这些关键字扫描：

### 4.1 认证凭据（决定能不能复用登录态）

```
accessToken / refreshToken / svcToken / centerTokenDto.token
utdid / deviceId / clientId / appId / secretKey
```

> 已在 `BUNDLE_FINDINGS.md` 里看到 `data.centerTokenDto.token` 是新版 accessToken 的位置。
> 找到 `refreshToken` 尤其关键 —— 极验只在登录时需要，refresh 不需要。

### 4.2 车辆与车况缓存（这就是我们缺的响应结构）

```
vin / vehicleId
vehicleStatus / basicVehicleStatus / electricVehicleStatus
doorStatus / windowStatus / batteryLevel / soc / chargeStatus
mileage / odo / fuelLevel / tyrePressure / climateStatus
latitude / longitude
```

**只要 dump 里有一份车况 JSON，就等于拿到了响应契约** —— 这是从「只能看接口清单」跨越到「能写解析代码」的关键一步。

### 4.3 顺带看

- `shared_prefs/*.xml` — 配置与缓存
- `mmkv/` — MMKV 存储（领克用了 `libmmkv.so`）
- `databases/*.db` — greenDao（`DaoMaster`/`DaoSession` 已在 dex 里见到），可能存车辆档案
- `app_webview/` — Cookie / localStorage（可能有 SSO token）

---

## 5. 分叉判断：拿到之后怎么走

> A 已实测为空（§2.1），**正常路径是直接从方案 B 开始**。

```
dump 成功？
├─ 找到车况 JSON 结构 ──────────────► 可以直接写 Flutter 的解析层
│                                     剩下的只有「请求怎么签」这一个问题
│
├─ 只找到 token，没车况 ───────────► 用 token 实测 /iov/api/v1/car/list
│                                     通了 → 车况可拿；不通 → 全链路要签名
│
└─ 什么都没有 ─────────────────────► 只能上方案 C（Gadget 注入，需先解决 dex）
                                     或方案 D（root）
```

**第 2 条分支是性价比最高的**：只要一个真实账号 + token，半小时就能定生死。

---

## 6. 注意事项

- **自用边界**：只拉自己的 App 数据、只登自己的账号、不分发。
- 方案 B 会**清空 App 数据**，跑之前确认你能接受重新登录。
- 脚本都会自动备份原始文件（`AndroidManifest.xml.bak`），可回退。
- 若 `adb backup` 在你的机型上被厂商禁用（部分国产 ROM），直接走方案 B。

---

## 7. 脚本清单

| 脚本 | 作用 |
|---|---|
| `tools/stepA_backup.ps1` | A：adb backup → 解包 → 扫描 |
| `tools/ab_unpack.py` | 解 `.ab`（仅未加密；加密会提示重做） |
| `tools/stepB_patch_install.ps1` | B：改 debuggable → 重打包 → 签名 → 安装 |
| `tools/stepB_pull_data.ps1` | B：run-as 拉私有数据 → 扫描 |
| `tools/scan_dump.py` | 扫描 dump，定位 token / 车况缓存 |
