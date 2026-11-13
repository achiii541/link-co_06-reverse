# 领克 App 车控（Vehicle Control）接口清单

> 样本：`base.apk.1`（微信收到的旧版领克 App，242,024,258 字节 / 231 MB）
> 原始路径：`D:\workTemp\wechat\xwechat_files\wxid_wk3u7h3ez3ag21_6f1e\msg\file\2026-10\base.apk.1`
> 分析日期：2026-10-30（第一轮静态扫描）／2026-10-30 第二轮：加载 REA 逆向专家团深挖
> 方法：**纯静态分析**（APK = ZIP，直接解压取 `classes.dex`，字符串池暴力提取）
> 环境限制：无 Java / 无 apktool / 无 7z，全部用 PowerShell(.NET ZipFile) + Node.js + Python 3.14 完成
> 未做：运行时 dump、Frida hook、抓包
>
> **第二轮主要增量见 §13**：TSP 域名构造规则（E0）、车控接口完整 URL 还原（E1）、
> DEX 真实 `map_list` 解码（新发现）、MQTT 用途降级、加固归属修正。

---

## 0. 目录

1. [样本与结构](#1-样本与结构)
2. [分析方法（可复现）](#2-分析方法可复现)
3. [结论摘要](#3-结论摘要)
4. [车联网主网关 IoV](#4-车联网主网关-iov)
5. [车控 SDK：ECARX（亿咖通）](#5-车控-sdkecarx亿咖通)
6. [远程控车 REST 接口](#6-远程控车-rest-接口)
7. [数字钥匙 DK / ICCE / CCC / NFC](#7-数字钥匙-dk--icce--ccc--nfc)
8. [充电与能源 GEP（含 MQTT 推送通道）](#8-充电与能源-gep含-mqtt-推送通道)
9. [车辆档案与车控 UI 配置](#9-车辆档案与车控-ui-配置)
10. [车控指令常量表](#10-车控指令常量表)
11. [登录与鉴权（调车控接口的前提）](#11-登录与鉴权调车控接口的前提)
12. [防护机制：为什么抓不到明文](#12-防护机制为什么抓不到明文)
13. [REA 第二轮取证：E0 实证与结论纠正](#13-rea-第二轮取证e0-实证与结论纠正)
14. [下一步建议](#14-下一步建议)
15. [产物文件](#15-产物文件)

---

## 1. 样本与结构

| 项 | 值 |
|---|---|
| APK 大小 | 242,024,258 字节 |
| ZIP 条目数 | 12,468 |
| `classes.dex` | 125,310,560 字节（**单 dex**，无 classes2/3…） |
| `resources.arsc` | 7,650,140 字节 |
| ABI | 仅 `arm64-v8a` |
| 提取出的字符串常量 | 约 580,781 个（长度 ≥5 的可打印 ASCII 串） |
| 命中的域名(host) | 467 个 |

主要 native 库（与车控/通信相关）：
`libImSDK.so`、`libjsc.so`、`libunity.so`、`libil2cpp.so`、`libkwsdataenc.so`（数据加密）、
`libcrypto.so` / `libssl.so`、`libwhite-box.so`（白盒加密）、`libmmkv.so`。

---

## 2. 分析方法（可复现）

因无 Java/apktool，用以下方式直接从 dex 字符串池取数据：

```powershell
# 1) 列出 APK 内条目（APK 本质是 zip）
Add-Type -AssemblyName System.IO.Compression.FileSystem
$z = [System.IO.Compression.ZipFile]::OpenRead('<apk路径>')
$z.Entries | Where-Object { $_.FullName -notmatch '^res/' } | Sort-Object Length -Descending

# 2) 抽取 classes.dex + 关键 JS
[System.IO.Compression.ZipFileExtensions]::ExtractToFile($e, $dest, $true)
```

```javascript
// 3) Node 侧：暴力提取可打印 ASCII 串，再按正则过滤
const s = fs.readFileSync('classes.dex').toString('latin1');
const re = /[\x21-\x7e]{5,}/g;   // 字符串池中的常量

/^https?:\/\/[A-Za-z0-9._\-\/%]+/g        // 域名与 URL
/^\/[a-zA-Z0-9_\-\.\{\}]+(\/...)+$/       // REST 路径（Retrofit 注解值）
/Lcom\/ecarx\/open\/[A-Za-z0-9_\$\/\.]+;/ // 类名
```

**判断依据**：Retrofit 的 `@GET/@POST` 注解值在 dex 中以字符串常量形式存在，
因此所有 `^/[a-z0-9-]+/...$` 形态的小写多段路径即为接口路径；
base URL 则来自 `BASE_URL` / `*_BASE_URL` 系列常量指向的字符串。

---

## 3. 结论摘要

车控能力分散在 **5 套体系** 中，不是一个统一网关：

| 体系 | 用途 | 基址 |
|---|---|---|
| **IoV** | 车辆列表、车主、车况、OTA、车辆共享 | `https://iov-service.lynkco.com` |
| **ECARX SDK** | 车况实体、车控请求对象（本地 SDK） | 走 IoV / TSP |
| **Remote Control** | 远程控车指令下发（锁/窗/空调/寻车…） | 走 TSP（`/remote-control/*`） |
| **USP / DK-PKI** | 数字钥匙、蓝牙钥匙、NFC、车辆能力 | `https://usps-app.geely.com/` |
| **GEP** | 充电/能源 + MQTT（充电状态 / OTA 推送） | `https://api-recharge.geely.com` |

另有 **BLE 近场控车**（`com/ecarx/fastble/*`、`BleCommandType`）。

---

## 4. 车联网主网关 IoV

| 环境 | Base URL |
|---|---|
| 生产 | `https://iov-service.lynkco.com` |
| UAT | `https://iov-service-uat.lynkco-test.com` |

```
/iov/api/v1/car/list                  车辆列表
/iov/api/v1/car/owner                 车主/绑定关系
/iov/api/v1/car/message/list          车辆消息列表
/iov/api/v1/car/message/del           删除车辆消息
/iov/api/v1/car/share/add             车辆共享-新增
/iov/api/v1/car/share/list            车辆共享-列表
/iov/api/v1/car/share/cancel          取消共享
/iov/api/v1/car/share/cancelCar       取消某车的共享
/iov/api/v1/car/share/shareCount      共享数量
/iov/api/v1/ota/vehicle/status        OTA 车辆状态
/iov/api/v1/ota/update/history        OTA 升级历史
```

相关实现类：`com/ecarx/open/http/base/NetWorkApi`、`com/ecarx/open/http/base/NetworkConfig`（`NetworkConfig$Builder`）。

---

## 5. 车控 SDK：ECARX（亿咖通）

车控的核心代码在 `com.ecarx.open.http.*`（共 456 个类）。

### 5.1 车况/状态实体（`com/ecarx/open/http/entity/`）

这些就是「车控信息」的数据模型，字段可从类名推断：

```
BasicVehicleStatus           基础车况（含 PositionEntity 位置）
NEVVehicleStatus             新能源车况（含 PositionEntity）
ElectricVehicleStatus        电量/充电状态
ClimateStatus                空调状态
MaintenanceStatus            保养状态（含 MainBatteryStatus 蓄电池）
Diagnostic / Dtc / Diagnostic$DtcsEntity    故障诊断码
DrivingBehaviourStatus / DrivingSafetyStatus / DrivingBehavior   驾驶行为
AdditionalVehicleStatus      附加车况
GeoFenceData                 电子围栏
JourneyLog / JourneyLog$Trackpoint / $Waypoint   行程日志
AirIndexData / AirIndexData$Indexes   车内空气质量
ChargingStateBean / ChargingRecordBean / ChargingResultBean / ChargingSetBean
LastSetChargeBean / NextTravelTimeBean / ChargingBody / ChargingBodyUtils
FOtaUpdateStatus / OtaNotifyEntity     OTA 状态
FlowInfo / FlowBasicInfo / FlowIncreaseInfo  流量
Notification / ObserveData / Pagination / Dealer
Capability / CapabilityParams / Configuration / AuthorizationStatus
```

### 5.2 车控请求类

```
com/ecarx/open/http/control/IControlRequest
com/ecarx/open/http/control/request/IceBoxControlRequestImpl        车载冰箱
com/ecarx/open/http/control/request/IntelliRearSeatsRequestImpl     智能后排座椅
com/ecarx/open/http/control/request/ParkingChargeRequest            停车充电
com/ecarx/open/http/control/request/RluFrontTrunkRequestImpl        前备箱
com/ecarx/open/http/control/request/VehiclePositionRequestImpl      车辆位置

com/ecarx/open/http/request/SendToCarRequest          发送到车（目的地）
com/ecarx/open/http/request/SendToCar                 (同上，简写)
com/ecarx/open/http/request/CMASendToCarRequest
com/ecarx/open/http/request/CMASendToCarGDPRRequest
com/ecarx/open/http/response/SendToCarResponse

com/ecarx/open/unify/entity/request/IovVehicleControlRequest   ★ 统一车控请求实体
com/ecarx/open/ccc/TspEdgeCCCService                          CCC 数字钥匙服务
com/ecarx/open/ccc/entity/status/{KeyInfoBean,QueryKeyListBean,PairingPassword,KeyUsingLogBean,UsingLogBean}
```

### 5.3 领克侧车控封装

```
com/lynkco/vehicle/usp/http/control/UspIContributeProxy
com/lynkco/vehicle/usp/http/control/UspLynkCoContributeProxy(Impl)
com/lynkco/vehicle/usp/http/control/tsp/TspControlTool
com/lynkco/vehicle/usp/http/control/tsp/RemoteControlData
com/lynkco/vehicle/usp/http/request/UspSendToCarReq (+ $PoiInfo)
com/lynkco/vehicle/usp/http/request/UspVehicleControlFailedData
com/lynkco/vehicle/usp/center/tsp/TspRealControlServiceImpl
com/lynkco/vehicle/usp/network/config/NetWorkConfigKt
com/lynkco/vehicle/carcordova/uc/api/ITspNetWorkApi
com/lynkco/vehicle/carcordova/uc/IRemoteControl
com/lynkco/vehicle/common/cons/VehicleControlId          ★ 车控指令 ID 常量类
com/lynkco/vehicle/common/database/response/RemoteControlRequest$ServiceId   ★ 服务 ID 枚举
com/lynkco/vehicle/common/database/response/ServiceParameter$PARAMETER_KEY
com/lynkco/vehicle/common/database/response/ServiceParameter$PARAMETER_VALUE
com/lynkco/vehicle/common/database/response/EasyRemoteControl
com/lynkco/vehicle/common/database/entity/VehicleStatusResponse
com/lynkco/vehicle/common/database/entity/VehicleStatusEntitySet
com/lynkco/vehicle/activity/vehicle/VehicleControlActivity
com/lynkco/vehicle/event/eventbus/A3VehicleControlEvent
com/lynkco/vehicle/util/RemoteControlResponses
```

---

## 6. 远程控车 REST 接口

```
/remote-control/ihu/jou/switch                     ihu=车机, jou=行程
/remote-control/ihu/jou/switch/sendCommand         ★ 指令下发
/remote-control/ihu/jou/delete
/remote-control/schedule/{vin}                     预约/定时控车
/geelyTCAccess/tcservices/ihu/send/to/car          吉利 TC 通道，下发指令到车
/control/HeartbeatService                          车控心跳
```

> 说明：以上路径未与 base URL 在同一字符串中共现。
> 第一轮推断基址为 `https://iov-service.lynkco.com`，
> **该推断已在 §13.2 降级修正**——更可能是 ECARX TSP 网关 `https://api.xchanger.cn`。
> 仍需运行时 hook 最终确认。

---

## 7. 数字钥匙 DK / ICCE / CCC / NFC

```
/dk-pki/api/v1/cert/car                     车辆证书
/dk-pki/api/v1/cert/client                  客户端证书
/tsp-dk-icce/api/v1/icce/check              ICCE 车钥匙-校验
/tsp-dk-icce/api/v1/icce/status             ICCE 状态
/tsp-ccc-nfc/api/v1/queryKeyList            CCC NFC 钥匙列表
/tsp-ccc-nfc/api/v1/unpairKey               解绑钥匙
/tsp-ccc-nfc/api/v1/terminationKey          终止钥匙
/tsp-dk-nfc/api/v2/hw/applet/auth           华为钱包-小程序鉴权
/tsp-dk-nfc/api/v2/hw/pass/create           华为钱包-创建卡券
/usp/internet/certificate/create            USP 证书创建
/usp/internet/certificate/query
/usp/internet/certificate/update
/api/v1/usp/vehicle-ability/query           车辆能力查询（能控哪些功能）
/api/v1/cert/delete
/dk-pki/api/v1/... 相关域名: dk.xchanger.cn / uat-dk.xchanger.cn / fat-dk.xchanger.cn
```

USP 网关：

| 环境 | Base URL |
|---|---|
| 生产 | `https://usps-app.geely.com/` |
| 测试 | `https://usp-test.geely-test.com/` |
| 开发 | `https://usp-dev.geely-test.com/` |
| SIT | `https://usp-app-sits.geely-test.com` |

BLE 近场控车：`com/ecarx/fastble/**`（约 100 个类）、`BleCommandType` 枚举、
`base/bluetooth/dk/bean/payload/Request/VehicleControlPayload`、
`com/geely/eventservicelib/request/ble/VehicleControl`（`$DKRcvSync`、`$DKSendControl`、`$DKSendRpa` …）。

---

## 8. 充电与能源 GEP（含 MQTT 推送通道）

| 环境 | Base URL |
|---|---|
| 生产 | `https://api-recharge.geely.com` |
| UAT | `https://gw-recharge-uat.geely-test.com` |
| SIT | `https://gw-recharge-sit.geely-test.com` |
| H5 | `https://h5-recharge.geely.com` |

```
# —— 车控相关 ——
/gep/v1/veh/sendToCar                    发送到车
/gep/v1/veh/querySendToCarVinInfo
/gep/v1/veh/syncUserCarInfo              同步用户-车辆信息
/gep/v1/common/queryMqttConfigInfo       MQTT 连接配置
/gep/v1/app/getDevice4Mqtt               MQTT 设备注册
/gep/v1/common/queryAppInfo
/gep/v2/common/getTokenByCode
/gep/v2/common/getUserInfoByToken
/gep/v2/common/getOssSign / getOssAccessUrl

# —— 家充 ——
/gep/v1/home/charge/startCharge
/gep/v1/home/charge/stopCharge
/gep/v1/home/charge/getChargeStatus
/gep/v1/home/charge/getChargeUser
/gep/v1/home/charge/equipmentCheck
/gep/v1/home/charge/equipmentOTA
/gep/v1/home/charge/getMyEquipments
/gep/v1/home/charge/getMyEquipmentDetail
/gep/v1/home/charge/getMyEquipmentShares
/gep/v1/home/charge/getEquipmentOrders
/gep/v1/home/charge/getEquipmentVersions
/gep/v1/home/charge/getEquipmentShowResult

# —— 公充站点 ——
/gep/v1/station/queryNearStations
/gep/v1/station/queryNearStation4Paging
/gep/v1/station/queryStationDetail
/gep/v1/station/queryStationInfoByScan
/gep/v1/station/queryStationConnectors
/gep/v1/station/lockdown

# —— 订单 ——
/gep/v1/order/queryLatestOrder
/gep/v1/order/queryOrderDetail
/gep/v1/order/queryChargingOrderData
/gep/v1/order/queryStartingOrderData
/gep/v1/order/queryUserLatestInProgressOrder
/gep/v1/charge/stopCharge
/gep/v1/coupon/queryAdvertisement
/gep/v1/common/queryBannerList / queryMiddleList
/gep/v2/filter/queryList
```

第三方能源网关（浩瀚 haohanpower）：
`gateway{,-pre,-prod,-release}.haohanpower.tech`、
`galaxy-gateway-*.haohanpower.tech`、`hh-wd-*.haohanpower.tech`、
`mini-energy-map-*.haohanpower.tech`、`haohan-socket-*.haohanpower.tech`（WebSocket）。

---

## 9. 车辆档案与车控 UI 配置

网关：`https://app-services.lynkco.com.cn`（另有 `https://app-services.lynkco.com.cn/app/`）

```
/app/car/vehicleFile               车辆档案
/app/car/afterSale/vehicleFile     售后车辆档案
/app/car/ui/config                 ★ 车控页面 UI 配置
/app/car/ui/release/v1             UI 配置发布
/app/car/3d/render/target          3D 车模渲染
/app/car/listCarMedia              车型素材
/app/car/getCarMedia/byColor
/app/car/accessories/display
/app/car/sim/cert/agreement        SIM/证书
/app/car/sim/cert/h5/url
/app/car/sim/cert/record
/app/car/sim/cert/record/detail
/app/car/userManual/useNewManual   电子手册
/app/setUp/check/car/owner         车主校验
/app/setUp/pop/window              弹窗
/app/ecarx_ecu_ota/detail          ECU OTA 详情
/api/v1/carAdapter/getDeviceInfo
```

其它车辆相关：
```
/api/icep2CAPP/GetCars/{vin}
/csp-center/csp/user/vehicle
/app/hcharger/{chargePreCheck,getChargingData,getMyPilingsNew,getPlingsDetailNew,
               queryEquipStatus,queryLastRecord,selfExame,shareList,startCharge,updateEquipStatus}
/app/pcharger/{list,lockdown,near/station/list,comb/search,connector/opinfo,
               charge/status,order/close,order/query/status,
               query/start/charge,query/stop/charge,filter/list}
```

---

## 10. 车控指令常量表

从 dex 常量池提取的 `ACTION_REMOTECONTROL*` / 状态枚举，可直接对应车控功能：

```
ACTION_REMOTECONTROLLOCK         远程上锁/解锁
ACTION_REMOTECONTROLWindows      车窗
ACTION_REMOTECONTROLTrunk        后备箱
ACTION_REMOTECONTROLENGINE       发动机（远程启动）
ACTION_REMOTECONTROLLIGHTHONK    闪灯 + 鸣笛
ACTION_REMOTECONTROLAIR          空调开
ACTION_REMOTECONTROLAIRSTOP      空调关
ACTION_REMOTECONTROLCHARGING     充电控制
ACTION_REMOTECONTROLKEY          钥匙
ACTION_REMOTESeatPreheating      座椅预热
ACTION_FINDCAR                   寻车
ACTION_OPENDOOR   / ACTION_CLOSEDOOR
ACTION_OPENWINDOWS / ACTION_CLOSEWINDOWS
ACTION_BLE_lockNFCCard / ACTION_BLE_unlockNFCCard   BLE NFC 卡
ACTION_GOTOCHARGE / ACTION_GOTOCHARGE2 / ACTION_GO_TO_CHARGE3 / ACTION_GOTOCHARGE09
WHISTLEANDFLASHLIGHT             鸣笛闪灯
```

状态枚举（车况字段取值）：
```
T_LOCK_IS_OPEN / T_LOCK_IS_CLOSE
T_WINDOW_IS_OPEN / T_WINDOW_IS_CLOSE
T_DORMER_WINDOWS_IS_OPEN / IS_CLOSE      天窗
T_TRUNK_IS_OPEN / T_TRUNK_IS_CLOSE
T_ENGINE_IS_ON / T_ENGINE_IS_OFF         发动机
T_AIRCONDITIONING_IS_ON / IS_OFF         空调
T_NORMAL_CHARGE_OPEND / CLOSED           慢充
T_FLASH_CHARGE_OPEND / CLOSED            快充
ALLWINDOWS_CLOSED / WINDOW_ALL_OPEN / WINDOW_VENT / WINDOW_UP / WINDOW_DOWN
WINDOW_OPEN_FAILED / WINDOW_CLOSE_FAILED / VENTILATION_FAILED
TYPE_SEAT_HEAT / TYPE_SEAT_VENTILATION / TYPE_FLASH_AUTO / TYPE_LIGHT
UNLOCK / UNLOCKED / UNLOCK_FAIL / UNLOCK_TYPE / UNLOCK_DISTANCE
VEHICLE_TRIGGERED_LOCK / VEHICLE_TRIGGERED_UNLOCK
```

BLE 相关：`BleCommandType`、`BLE_CAR_KEY_EVENT_NOTIFY`、`BLE_TRUNK_OPERATE_OPEN`、`BLE_CHARGE_VERSION`。

---

## 11. 登录与鉴权（调车控接口的前提）

- SSO：`https://sso.lynkco.com`
- 主 API：`https://apic.lynkco.com`
- 测试：`https://lynkco-app-uat.test.geely.com`、`https://lynkco-app-tra.test.geely.com`

```
/auth/login/login
/auth/login/logout
/auth/login/refresh
/auth/login/sendSms
/auth/login/mobileCodeLogin
/auth/login/onekey/mobileLogin     一键登录
/auth/login/thirdparty/login
/auth/login/verifycode/image       图形验证码
/auth/logout
/auth/register/sendSms
/auth/thirdparty/bind/status
/auth/user/onekey/changeMobile
/auth/user/password/sendSms
/api/v1/user/login | logout | verify
/api/v1/access_token/{token}
/api/v1/verification/{mobile}
/login/auth-token
/privacy/v2/loginCheck
```

---

## 12. 防护机制：为什么抓不到明文

1. **证书锁定（Certificate Pinning）**
   `assets/` 下内置 40 个加密证书，按 **品牌 × 环境 × 地区** 拆分：
   ```
   assets/geely_prod_cn_{1..5}.pem.enc
   assets/geely_prod_eu_{1..5}.pem.enc
   assets/geely_qa_cn_{1..5}.pem.enc
   assets/geely_qa_eu_{1..5}.pem.enc
   assets/lotus_prod_cn_{1..5}.pem.enc
   assets/lotus_prod_eu_{1..5}.pem.enc
   assets/lotus_qa_cn_{1..5}.pem.enc
   assets/lotus_qa_eu_{1..5}.pem.enc
   ```
   证书本身是 `.enc` 加密的，运行时才解密 → 常规 Charles/mitmproxy 会被 pin 掉。

2. **白盒加密**
   `assets/white_box_ex/{ex_encrypt.key,ex_decrypt.key}`、
   `assets/privacy_white_box_ex/*`、`libwhite-box.so`。

3. **Native 层签名/加密**
   `libkwsdataenc.so`、`libcrypto.so`、`libssl.so`；
   `com/ecarx/open/http/JNIUtils` 说明部分参数在 JNI 层处理。

4. **加固**
   `libKwProtectSDK.so`（梆梆/几维安全类壳）、`libiwallca.so`。

**可行方案**：
- Frida hook `okhttp3.CertificatePinner` / `TrustManagerImpl` 绕过 pin；
- hook `com.ecarx.open.http.base.NetWorkApi` 或 OkHttp `RealCall` / 自定义 Interceptor，
  dump `RemoteControlRequest` / `IovVehicleControlRequest` 序列化后的 body 与 header；
- 抓 MQTT 流量（先取 `/gep/v1/common/queryMqttConfigInfo` 拿 broker 地址）看车控结果回推；
- `logcat` 过滤 `ALogTag` / `machao:VehicleMessageReciver` 等标签（dex 中存在相关 TAG 常量）。

---

## 13. REA 第二轮取证：E0 实证与结论纠正

> 工具：本地安装的 `rea-expert-council`（REA 逆向工程专家团）。
> 路由结果：`protocol-decoder`(3.9) > `binary-reverser`(1.4) > `structure-anatomist`(0)。
> 证据分级：`E0` 直接观测 / `E1` 强推断 / `E2` 弱推断 / `E3` 推测。

### 13.1 【E0】TSP 网关域名构造规则 —— `assets/host.txt`

这是本次最重要的收获。ECARX TSP 的域名**不是写死的**，而是
`前缀 + 区域后缀 + 环境后缀` 运行时拼接，这解释了 dex 中那些被截断的字符串
（`https://api`、`https://apis`、`https://api-zk`、`https://apis-vlv`、`https://g-apis`）。

`assets/host.txt`（3,247 B，明文 JSON）：

```json
"envType":  { "testing": "-test", "staging": "-stage", "production": "" }
"CN": {
  "default": {
    "suffix": ".xchanger.cn",
    "gen1MutualAuthPrefix":  "https://tls-api",   // 双向 TLS(mTLS)
    "gen1SingleAuthPrefix":  "https://api",       // 单向认证
    "gen1MutualAuthCNPrefix":"https://g-apis",
    "gen1SingleAuthCNPrefix":"https://",
    "gen1CertPrefix":        "https://api-sdk",
    "icceFunsionSingleAuthPrefix": "https://icce-api"
  }
}
```

**领克 CN 区实际网关**：

| 通道 | 拼接结果 | 证据 |
|---|---|---|
| 单向认证网关 | `https://api.xchanger.cn` | E0（host.txt）+ E0（dex 完整 URL） |
| 双向 TLS 网关 | `https://tls-api.xchanger.cn` | E0（host.txt）+ E0（dex 完整 URL） |
| CN 双向网关 | `https://g-apis.xchanger.cn` | E0 |
| 证书服务 | `https://api-sdk.xchanger.cn` | E0 |
| ICCE 融合认证 | `https://icce-api.xchanger.cn` | E1（仅配置，未见完整 URL） |

完整区域/品牌矩阵（同一份 App 服务吉利全系）：

| 区域 | 后缀 | 品牌分支 |
|---|---|---|
| EU | `.ecloudeu.com` | default / LOTUS / ZEEKR(`api-zk`) / VOLVO-GLOBAL(`api-vlv`) / **LYNKCO(`lynkco-api`)** |
| APAC | `.ecloudkr.com` | default / RENAULT(`renault-api`) / LOTUS(`api-l`) |
| NA | `.ecloudus.com` | default / RENAULT(`api-renaultkr`) |
| SA | `.ecloudsa.com` | default |
| **CN** | **`.xchanger.cn`** | default / LOTUS(`.lotuscars.link`) / ZEEKR / VOLVO(`apiv2`) |
| TUR | `.ecloudtur.com` | default |

CN 区 `gen1MutualAuthEnvTrends / gen1SingleAuthEnvTrends / gen1CertEnvTrends` 均为 `"false"`
→ **CN 网关域名不随环境加后缀**，测试环境走独立域名（`fat-dk.xchanger.cn`、`uat-dk.xchanger.cn`）。

### 13.2 【E1】车控接口的完整 URL 还原

dex 中存在一条**带主机名的完整 URL**，是本节的关键实证：

```
https://api.xchanger.cn/tsp-carsharing-platform/api/v1/
```

其形态 `https://<TSP网关>/<tsp-服务>/api/v1/` 与下列**裸路径**完全同构，
因此可以还原出完整 URL（E1 强推断）：

| 裸路径（dex 中实测） | 还原后的 URL（E1） |
|---|---|
| `/dk-pki/api/v1/cert/car` | `https://api.xchanger.cn/dk-pki/api/v1/cert/car` |
| `/dk-pki/api/v1/cert/client` | `https://api.xchanger.cn/dk-pki/api/v1/cert/client` |
| `/tsp-dk-icce/api/v1/icce/check` | `https://api.xchanger.cn/tsp-dk-icce/api/v1/icce/check` |
| `/tsp-dk-icce/api/v1/icce/status` | `https://api.xchanger.cn/tsp-dk-icce/api/v1/icce/status` |
| `/tsp-ccc-nfc/api/v1/queryKeyList` | `https://api.xchanger.cn/tsp-ccc-nfc/api/v1/queryKeyList` |
| `/tsp-ccc-nfc/api/v1/unpairKey` | `https://api.xchanger.cn/tsp-ccc-nfc/api/v1/unpairKey` |
| `/tsp-ccc-nfc/api/v1/terminationKey` | `https://api.xchanger.cn/tsp-ccc-nfc/api/v1/terminationKey` |
| `/tsp-dk-nfc/api/v2/hw/applet/auth` | `https://api.xchanger.cn/tsp-dk-nfc/api/v2/hw/applet/auth` |
| `/tsp-dk-nfc/api/v2/hw/pass/create` | `https://api.xchanger.cn/tsp-dk-nfc/api/v2/hw/pass/create` |
| `/remote-control/ihu/jou/switch` | `https://api.xchanger.cn/remote-control/ihu/jou/switch` |
| `/remote-control/ihu/jou/switch/sendCommand` | `https://api.xchanger.cn/remote-control/ihu/jou/switch/sendCommand` |
| `/remote-control/ihu/jou/delete` | `https://api.xchanger.cn/remote-control/ihu/jou/delete` |
| `/remote-control/schedule/{vin}` | `https://api.xchanger.cn/remote-control/schedule/{vin}` |

> ⚠️ 修正：本文第 6 节曾推测 `/remote-control/*` 挂在 `iov-service.lynkco.com` 下，
> **该推测现已降级**——更可能挂在 ECARX TSP 网关（`api.xchanger.cn` / `tls-api.xchanger.cn`）下。
> 数字钥匙专用域名另有 `https://dk.xchanger.cn/`（E0）。

### 13.3 【E0】AppEnvConf / 业务基址

`assets/conf/AppEnvConf.json`（1,783 B）：

| 环境 | httpBaseUrl / apiBaseUrl | h5BaseUrl |
|---|---|---|
| dev / sit / release | `http://118.31.180.217/` | `http://118.31.180.217/h5-sit/dist/web/` |
| uat | `https://lynkco-app-uat.test.geely.com/` | `https://h5-uat.lynkco.cn/h5-uat/dist/web/` |
| tra | `https://lynkco-app-tra.test.geely.com/` | `.../h5-tra/dist/web/` |
| **production** | **`https://app-services.lynkco.com.cn/`** | `https://h5.lynkco.com/app-h5/dist/web/` |

→ 确认 `/app/car/*`、`/app/setUp/*`、`/app/hcharger/*`、`/app/pcharger/*` 的基址
为 `https://app-services.lynkco.com.cn/`（E0）。

### 13.4 【降级】MQTT 的真实用途（"车控走 MQTT" 属 E3 推测，无证据）

第一轮曾把 `/gep/v1/common/queryMqttConfigInfo` 标为「车控 MQTT 通道」，**证据不足，已降级**。

实测 MQTT 实现全部位于**充电桩**包内：

```
com/lynkco/chargingpile/mqtt/MqttRechargeClient      (Kotlin)
com/lynkco/chargingpile/mqtt/MqttRechargeClientNew
com/lynkco/chargingpile/mqtt/MqttRechargeManager
com/lynkco/chargingpile/mqtt/MqttNotifyCallback
com/lynkco/chargingpile/bean/MqttConfigInfo / MqttConfigInfoNew
com/lynkco/chargingpile/bean/MqttUserInfo  / MqttUserInfoNew
com/lynkco/chargingpile/bean/MqttOtaResponse          ← OTA 推送
org.eclipse.paho.android.service.MqttService          ← Eclipse Paho
io.netty.handler.codec.mqtt.*                         ← Netty MQTT 编解码
```

结论（E2）：MQTT 用于**充电状态实时推送**与 **OTA 进度推送**，
目前**没有证据**表明车控指令走 MQTT。车控更可能是 HTTP 请求/响应 + 结果轮询。

### 13.5 【E0】请求头与签名字段（复刻请求用）

dex 中实测存在的头/字段名：

```
Authorization / authorization        accessToken / access_token
Content-Type                         User-Agent
Accept-Language                      appId / appKey / apiKey / secretKey
deviceId / clientId                  tenantId / brand / areaCode
timestamp / nonce                    sign / signature
vin
```

→ 复刻请求时至少需构造：`Authorization` + `appId`/`appKey` + `deviceId` + `timestamp` + `nonce` + `sign`。
`sign` 由 native 层生成（`libkwsdataenc.so` + `com/ecarx/open/http/JNIUtils`），静态无法还原算法（E3）。

### 13.6 【新发现】DEX 真实 `map_list`（比既有笔记更进一步）

既有 `REVERSE_NOTES.md` 只提到「文件尾部附近有疑似 map_list」。本轮**完整解码**了它：

- 位置：文件末尾 **偏移 `0x7781578`（= 125,310,336，距文件尾 224 字节）**
- 结构：`size = 0x12 = 18` 项，每项 12 字节 `type(u2) unused(u2) size(u4) offset(u4)`

| type | 含义 | size | offset |
|---|---|---|---|
| `0x0000` | header_item | 1 | 0 |
| `0x0001` | string_id_item | **24,526** | 0x70 |
| `0x0002` | type_id_item | 3,681 | 0x17fa8 |
| `0x0003` | proto_id_item | 4,298 | 0x1b92c |
| `0x0004` | field_id_item | 65,465 | 0x282a4 |
| `0x0005` | method_id_item | 16,851 | 0xa806c |
| `0x0006` | class_def_item | **2,436** | 0xc8f04 |
| `0x2002` | string_data_item | 24,526 | 0xdbf84 |
| `0x1001` | type_list | 2,353 | 0x1824b0 |
| `0x2005` | encoded_array_item | 461 | 0x187cc6 |
| `0x2004` | annotation_item | 4,644 | 0x1b34a7 |
| `0x1003` | annotation_set_item | 4,430 | 0x1cff20 |
| `0x1002` | annotation_set_ref_list | 80 | 0x1dadc4 |
| `0x2006` | annotations_directory_item | 2,150 | 0x1db358 |
| `0x2003` | debug_info_item | 11,255 | 0x1ff650 |
| `0x2001` | code_item | 12,553 | 0x2143a0 |
| `0x2000` | class_data_item | 2,378 | 0x2f750e |
| `0x1000` | map_list | 1 | 0x33092c |

与 header 的矛盾（header 谎报 `strings=1025 / classes=45`）：

- 用 map_list 偏移去解析，`string_ids` **前 7,225 条有效**，能解出真实 dex 字符串
  （`''`、`'\n'`、`'()V'`、`')Z'`、`'01ccf9'`… 即 proto shorty 与短字符串）；
- 第 7,226 条起偏移值越界（最大 `4,294,444,856` > 文件长度 125,310,560）→
  **string_ids 数组被扰动/截断**，故 `jadx / apktool / baksmali / dexdump` 必然失败。
- 文件按 map_list 推算真实 dex 内容仅约 **3.3 MB**（止于 0x33092c），
  其余约 **122 MB** 为不明附加数据（其中仍能正则出明文字符串，如
  `iov-service.lynkco.com` 位于偏移 75,541,845）。

**结论（E1）**：这是**定制的 dex 布局扰动**（非标准加固，也非加密——明文仍在），
静态完整重建代价高；**运行时 dump（Frida `dexdump` / `libart` hook）才是性价比最高的解法**。

### 13.7 加固归属修正

`peek.py` 输出中命中 `Lcom/kiwisec/crash/*`（混淆类名）+ `libKwProtectSDK.so`
→ **几维安全（KiwiSec）** 加固壳。既有笔记「未发现典型加固壳 so」的判断需修正：
`libKwProtectSDK.so`（4,148,784 B）与 `libiwallca.so`（3,458,560 B）即为壳组件。

---

## 14. 下一步建议

按 **ROI 从高到低** 排序（静态能挖的基本已挖完，剩余必须上运行时）：

| 优先级 | 目标 | 做法 |
|---|---|---|
| ★★★ | 一次性拿到全部真实 dex | **Frida 运行时 dump**：hook `libart` 的 `OpenMemory`/`DexFile` 或 `dexClassLoader`，把解密/重组后的 dex 落盘，再交给 jadx。比修复静态布局划算得多（§13.6 已证明静态布局被扰动） |
| ★★★ | 确认 `/remote-control/*`、`/iov/*` 的真实 base URL | Frida hook `NetworkConfig$Builder` / Retrofit `create()` / OkHttp `RealCall`，打印完整 URL |
| ★★☆ | 拿到车控报文体 | hook OkHttp Interceptor，dump `RemoteControlRequest` / `IovVehicleControlRequest` 序列化后的 JSON |
| ★★☆ | `ServiceId` / `PARAMETER_KEY` / `PARAMETER_VALUE` 的具体取值 | 同上（静态拿不到：dex 布局损坏 + 无 Java） |
| ★★☆ | 车况字段 JSON 结构 | 同上，或反编译 `BasicVehicleStatus`/`NEVVehicleStatus`/`ElectricVehicleStatus` |
| ★☆☆ | 绕过证书 pin | hook `okhttp3.CertificatePinner.check$okhttp` + `TrustManagerImpl`；注意 pem 本身 `.enc` 加密且 `libKwProtectSDK.so`（几维安全）会做完整性校验 |
| ★☆☆ | `sign` 算法 | 逆向 `libkwsdataenc.so`（IDA/Ghidra）+ `com/ecarx/open/http/JNIUtils`；静态不可还原 |

**阻断性未知（blocking unknowns，REA 闸门）**：

1. dex 布局扰动 → 静态无法完整反编译（§13.6）
2. 本机无 Java → 无法跑 jadx/apktool（Python 已装，Java 未装）
3. 无设备/未 root → 无法 Frida、无法抓包

> 复现一次完整控车的最小路径（待运行时验证）：
> SSO 登录拿 token → `/iov/api/v1/car/list` 取 vin
> → `https://api.xchanger.cn/remote-control/ihu/jou/switch/sendCommand`
> → 轮询 `/iov/api/v1/...` 或 MQTT 取执行结果。

---

## 15. 产物文件

提取/生成的中间文件位于 `C:\Users\PC\AppData\Local\Temp\apktool\out\`：

| 文件 | 说明 |
|---|---|
| `classes.dex` | 125 MB，主 dex |
| `hosts.txt` | 467 个域名 + 各自出现过的路径 |
| `paths_all.txt` | 957 条 REST 形态路径 |
| `paths_api.txt` | 202 条车控/API 相关路径 |
| `base_urls.txt` | 153 条 base URL 形态字符串 |
| `kw_vehicle.txt` | 含 `vehicle` 的 10,620 条字符串 |
| `AndroidManifest.xml`、`resources.arsc` | 二进制原始文件 |
| `assets_hybridapi.js` 等 | 抽取的 H5 JS |

**第二轮（REA）新增产物**：

| 文件 | 说明 |
|---|---|
| `assets_host.txt` | ★ ECARX TSP 域名构造规则（区域×品牌×环境矩阵） |
| `assets_conf_AppEnvConf.json` | ★ 各环境 httpBaseUrl / h5BaseUrl |
| `assets_conf_SwModueClass.json`、`AppTabConf2.json` | 模块/Tab 配置 |
| `assets_swconfig_Global{,_PRO,_UAT}.json` | 运营位/全局配置 |
| `assets_testconfig_Global.json` | 测试环境全局配置 |
| `assets_recharge_configure.json` | 充电配置 |
| `assets_grs_sdk_server_config.json` | 华为 GRS 路由 |
| `classlist.txt` | 用真实 map_list 偏移解析出的类名（**仅部分可用**，见 §13.6） |

分析脚本：
- 第一轮 `C:\Users\PC\AppData\Local\Temp\apktool\{list_apk,list2,list3,extract,extract2,extract3,scan,scan2..scan7}.{ps1,js}`
- 第二轮 `...\dexparse.py`（按 header 解析，**失败**）、`...\dex2.py`（按真实 map_list 解析，部分成功）

REA skill 安装位置：`C:\Users\PC\.codebuddy\skills\rea-expert-council\`
（含 `scripts/peek.py`、`scripts/rea_engine.py`、6 位专家 schema）
Python 运行时：`C:\Users\PC\.workbuddy\binaries\python\versions\3.14.3\python.exe`（本机原无 Python，本轮安装）

---

## 附：完整域名清单（领克/吉利/浩瀚的非 CDN 部分）

```
# 车联网
iov-service.lynkco.com              iov-service-uat.lynkco-test.com

# 应用服务
app-services.lynkco.com.cn          apic.lynkco.com                api-dmall.lynkco.com
sso.lynkco.com                      clubapi.lynkco.com             clubmobile.lynkco.com
ownercenter.lynkco.com              mmall.lynkco.com               lynkcoshop.lynkco.com
ent.lynkco.com / ent-back           dealer-back.lynkco.com         aspad.lynkco.com
assvcpublic.lynkco.com              usedcar.lynkco.com             collection.lynkco.cn
vcs-c.lynkco.com                    lkai.lynkco.com                cmsapi.lynkco.com
introduction.lynkco.com             aftersale.lynkco.com           road-sideservice-app.lynkco.com

# H5
h5.lynkco.cn / h5-uat.lynkco.cn     h5.lynkco.com                  app-cdn.lynkco.com

# 吉利集团
ub-api.geely.com                    ubp.geely.com                  ubpdata.geely.com
agp-connect.geely.com               api-recharge.geely.com         h5-recharge.geely.com
h5-recharge-{sit,uat}.geely-test.com    gw-recharge-{sit,uat}.geely-test.com
usps-app.geely.com                  usp-{test,dev}.geely-test.com  usp-app-sits.geely-test.com
galaxy-vc.geely.com                 galaxy-user-api.geely.com      geely-user-api.geely.com
b-app-api.geelynk.cn                app-backoffice.geely.com       obs-geometry.geely.com
api.geometryauto.com                cartrack.xchanger.cn           api.xchanger.cn

# 浩瀚（充电/能源）
gateway.haohanpower.tech            gateway-{pre,prod,release}.haohanpower.tech
galaxy-gateway-*.haohanpower.tech   hh-wd-*.haohanpower.tech       mini-energy-map-*.haohanpower.tech
haohan-{socket,workorder,h5}-*.haohanpower.tech
```

另有 `*.show.cmait.top`（`vehicle.show.cmait.top`、`uaa.show.cmait.top` 等）为内部测试环境。
