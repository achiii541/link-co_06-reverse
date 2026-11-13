# 领克 App（Lynk & Co）逆向笔记

> 逆向目标：领克官方 App `com.lynkco.customer`
> 分析日期：2026-10-29
> 方法：ADB 导出 APK + 静态二进制提取（**未 root，未做运行时 dump / 抓包**）

---

## 0. 目录

1. [样本信息](#1-样本信息)
2. [样本提取与还原流程](#2-样本提取与还原流程)
3. [关键发现：DEX 结构异常](#3-关键发现dex-结构异常)
4. [域名与网关体系](#4-域名与网关体系)
5. [环境配置（多套环境）](#5-环境配置多套环境)
6. [接口清单](#6-接口清单)
7. [鉴权与安全机制](#7-鉴权与安全机制)
8. [Native 库与证书](#8-native-库与证书)
9. [下一步逆向建议](#9-下一步逆向建议)
10. [产物文件清单](#10-产物文件清单)

---

## 1. 样本信息

| 项 | 值 |
|---|---|
| 包名 | `com.lynkco.customer` |
| versionName | `4.2.3` |
| versionCode | `402030320` |
| minSdk / targetSdk | 24 / 30 |
| primaryCpuAbi | `arm64-v8a`（仅此一种 ABI） |
| APK 大小 | 284,901,063 字节（272 MB） |
| classes.dex | 132,961,856 字节（127 MB），**单 dex** |
| 技术栈 | 原生 Kotlin/Java + Weex + Unity3D（`libil2cpp.so`）+ Cordova H5 |
| 设备 | 小米 `23127PN0CC`（houji），序列号 `c6b2e8ba` |
| 安装路径 | `/data/app/~~Us3DKvK-qKc0O8Igm3YeGg==/com.lynkco.customer-TOZ0W19YNdCXo1Xpl7zaRw==/base.apk` |
| 首次安装 | 2026-05-29 |

第三方依赖：华为 HMS / AGConnect、高德地图、友盟、极光推送、腾讯云 IM（`libImSDK.so`）、
阿里一键登录、百度安全 SDK、七鱼客服、火山引擎 APM、神策埋点、Unity3D、Weex。

---

## 2. 样本提取与还原流程

可复现的完整命令：

```powershell
# 0) 多设备时必须用 -s 指定序列号
adb devices -l
adb -s c6b2e8ba shell pm list packages | Select-String lynkco
adb -s c6b2e8ba shell dumpsys package com.lynkco.customer   # 版本信息
adb -s c6b2e8ba shell pm path com.lynkco.customer           # 只有一个 base.apk，无 split

# 1) 导出 APK
adb -s c6b2e8ba pull /data/app/~~Us3DKvK-qKc0O8Igm3YeGg==/com.lynkco.customer-TOZ0W19YNdCXo1Xpl7zaRw==/base.apk .\apk\lynkco-4.2.3.apk
```

无 Python / Java / 7z 环境，全部用 PowerShell + .NET 完成：

```powershell
# 2) 提取关键文件（ZipFile 直接读压缩包内条目）
Add-Type -AssemblyName System.IO.Compression.FileSystem
$z = [System.IO.Compression.ZipFile]::OpenRead(".\apk\lynkco-4.2.3.apk")
[System.IO.Compression.ZipFileExtensions]::ExtractToFile($e, $dst, $true)
```

```powershell
# 3) URL / 域名正则扫描（32MB 分块，Latin1 解码后匹配）
#    见 tools/scan_dex.ps1
powershell -ExecutionPolicy Bypass -File tools\scan_dex.ps1 -File apk\classes.dex -Out out\urls_raw.txt

# 4) 路径常量扫描
#    见 tools/scan_paths.ps1
powershell -ExecutionPolicy Bypass -File tools\scan_paths.ps1 -File apk\classes.dex -Out out\paths_all.txt

# 5) 按服务前缀分组
#    见 tools/group.ps1
powershell -ExecutionPolicy Bypass -File tools\group.ps1 -In out\paths_all.txt -Out out\api_grouped.txt

# 6) 关键字上下文（找鉴权常量）
#    见 tools/ctx.ps1（Needles 为逗号分隔字符串）
powershell -ExecutionPolicy Bypass -File tools\ctx.ps1 -File apk\classes.dex -Needles "Authorization,bearer" -Max 3
```

### 坑位记录

1. **PowerShell 5.1 无 `-shl` / `-shr`**，手拼 u32 会静默出错。改用 `[System.BitConverter]::ToUInt32($b, $o)`。
2. **`-bor` 优先级低于换行**，跨行写会报 `op_BitwiseOr`。必须包一层括号：
   `([RegexOptions]::Compiled -bor [RegexOptions]::IgnoreCase)`。
3. **`powershell -File` 传数组参数不可靠**，会退化成单个字符串。改为逗号分隔字符串 + 脚本内 `-split ','`。
4. **DEX header 字段偏移**：`file_size@0x20`、`header_size@0x24`、`endian_tag@0x28`、
   `map_off@0x34`、`string_ids_size@0x38`、`string_ids_off@0x3C`。
5. **`string_data_item` 的 uleb128 是 UTF-16 长度，不是字节长度**，真正的 MUTF-8 载荷以 `0x00` 结尾。
6. `Get-Content` 读回写文件会被编码策略拦截，统一用 `[System.IO.File]::ReadAllLines / WriteAllLines`。

### 无法完成的动作（需 root）

```
adb shell ls /data/app/.../oat        -> Permission denied   (drwxr-x--x system:system)
adb shell ls /data/data/com.lynkco.customer -> Permission denied
```
因此**拿不到 vdex/odex，也无法 `/proc/<pid>/mem` 内存 dump**。App 进程确实在跑：
```
u0_a457  5617   com.lynkco.customer
u0_a457 26056   com.lynkco.customer:dkservice
```

---

## 3. 关键发现：DEX 结构异常

`classes.dex` 的 header：

```
magic     = "dex\n035\0"
file_size = 132,961,856   (0x20)  ✓ 与文件实际大小一致
endian    = 0x12345678    (0x28)  ✓
map_off   = 124,872       (0x34)
string_ids_size = 1,036   (0x38)  ← 异常
string_ids_off  = 112     (0x3C)
type_ids_size   = 193     (0x40)
proto_ids_size  = 217     (0x48)
field_ids_size  = 251     (0x50)
method_ids_size = 497     (0x58)
class_defs_size = 45      (0x60)
data_size       = 110,024 (0x68)
data_off        = 15,056  (0x6C)
```

**矛盾点**：

- 按 header 推算，整个 DEX 结构只占 **约 125 KB**，而文件有 **127 MB**。
- 文件尾部偏移 `len-256` 附近存在疑似 map_list 结构，其中第一条
  `string_id_item` 的 size 为 `0x7318 = 29,464`，与 header 的 `1,036` 严重不符。
- 用 `dex\n0` magic 全文扫描（除偏移 0 外）**没有任何第二个 DEX 头**，排除"尾部藏 dex"。
- 但 `Lcom/lynkco/...` 类名在文件中出现 **19,174 次**，分布区间 `0x2B3256`（2.8 MB）→ `0x7D36A46`（131 MB），
  说明**真实字节码数据明文存在于文件内，且未被加密**。

**结论**：header 被改动过（或为非常规生成），`string_ids` 表不可信，
`dexdump / jadx / apktool / baksmali` 等按 header 解析的工具会直接失败或输出残缺。
`lib/` 下**没有** `libjiagu / libshell / libSecShell / libDexHelper` 等典型加固壳 so，
所以更像是自研/定制的 dex 布局扰动，而非商业加固。

**绕过方案（已采用）**：放弃结构化解析，直接对 127 MB 字节流做正则提取 URL 与路径常量。
实测有效，共提取 **926 条 URL/域名** + **3,877 条路径**（过滤后 1,246 条真实接口）。

---

## 4. 域名与网关体系

### 4.1 主业务域（`*.lynkco.*`）

| 用途 | 地址 | 证据 |
|---|---|---|
| **API 主基址（生产）** | `https://app-services.lynkco.com.cn/` | `AppEnvConf.json` + 实测完整 URL |
| H5 | `https://h5.lynkco.com/app-h5/dist/web/` | `AppEnvConf.json` |
| H5（旧） | `https://h5.lynkco.cn/app-h5/dist/web/` | `AppEnvConf.json` |
| Weex bundle CDN | `https://lynk-capp-prod.oss-cn-hangzhou.aliyuncs.com/lynkco2-prod/` | `AppEnvConf.json` |
| 静态 CDN | `https://app-cdn.lynkco.com/` | 大量 `lynkco2-prod/` `lynkco3-user-prod/` 路径 |
| 路由表 | `https://app-cdn.lynkco.com/path-map/pathMap-prod.json` | URL 扫描 |
| **SSO 登录** | `https://sso.lynkco.com/customer/login?client_id=` | dex 字符串 |
| 人脸核身 | `https://sso.lynkco.com/security/face` | dex 字符串 |
| 协议中心 | `https://sso.lynkco.com/policy/protocol?code=...` | dex 字符串 |
| 商城 API | `https://api-dmall.lynkco.com/` | URL 扫描 |
| 商城 H5 | `https://mmall.lynkco.com` | URL 扫描 |
| 车主中心 | `https://ownercenter.lynkco.com` | URL 扫描 |
| 二手车 | `https://usedcar.lynkco.com` | URL 扫描 |
| 道路救援（用户端） | `https://road-sideservice-app.lynkco.com` | URL 扫描 |
| 道路救援（员工端） | `https://road-sideservice-staff.lynkco.com/api` | URL 扫描 |
| 问卷/调研 | `https://mktcs.lynkco.com/api/survey` | URL 扫描 |
| 在线客服 | `https://webchat.lynkco.com` | URL 扫描 |
| 视频客服 | `https://vcs-c.lynkco.com` | URL 扫描 |
| 售后 | `https://aftersale.lynkco.com/mysterious/#/` | URL 扫描 |
| AI 助手入口 | `https://lkai.lynkco.com` | URL 扫描 |

### 4.2 车联 / TSP 域（亿咖通 ECARX `*.xchanger.cn`）

来自 `assets/host.txt`，CN 区 `default` 分支（领克走 default）：

| 网关 | 前缀规则 | 实际地址 |
|---|---|---|
| 单向认证（gen1SingleAuth） | `https://api` + `.xchanger.cn` | `https://api.xchanger.cn` |
| **双向 TLS（gen1MutualAuth）** | `https://tls-api` + `.xchanger.cn` | `https://tls-api.xchanger.cn` |
| CN 双向网关 | `https://g-apis` + `.xchanger.cn` | `https://g-apis.xchanger.cn` |
| 证书服务 | `https://api-sdk` + `.xchanger.cn` | `https://api-sdk.xchanger.cn` |
| ICCE 融合认证 | `https://icce-api` + `.xchanger.cn` | `https://icce-api.xchanger.cn` |

其他子域（实测 URL）：

```
https://dk.xchanger.cn         数字钥匙
https://im.xchanger.cn         IM
https://qr.xchanger.cn/api/qr/text/
https://scdn.xchanger.cn/term/userterms.html
https://scdn.xchanger.cn/term/flowterms.html
https://api.xchanger.cn/tsp-carsharing-platform/api/v1/
```

`host.txt` 完整区域矩阵（同一份 App 服务吉利全系品牌）：

| 区域 | 域名后缀 | 品牌分支 |
|---|---|---|
| EU | `.ecloudeu.com` | default / LOTUS / ZEEKR / VOLVO-GLOBAL / **LYNKCO(`lynkco-apis` / `lynkco-api`)** |
| APAC | `.ecloudkr.com` | default / RENAULT / LOTUS |
| NA | `.ecloudus.com` | default / RENAULT |
| SA | `.ecloudsa.com` | default |
| **CN** | **`.xchanger.cn`** | default / LOTUS(`.lotuscars.link`) / ZEEKR / VOLVO |
| TUR | `.ecloudtur.com` | default |

环境后缀：`testing = -test`、`staging = -stage`、`production = ""`。
注意 CN 区 `gen1MutualAuthEnvTrends / gen1SingleAuthEnvTrends / gen1CertEnvTrends` 均为 `"false"`，
即 **CN 区网关域名不随环境拼接后缀**，测试环境走独立域名。

### 4.3 吉利 / 其他域

```
https://api-recharge.geely.com              充电
https://galaxy-app.geely.com                银河 App
https://galaxy-user-api.geely.com           银河用户 API
https://agp-connect.geely.com/custom/list
https://ai-sprite.geely.com/agent/think/app AI Agent
https://ub-api.geely.com
https://ubpdata.geely.com/sa?project=lynkcoapp&token=schemaLimited-F5lDnOPq   埋点（token 明文）
https://app-backoffice.geely.com
http://obs-geometry.geely.com/lynkco/
https://smart-sales-app-api.geelynk.cn/api
https://mini-energy-map-prod.haohanpower.tech     充电桩（浩瀚）
https://haohan-h5-prod.haohanpower.tech
https://ykt-app-doc.oss-cn-hangzhou.aliyuncs.com/LYNKCO/PROD/lynkcoconfig.json
```

---

## 5. 环境配置（多套环境）

来源 `assets/conf/AppEnvConf.json`：

| 环境 | httpBaseUrl / apiBaseUrl | weexBaseUrl | h5BaseUrl |
|---|---|---|---|
| dev | `http://118.31.180.217/` | `http://10.200.93.136:8081/dist/native/` | — |
| sit | `http://118.31.180.217/` | `.../lynkco2-sit/` | `http://118.31.180.217/h5-sit/dist/web/` |
| uat | `https://lynkco-app-uat.test.geely.com/` | `.../lynkco2-uat/` | `https://h5-uat.lynkco.cn/h5-uat/dist/web/` |
| tra | `https://lynkco-app-tra.test.geely.com/` | `.../lynkco2-tra/` | `.../h5-tra/dist/web/` |
| release | `http://118.31.180.217/` | `.../lynkco2-sit/` | `http://118.31.180.217/h5-sit/dist/web/` |
| **production** | **`https://app-services.lynkco.com.cn/`** | `.../lynkco2-prod/` | `https://h5.lynkco.com/app-h5/dist/web/` |

其他测试域（dex 中）：`lynkco-test.com`、`lynkco-test.cn`、`test.geely.com`、
`geely-test.com`、`show.cmait.top:8090`（UAA/商城/俱乐部/staging）。

---

## 6. 接口清单

> 说明：
> - 路径来自 dex 字符串常量，**域名归属部分为实证、部分为推断**，见每节标注。
> - `{vin}` `{id}` `{mobile}` 等为路径占位符。
> - 统计口径：3,877 条原始路径，滤除 JVM 类描述符（`Lcom/...`）、Android 框架路径、
>   文件系统路径（`/proc` `/sys` `/system` `/data`）和资源文件名后，**保留 1,246 条**。

### 6.1 账号与认证（44 条）—— 域名：`https://app-services.lynkco.com.cn`（实证：扫到 `app-services.lynkco.com.cn/auth`）

```
/auth/login/login                     /auth/login/logout
/auth/login/mobileCodeLogin           /auth/login/onekey/mobileLogin
/auth/login/refresh                   /auth/login/sendSms
/auth/login/thirdparty/login          /auth/login/verifycode/image
/auth/logout
/auth/register/registerByMobile       /auth/register/sendSms
/auth/oauth2/v4/authorize             /auth/oauth2/v4/auth-code
/auth/oauth2/v3/access-code           /auth/oauth2/access-code
/auth/oauth2/auth_token/gid50e31eb1fa822b9
/auth/user/info                       /auth/user/getUserAgreementDetail
/auth/user/onekey/changeMobile        /auth/user/uploadAgreement
/auth/user/password/modify            /auth/user/password/secret/modify
/auth/user/password/sendSms
/auth/device/bind                     /auth/device/del
/auth/device/list                     /auth/device/remove
/auth/biometric/list                  /auth/biometric/getByFunctionId
/auth/config/getBiometricConfig
/auth/real/name/check/getToken        /auth/real/name/check/callBack
/auth/thirdparty/bind                 /auth/thirdparty/bind/status
/auth/thirdparty/unbind
/auth/account/baidu/openid            /auth/account/baidu/relation
/auth/account/resetuser/secure        /auth/account/session/secure
/auth/agreement/getListByCodes        /auth/cert/file
/auth/cert/info                       /auth/customer
/auth/lid/token                       /auth-center/account/session
```

### 6.2 车控（远端控制）—— 三个并行服务

**A. `/remote-control`（18 条，推断挂 xchanger 网关）**

```
/remote-control/vehicle/status/{vin}              /remote-control/vehicle/status/soc/{vin}
/remote-control/vehicle/status/state/{vin}        /remote-control/vehicle/status/journalLog/{vin}
/remote-control/vehicle/telematics/{vin}          /remote-control/vehicle/fragrance/{vin}
/remote-control/charging/reservation/{vin}        /remote-control/schedule/{vin}
/remote-control/ihu/jou/switch/sendCommand        /remote-control/ihu/jou/switch
/remote-control/ihu/jou/delete                    /remote-control/levc/getFridge/status
/remote-control/user/authorization/insert         /remote-control/user/authorization/selectStatus
/remote-control/user/authorization/status/journalLog/{vin}
/remote-control/user/authorization/vehicle/geofence/all/{vin}
/remote-control/app/faceInfo/insert               /remote-control/app/faceInfo/delete
```

**B. `/geelyTCAccess/tcservices`（16 条，吉利 TSP 接入层）**

```
/geelyTCAccess/tcservices/capability                     /geelyTCAccess/tcservices/capability/{vin}
/geelyTCAccess/tcservices/carConfig/{vin}                /geelyTCAccess/tcservices/data/dictionary
/geelyTCAccess/tcservices/ihu/send/to/car                /geelyTCAccess/tcservices/sent2car/sent
/geelyTCAccess/tcservices/vehicle/geofence               /geelyTCAccess/tcservices/vehicle/geofence/{id}
/geelyTCAccess/tcservices/vehicle/status/journalLogV4/{vin}
/geelyTCAccess/tcservices/vehicle/status/getBothJournalLog/{vin}
/geelyTCAccess/tcservices/vehicle/status/historyBySource/{vin}
/geelyTCAccess/tcservices/vehicle/status/journalLog/delete/{vin}
/geelyTCAccess/tcservices/vehicle/status/journalLog/mark/{vin}
/geelyTCAccess/tcservices/vehicle/telematics/activate/{vin}
/geelyTCAccess/tcservices/alias/bind/record
/geelyTCAccess/tcservices/internal/services/purchase-history
```

**C. `/api/v1/uspAggregation` + `/api/v1/usp`（USP = 统一服务平台，车控聚合）**

```
/api/v1/uspAggregation/queryVehicleState          /api/v1/uspAggregation/queryVehicleSwitchStatus
/api/v1/uspAggregation/queryVehicleCharging       /api/v1/uspAggregation/subscribeVehicleCharging
/api/v1/uspAggregation/switchVehicleStatus        /api/v1/uspAggregation/doorControl
/api/v1/uspAggregation/engineControl              /api/v1/uspAggregation/climateControl
/api/v1/uspAggregation/chargingController         /api/v1/uspAggregation/configVehicleCharging
/api/v1/uspAggregation/chargeTaskQuery            /api/v1/uspAggregation/dataPlanQuery
/api/v1/uspAggregation/queryTrancePoint           /api/v1/uspAggregation/runLogDelete
/api/v1/usp/vehicle-ability/query                 /api/v1/carAdapter/getDeviceInfo
/api/v1/protocol/signature/status                 /api/v1/image
/api/v1/ocr/idCard                                /api/v1/user/verify
/api/v1/device/{targetClient}/session
/api/v1/datasync/poistar                          /api/v1/datasync/poistar/{collectionId}
/api/v1/datasync/poistars
/api/v1/verification/{mobile}                     /api/v1/verification/mobilePhone/{mobile}
/ms-app-bff/api/v1.0/climate/getScheduleList
/ms-app-bff/api/v1.0/remoteControl/getSmartTemp
/ms-app-bff/api/1.0/permissions
/ms-remote-control/api/v1.0/remoteControl/queryProcessResult
```

### 6.3 数字钥匙（最完整的一组）

```
# ms-tsp-dkbs-geely（蓝牙钥匙 / CCC / ICCE / 交通卡）
/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/key-list
/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/key-info
/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/key-status
/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/pairing-code
/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/auth-blu-key
/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/bind-ccc-id
/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/unbind-ccc-id
/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/share-key
/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/sync-key-list
/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/phonecoef
/ms-tsp-dkbs-geely/api/v2.0/app/digital-key-center/key-list
/ms-tsp-dkbs-geely/api/v2.0/app/digital-key-center/sync-key-list
/ms-tsp-dkbs-geely/api/v1.0/app/icce-key/create-owner-icce-key
/ms-tsp-dkbs-geely/api/v1.0/app/icce-key/create-share-icce-key
/ms-tsp-dkbs-geely/api/v1.0/app/icce-key/loop-icce-key-status
/ms-tsp-dkbs-geely/api/v1.0/app/icce-key/remove
/ms-tsp-dkbs-geely/api/v1.0/app/icce-key/upload-calibration-data
/ms-tsp-dkbs-geely/api/v1.0/app/traffic-card/get-card-status
/ms-tsp-dkbs-geely/api/v1.0/app/traffic-card/get-partner-token
/ms-tsp-dkbs-geely/api/v1.0/app/traffic-card/traffic-card-list

# ms-tsp-bks-geely（v1.5，蓝牙钥匙生命周期）
/ms-tsp-bks-geely/api/v1.5/digital-key-center/create-blu-key
/ms-tsp-bks-geely/api/v1.5/digital-key-center/active-blu-key
/ms-tsp-bks-geely/api/v1.5/digital-key-center/auth-blu-key
/ms-tsp-bks-geely/api/v1.5/digital-key-center/update-blu-key
/ms-tsp-bks-geely/api/v1.5/digital-key-center/reset-blu-key
/ms-tsp-bks-geely/api/v1.5/digital-key-center/create-share-key
/ms-tsp-bks-geely/api/v1.5/digital-key-center/loop-active-status

# digitalkey-service-20 / dk-pki / tsp-dk-nfc（CCC 数字钥匙 + PKI + 华为钱包）
/digitalkey-service-20/api/v1/digitalkeys
/digitalkey-service-20/api/v1/getDkStatus
/digitalkey-service-20/api/v1/nfc/card/write
/digitalkey-service-20/api/v1/nfc/card/lock
/dk-pki/api/v1/cert/car
/dk-pki/api/v1/cert/client
/tsp-dk-nfc/api/v2/hw/applet/auth
/tsp-dk-nfc/api/v2/hw/applet/personalize
/tsp-dk-nfc/api/v2/hw/pass/create
/tsp-dk-nfc/api/v2/hw/pass/{digitalkeyId}
```

钥匙相关 Activity（可用于定位入口）：
`com.lynkco.vehicle.usp.ui.key.UspKeyActivity`、`ThreeCKeyActivity`、`KeyDiagnoseActivity`、
`A3BluetoothKeyActivity`、`A3KeyManagementActivity`、
`com.geely.snc.digitalkey.base.service.DigitalKeyBgService`、
`com.lynkco.vehicle.activity.lockView.OfflineKeyActivity`。

### 6.4 充电（39 + 8 + 5 + 4 + 14 条）

```
# /gep/v1 v2 —— 公共充电（吉利能源平台）
/gep/v1/home/charge/getChargeStatus       /gep/v1/home/charge/startCharge
/gep/v1/home/charge/stopCharge            /gep/v1/charge/stopCharge
/gep/v1/home/charge/getChargeUser         /gep/v1/home/charge/getEquipmentOrders
/gep/v1/home/charge/getEquipmentVersions  /gep/v1/home/charge/getEquipmentShowResult
/gep/v1/home/charge/getMyEquipmentDetail  /gep/v1/home/charge/getMyEquipmentShares
/gep/v1/home/charge/equipmentCheck        /gep/v1/home/charge/equipmentOTA
/gep/v1/station/queryNearStations         /gep/v1/station/queryNearStation4Paging
/gep/v1/station/queryStationDetail        /gep/v1/station/queryStationConnectors
/gep/v1/station/queryStationInfoByScan    /gep/v1/station/lockdown
/gep/v1/order/queryLatestOrder            /gep/v1/order/queryOrderDetail
/gep/v1/order/queryChargingOrderData      /gep/v1/order/queryStartingOrderData
/gep/v1/order/queryUserLatestInProgressOrder
/gep/v1/veh/sendToCar                     /gep/v1/veh/querySendToCarVinInfo
/gep/v1/veh/syncUserCarInfo
/gep/v1/common/queryMqttConfigInfo        /gep/v1/app/getDevice4Mqtt
/gep/v1/common/queryAppInfo               /gep/v1/common/queryBannerList
/gep/v1/common/queryMiddleList            /gep/v1/common/queryResourceList
/gep/v1/coupon/queryAdvertisement
/gep/v2/common/getTokenByCode             /gep/v2/common/getUserInfoByToken
/gep/v2/common/getOssSign                 /gep/v2/common/getOssAccessUrl
/gep/v2/filter/queryList                  /gep/v2/home/charge/getMyEquipments

# /app/pcharger（公共桩） /app/hcharger（家充桩，14 条）
/app/pcharger/near/station/list      /app/pcharger/list
/app/pcharger/comb/search            /app/pcharger/comb/searchByService
/app/pcharger/connector/opinfo       /app/pcharger/filter/list
/app/pcharger/charge/status          /app/pcharger/order/query/status
/app/pcharger/order/close            /app/pcharger/lockdown
/app/pcharger/query/start/charge     /app/pcharger/query/stop/charge
/app/hcharger/startCharge            /app/hcharger/getChargingData
/app/hcharger/chargePreCheck         /app/hcharger/queryEquipStatus
/app/hcharger/getMyPilingsNew        /app/hcharger/getPlingsDetailNew
/app/hcharger/queryEquipmentVersion  /app/hcharger/queryEquipmentOTAResult
/app/hcharger/queryEquipmentVersionResult /app/hcharger/pilingsVersionUpdate
/app/hcharger/getMyChargeRecordByPage     /app/hcharger/queryLastRecord
/app/hcharger/shareList              /app/hcharger/selfExame
/app/hcharger/updateEquipStatus

# /ms-charge-manage（充电计划）
/ms-charge-manage/api/v1.0/charge/control
/ms-charge-manage/api/v1.0/charge/getChargingPlanNew
/ms-charge-manage/api/v1.0/charge/setTravelPlan
/ms-charge-manage/api/v2.0/charge/getTravelPlan
/ms-charge-manage/api/v2.0/charge/setTravelPlan

# /charge-server / haohan-charge（浩瀚家充）
/charge-server/charge_status/{vin}   /charge-server/charge_config/nextTravelTime
/charge-server/ecarx_charge_record/{vin} /charge-server/ecarx_charge_set/{vin}
/haohan-charge/autoCharge/autoCanCharge
/haohan-charge/charging/startCheckValidUnderLock
/haohan-charge/client/order/confirm/bill
/haohan-charge/map/station/parkinglock/bluetooth
/haohan-charge/plugCharger/integral/openAndClose
/haohan-charge/user/account/setting/openAndClose
/haohan-charge/V1.2/map/station/parkinglock/list
/haohan-charge/V1.2/map/station/parkinglock/scan
```

### 6.5 车辆共享 / OTA / 车辆信息

```
# /tsp-carsharing-platform（api-sign 表示需要签名）
/tsp-carsharing-platform/api-sign/v1/car-sharing-histories
/tsp-carsharing-platform/api-sign/v1/car-sharing-in-progress
/tsp-carsharing-platform/api-sign/v1/sub-car-sharing-reference
/tsp-carsharing-platform/api-sign/v1/sub-create-car-sharing
/tsp-carsharing-platform/api-sign/v1/vehicle-sharing-platform
/tsp-carsharing-platform/api-sign/v2/extend-car-sharing-time
/tsp-carsharing-platform/api-sign/v2/force-finish-car-sharing

# /ms-tsp-user-vehicle
/ms-tsp-user-vehicle/api/v1.0/vehicle-shares/owner/share-list
/ms-tsp-user-vehicle/api/v1.0/vehicle-shares/owner/share-count
/ms-tsp-user-vehicle/api/v1.0/vehicle-shares/share/accept-list
/ms-tsp-user-vehicle/api/v1.0/vehicle-shares/share/upload-base64

# /iov/api/v1（车联 IOV）
/iov/api/v1/car/list                /iov/api/v1/car/owner
/iov/api/v1/car/message/list        /iov/api/v1/car/message/del
/iov/api/v1/car/message/list/indexMessage
/iov/api/v1/car/message/messageCount
/iov/api/v1/car/share/add           /iov/api/v1/car/share/list
/iov/api/v1/car/share/cancel        /iov/api/v1/car/share/cancelCar
/iov/api/v1/car/share/beShareList   /iov/api/v1/car/share/updateStatus
/iov/api/v1/car/share/shareCount    /iov/api/v1/car/share/readShareCount
/iov/api/v1/ota/installation/command
/iov/api/v1/ota/installation/command/cancel
/iov/api/v1/ota/update/history
/iov/api/v1/ota/vehicle/status
/iov/api/v1/vhms/vehicle/battery/state

# /ms-ota-server
/ms-ota-server/api/v1.0/ota/check/app     /ms-ota-server/api/v1.0/ota/install
/ms-ota-server/api/v1.0/ota/install/cancel
/ms-ota-server/api/v1.0/ota/setting       /ms-ota-server/api/v1.0/ota/setting/query
/ms-ota-server/api/v1.0/ota/version/query

# 其他车辆服务
/ms-vehicle-defence/api/v1.0/fence/create|delete|enable|update|page    电子围栏
/ms-vehicle-trail/api/v1.0/journalLog/delete|onOff                     行程日志
/ms-vehicle-trail/api/v1.0/rank/getMileage                             里程排行
/ms-vehicle-core/api/v1.0/vehicle/set-nick-name                        车辆昵称
/ms-vehicle-account/api/v1.0/vehicle-detail                            车辆详情
/ms-vehicle-guard/api/v1.0/sentinel/getFileList                        哨兵模式
/ms-vehicle-extend/api/v1.0/car-audit-info/delete-audit-records
/ms-lbs-service/api/v2.0/sendToCar                                     发送目的地到车
/ms-mno-service/api/v1.0/ban/ma/flow/query                            流量/联网服务
/ms-mno-service/api/v1.0/ban/ma/flow/widgets
/push-platform/cache/message/{vin}
/v20/user/features/tsp/get
```

### 6.6 主业务 `/app/`（162 条，域名 `https://app-services.lynkco.com.cn/app/`——实证）

```
# 车辆展示
/app/car/3d/render/target      /app/car/listCarMedia
/app/car/getCarMedia/byColor   /app/car/listThreeDimensionalMedia
/app/car/accessories/display   /app/car/ui/config
/app/car/ui/release/v1         /app/car/vehicleFile
/app/car/afterSale/vehicleFile /app/car/userManual/useNewManual
/app/car/sim/cert/agreement    /app/car/sim/cert/h5/url
/app/car/sim/cert/record       /app/car/sim/cert/record/detail
/app/ecarx_ecu_ota/detail

# 社区 / 内容 / 探索
/app/explore/home-page/article          /app/explore/home-page/article/content
/app/explore/home-page/pagepull         /app/explore/home-page/tab/available
/app/explore/home-page/topic/content
/app/explore/home-page/config/banner/get
/app/explore/home-page/config/pccid/get
/app/explore/home-page/config/shortcut/get
/app/explore/home-page/config/topic/get
/app/explore/home-page/v2/article/type  /app/explore/home-page/v2/page/pull
/app/explore/home-page/v3/info          /app/explore/home-page/v3/list
/app/explore/home-page/v3/mode/get      /app/explore/home-page/v3/operation/info
/app/explore/home-page/v3/upgrade/get
/app/explore/partner/list               /app/explore/territory/coke/list
/app/explore/territory/user/status      /app/explore/point/dynamic/operation/agree

# 商城
/app/vmall/page               /app/vmall/pageV4/new
/app/vmall/point/page         /app/vmall/point/config/quickCarSelection
/app/vmall/userSubscribe      /app/vmall/assess/assessTab
/app/vmall/assess/pageAssessHome        /app/vmall/assess/pageAssessTab
/app/vmall/v3/item/wishOrder/create     /app/vmall/v3/item/wishOrder/delete
/app/vmall/v3/order/wishOrder/create
/app/vmall/v4/item/wishOrder/list       /app/vmall/v4/page/tab/all
/app/vmall/v4/page/tab/queryBySeriesCode
/app/product/list/page       /app/product/product/series

# 用户 / 会员 / 消息
/app/user/login              /app/user/relation/add
/app/user/relation/addFriend /app/user/relation/cancel
/app/user/relation/searchByMobile /app/user/relation/getConsultantInfo
/app/user/relation/sig       /app/user/card/hb/list
/app/user/home/page/xcx/decide
/app/member/service/memberInFo           /app/member/service/birthday/reminder
/app/member/v1/myMedal/detail            /app/member/v1/myMedal/share
/app/menu/list              /app/v2/menu/list
/app/v2/menu/countUserUnReadMessage
/app/mall/message/paging     /app/mall/message/all/paging
/app/mall/message/inbox/inboxs           /app/mall/message/remove
/app/mall/message/unread/count
/app/mall/v2/message/paging  /app/mall/v2/message/all/paging

# 配置 / 灰度 / 埋点
/app/setUp/all/count         /app/setUp/app/pages
/app/setUp/func/whiteList    /app/setUp/ui/gray
/app/setUp/pop/window        /app/setUp/pop/window/isToPop
/app/setUp/pop/window/report /app/setUp/user/identity
/app/setUp/realTimeMessage/getUserSetting
/app/setUp/realTimeMessage/setUserSetting
/app/setUp/check/car/owner   /app/setUp/delivery/content
/app/setUp/delivery/content/edit
/app/api/domain/whitelist/enableList    /app/api/userwhite/isHitQuery
/app/certification/switch    /app/contentTemplate/list
/app/banner/list             /app/middle/list
/app/home                    /app/home/search/param
/app/shortLink/link          /app/page/detail
/app/appshow/getshow         /app/im/roomNum
/app/privacy/add             /app/privacy/check
/app/privacy/del
/app/v1/oss/generateUrl      /app/v1/oss/security/token
/app/v1/app-appoint/service/time
/app/ws/register             /app/ws/notify    /app/ws/logout
/app/nearBy/v1/config/banner/get
/app/order/dealer/list       /app/order/dealer/list/v1
/app/svc/v1/appointment/getDealerAppointmentDataByDealerid
/app/territory/help/article/type
/app/activity/index/activityImagePage|activitySetAll|activityType
/app/activity/listPage       /app/activity/nearby/list/v1
/app/activity/operation/wantGo
/app/drafts/add|list|update
/app/sector/v1/questionnaire|detail|version/switch
/app/sector/v1/carOwner/questionnaire
/app/investigation/questionnaire/reminder
/app/my/questionnaire        /app/goodCommentGuide/isShow|report
/app/drivingEducation/list   /app/addcard
/app/getLatestOrder          /app/getLatestOrderInfo
/app/energy/expire           /app/mock/harmony/weex/route/map
```

### 6.7 主业务 `/api/`（123 条，域名同上）

```
# 商城交易
/api/front/orders/submit|confirms|cancelOrder|refundApply|assess|getAssess
/api/front/orders/createSpareOrder    /api/front/orders/deliveryGoodsFromBuyer
/api/front/orders/queryExpressInfo    /api/front/orders/queryShipFee
/api/front/orders/pointToMoney        /api/front/orders/getServeBookTimes
/api/front/carts/getCarts|changeCart|submits|batchDelete|vehicle/submit
/api/front/invoice/create|delete|update|updateDefault|paging
/api/front/stocks/findStockByItemIdAndRegion   /api/front/stocks/vehicle
/api/front/mall/submit                /api/front/mpay/onlinePays
/api/front/assess/pageAssess|pageAssessNew
/api/front/attachment/credentials|addAvatarForUnderIE10
/api/front/order/getDistrictTree
/api/frontCategories/findByName       /api/frontCategories/vehicle/children

# 商品
/api/items/detail|point|view|searchByParam
/api/items/skus/detail
/api/vehicle/skus/ByUser|check|withDetail|withOtherAttrs
/api/vehicle/supplier/getAllSupplier|spare

# 会员 / 积分
/api/member/app/getAppMemberDetail|getInformation|getPersonalCenter
/api/member/app/updateAppInfo|updateDeviceIds
/api/member/front/member/info|address/list|pagingPointFlowByCriteria
/api/member/front/app/address/create|update
/api/memberAdmin/findAllPointLevelConfig|getMemberTypePrivilegeNames
/api/point/front/event/trigger

# 订单透明化 / 试驾
/api/orderTransparency/list|detail|invoice/confirm|openCarJourney
/api/common/drive/getDealers|clientReservation|pagingMyDriveRecord
/api/common/drive/generatorCaptchaGraphical|sendSmsCaptchaGraphical|validateSmsCaptcha
/api/common/orders/getOrderDetail|getEquipOrderDetail|getOrderAftermarketDetail
/api/common/orders/getConfirmInfo|pagingAllOrder|getAssess

# 用户账号
/api/user/registerByMobile|registerByEmail|sendSms|emailCode
/api/user/forgotPasswordByMobile|forgotPasswordByEmail
/api/user/resetPassword|resetMobile|verifyMobile|verifyMobileByPassword
/api/user/generatorCaptcha
/api/app/queryVersion            /api/resource/v1/h5/version
/api/sdk/channel_tool/url        /api/investigation/addPaper
/api/icep2CAPP/GetCars/{vin}
```

### 6.8 用户中心微服务（`/ms-user-*`、`/csp-center` 等）

```
/ms-user-auth/api/v1.0/auth/scanLogin
/ms-user-auth/api/v1.0/auth/cloud/temp/code
/ms-user-auth/api/v1.0/code/plantext
/ms-user-auth/api/v1.0/account/affection|affection/unbind
/ms-user-auth/api/v1.0/account/baidu/openid
/ms-user-auth/api/v1.0/csp/user|csp/relation|csp/resetPassword
/ms-user-auth/api/v1.0/csp/verification/mobilePhone/cspmobile
/ms-user-manager/api/v1.0/user/get/user/info
/ms-midground-user/api/v1.0/user/auth/get/token
/ms-midground-user/api/v1.0/user/auth/logout
/csp-center/csp/user                  /csp-center/csp/user/vehicle
/csp-center/csp/verification/mobilePhone
/csp-center/platform/csp/user         /csp-center/platform/csp/resetPassword
/csp-center/platform/relation
/account-center/account/affection|affectionInfo
/account-center/affection/unbind
/account/exunion/bindadd|bindchange|binddel
/device-platform/dealers              /device-platform/user/dealer
/device-platform/user/session/update  /device-platform/user/vehicle/secure
/device-platform/ecarx_device/device/{deviceId}/config/secure
/user-service/device/code             /user/session/update
/ms-app-online-center/api/v2.0/app/hb
/ms-app-message-center/api/v1.0/car/message/list/indexMessage
/ms-app-message-center/api/v1.0/car/message/del
/file-service/api/v5/file/path/apply
/privacy/add|check                    /privacy/v2/add|loginCheck
/privacy/v2/ota/car/config            /privacy/v2/ota/clause
/identify/captcha|slider|validity|verification|verificationCode
/config/district                      /config/third/getDkEntry
/message/countUnread|read|getMessageByTheme|queryMessageListByTheme
/workOrder/radar|radar/bluetooth|radar/guide|radar/key
/personaltts/del|edit|read
/nearby/around|data/create|data/delete
/ms-ai-cloud/api/v1.0/material/query|menu/list|trough/charge
/ms-app-bff/api/1.0/permissions
```

### 6.9 第三方 SDK 接口（**非领克自有**，注意甄别）

```
# 百度账号 / 安全 SDK（bduss、sapi、passport 均为百度特征；libbaiduprotect_sec_jni_co.so 佐证）
/v3/login/api/auth           /v3/login/api/login
/v3/login/api/ability        /v3/login/api/authopenbduss
/v3/login/appuc2passlogin    /v3/login/onekeylogin
/v3/login/main/qrbdusslogin
/v3/api/cert/status          /v3/api/device/app
/v3/api/device/getonlineapp  /v3/api/login/historylist
/v3/api/login/sharev3app     /v3/api/safe/certscore
/v3/api/user/logout          /v3/api/util/vrsmsguide
/v3/iasdkauth                /v3/ucenter/contacts/get|upload
/v3/security/sapi/appFaceCheck|faceCheck|faceLoginStatus
/v3/security/faceloginswitchresult
/v2/sapi/login               /v2/sapi/getdpass
/v2/sapi/qrlogin             /v2/sapi/bdussexchangeaccesstoken
/v2/sapi/center/filluname    /v2/sapi/center/getuinfo
/v2/api/bdusslogin           /v2/api/getqrcode   /v2/api/qrcode
/passport/login|getpass|grantweb
/uaa/mobileCodeLogin         /uaa/obtainToken
/v6/authwidget|changeAccount|child-verify|faceLoginRegular
/v6/invoiceManage|safetyInspection|secondcard|shippingAddress
/v4/appeal                   /authwidget/u
/oauth/2.0/authorize         /oauth2/authorization|authorization/resp|refresh_token

# 七鱼客服（webapi）
/webapi/sdk/setting                    /webapi/sdk/user/message/history
/webapi/user/da/config                 /webapi/user/v2/create.action
/webapi/user/accesshistory.action      /webapi/user/getPreSessionInfo
/webapi/user/company/check/status.action
/webapi/user/video/protocol/check.action
/webapi/user/getLeaveCustomfield
/webapi/openplatform/pre/inquiry/form/get
/webapi/emoji/emojiPackage/map|user/get

# 高德 / 地图 / 安全
/map/direction|geocoder|place/search|routeplan|styles
/place/around|detail|route|text        /direction/*
/v1/geocoding/geocoder
/v3/geocode/regeo                      /v3/place/detail
/security2/v2/weather/index|observe|city_code/geo_location
/weather/weatherInfo
/v1/security/captcha/sendSms|validate  /v1/security/config
/v1/security/geeTestV4/validate        （极验 GEETest v4）
/anti/postZdata                        /anti/updateZdata
/httpdns/v2/d                          /amdc/*
```

### 6.10 H5 / 页面路由（非 API，定位入口用）

```
/hvMall/*            49 条  商城 H5 路由：/hvMall/home /hvMall/cart /hvMall/order/list ...
/GalaxyCarControl/*  32 条  车控页：carInfoAct carListAct carsStatusActNew carKeyManagerAct
                            carJourneyLogAct carFragrance carSeatMode carRefrigeratorAct
                            electronicFence carShareAct car3DModelConfigAct carBatteryInfoAct
/recharge/*          28 条  充电页路由：/recharge/index /recharge/privateRecharge ...
/pages/*             21 条  Weex 页面
/main/* /page/* /collections/* /profile/* /native/* /weex/*
```

---

## 7. 鉴权与安全机制

### 7.1 OAuth2 流程

```
/auth/oauth2/v4/authorize      授权入口
/auth/oauth2/v4/auth-code      换取 code
/auth/oauth2/v3/access-code    换取 access token
/auth/oauth2/access-code       （旧版）
/auth/login/refresh            token 续期
/auth/login/logout  /auth/logout
```
SSO 页面：`https://sso.lynkco.com/customer/login?client_id=<client_id>`
（`client_id` 为运行时下发，静态扫描未拿到具体值——dex 中该字符串后紧跟的是独立常量）

### 7.2 双向 TLS（mTLS）—— 最大障碍

`assets/` 下 **40 个加密证书**（`.pem.enc`，需运行时解密）：

```
geely_prod_cn_1..5.pem.enc    geely_prod_eu_1..5.pem.enc
geely_qa_cn_1..5.pem.enc      geely_qa_eu_1..5.pem.enc
lotus_prod_cn_1..5.pem.enc    lotus_prod_eu_1..5.pem.enc
lotus_qa_cn_1..5.pem.enc      lotus_qa_eu_1..5.pem.enc
```

配套：
- 网关 `https://tls-api.xchanger.cn`（`gen1MutualAuthPrefix`）、`https://g-apis.xchanger.cn`（CN 双向）
- `assets/grs_sp.bks`、`hmsrootcas.bks`、`hmsincas.bks`、`updatesdkcas.bks`（BKS 信任库）
- `assets/keystore_unicorn`、`keystore_unicorn2`
- `libecc256.so`、`libwhite-box.so`、`libHttpSecretKey.so`、`libEncryptorP.so`、`libkwsdataenc.so`

**结论：车控链路做了证书绑定 + 双向认证，常规 HTTPS 中间人抓包（Charles/mitmproxy）会被拦截。**

### 7.3 签名

- `/tsp-carsharing-platform/**` 路径中段为 `api-sign`，明确要求请求签名
- `/api/v1/protocol/signature/status` —— 协议签名状态
- 签名算法大概率在 `libHttpSecretKey.so` / `libEncryptorP.so` / `libwhite-box.so`（白盒加密）中

### 7.4 明文凭证（静态可提取）

| 项 | 值 | 位置 |
|---|---|---|
| 埋点 token | `schemaLimited-F5lDnOPq` | `ubpdata.geely.com/sa?project=lynkcoapp&token=...` |
| 硬编码 bearer | `f99414d5-9e4d-40a1-b3fe-2f985cfba790` | dex，位于 `beanToMap` 相关逻辑附近（偏移 ~82600054） |
| OAuth gid | `gid50e31eb1fa822b9` | `/auth/oauth2/auth_token/gid50e31eb1fa822b9` |

Manifest 中的 SDK key 占位名（值在构建期注入，不在 dex 明文）：
`UMENG_APPKEY`、`JPUSH_APPKEY`、`XIAOMI_APPID/APPKEY`、`OPPO_APPID/APPKEY/APPSECRET`、
`com.amap.api.v2.apikey`、`com.vivo.push.api_key`、`com.huawei.hms.client.appid`、
`tencentqq_appId_release`（`appid=100136931`）、`appkey_avscan`、`seckey_avscan`。

---

## 8. Native 库与证书

`lib/arm64-v8a`（74 个 so）。逆向优先级：

| 类别 | so |
|---|---|
| **加密/签名/白盒** | `libEncryptorP.so`、`libHttpSecretKey.so`、`libwhite-box.so`、`libkwsdataenc.so`、`libecc256.so`、`libowpqc.so`、`libComUtil.so` |
| 数字钥匙 | `libglble.so`、`libiwallca.so`（iWall 白盒）、`libbaiduprotect_sec_jni_co.so` |
| 应用框架 | `libunity.so`、`libil2cpp.so`（Unity 3D 车模）、`libweexcore.so`、`libweexjsb.so`、`libweexjss.so`、`libweexjst.so`、`libjsc.so` |
| 存储/通信 | `libmmkv.so`、`libssl.so`、`libcrypto.so`、`libtnet-3.1.14.so`、`libImSDK.so` |
| 崩溃/监控 | `libBugly.so`、`libkiwi_dumper.so`、`libkiwicrash.so`、`libapminsighta/b.so`、`libumeng-spy.so`、`libsls_producer.so`、`libvolc_log.so` |
| 音视频/监控 | `libliteavsdk.so`、`libijkplayer.so`、`libijkffmpeg.so`、`libRTSPClient.so`、`libPlayCtrl.so`、`libHIK_NPCClient.so`、`libNPClient.so`（海康） |
| 安全键盘 | `libwbsafeedit*.so`（bins 下另有 x86 版） |

**未见加固壳特征 so**（无 `libjiagu* / libshell* / libSecShell* / libDexHelper*`）。

---

## 9. 下一步逆向建议

按投入产出比排序：

1. **修复 DEX 结构，让 jadx 能跑起来**
   用尾部疑似 map_list 的 `string_id_item size = 0x7318 (29,464)` 回填 header `0x38`，
   同步校验 `map_off@0x34`。修好后可用 jadx-gui 全文检索、看调用链。
   备选：装 JDK + `apktool d -r`（只解资源不反编译 dex）先拿 resources。

2. **拿运行时 DEX（收益最大，需 root）**
   ```
   adb shell ps -A | grep lynkco     # 记 pid
   adb shell cat /proc/<pid>/maps | grep -E "dex|vdex|odex"
   # 无 root 时：先 adb shell run-as（非 debuggable 会失败）
   # 有 root：dd if=/proc/<pid>/mem bs=1 skip=$((0xSTART)) count=$((SIZE)) of=/sdcard/dump.dex
   # 再从 dump 中按 "dex\n035\0" magic 切分
   ```

3. **绕过证书绑定**
   `assets/*.pem.enc` 的解密 key 大概率在 `libEncryptorP.so` / `libwhite-box.so`。
   另一条路：Frida hook `SSLContext.init` / `TrustManagerImpl` / OkHttp `CertificatePinner`，
   配合 `objection` 的 `android sslpinning disable`。

4. **Hook 车控下发链路**
   Frida hook OkHttp `RealCall` 或 `Interceptor`，直接打印完整 request/response，
   比静态猜路径可靠得多。重点 hook 包：
   `com.lynkco.vehicle.*`、`com.geely.snc.digitalkey.*`、`com.ecarx.*`。

5. **确认路径→域名映射**
   当前 `/app/`、`/auth/`、`/api/` → `app-services.lynkco.com.cn` 已实证；
   `/gep/`、`/ms-*`、`/remote-control/`、`/geelyTCAccess/`、`/iov/`、`/tsp-*`
   归属 xchanger 系网关仍属**推断**，需抓包或 hook 确认。

---

## 10. 产物文件清单

```
linkco/
├─ REVERSE_NOTES.md                本文档
├─ apk/
│  ├─ lynkco-4.2.3.apk             原始 APK（272 MB）
│  ├─ classes.dex                  提取的 dex（127 MB）
│  ├─ AndroidManifest.xml          binary XML
│  └─ assets/
│     ├─ host.txt                 ★ 多区域/多品牌网关矩阵
│     └─ conf/AppEnvConf.json     ★ 6 套环境基址
├─ out/
│  ├─ urls_raw.txt                926 条 URL + 域名
│  ├─ paths_all.txt               3,877 条路径（含类描述符噪声）
│  ├─ api_grouped.txt             1,246 条过滤后接口，按 242 个服务前缀分组
│  └─ api_core.txt                625 条车联/账号/微服务接口
└─ tools/
   ├─ scan_dex.ps1                URL/域名扫描
   ├─ scan_paths.ps1              路径常量扫描
   ├─ dex_strings.ps1             DEX string_ids 解析（本样本因 header 异常失效，保留备用）
   ├─ group.ps1                   按前缀分组 + 噪声过滤
   └─ ctx.ps1                     关键字上下文搜索
```

---

## 免责说明

本文档基于对设备上已安装 App 的静态分析，仅用于个人学习与安全研究。
文中接口均对应真实车辆控制能力，**请勿在非自有账号/车辆上调用**，
亦勿用于绕过认证、批量爬取或任何侵害他人权益的行为。
