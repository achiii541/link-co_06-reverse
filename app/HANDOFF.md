# 领克06 车控 App — 项目交接文档

> 更新：2026-11-13 10:40 | **ACCESS-CODE 桥已打通，免维护达成** ✅ 本文档记录最终架构、根因与运维要点

## 一、项目现状一句话

**最后一块拼图（ACCESS-CODE 桥）已于 2026-11-12 18:42 打通并全链验证**：SSO 登录一次 → 自动铸造独立 GRIC 会话 → 双链（SSO+GRIC）由 Worker 无人值守滚动续期 → **永久免维护，且不再依赖 root 和官方 App**。

## 二、桥打通的根因分析（重要教训）

之前的"重放 NPE"卡了数天，真正原因是 **两处值被截断**，属于低级但致命的手工复制错误：

| 量 | 截断值（错误） | 完整值（正确） | 后果 |
|---|---|---|---|
| appsecret | 128 字符（少 `RURCRDI2`） | **136 字符**（解码 102 位 hex） | 服务端解析异常 → 业务层 NPE（所有重放全失败的原因） |
| SSO refreshToken | `...2050d`（HANDOFF 抄错，少 `e1`） | `...2050de1`（手机存储里的实际值） | 用截断值续期报 `user_refresh_invalid_expired`，让人误判会话被吊销 |

> **教训：长 token/appsecret 永远不要手工复制进 markdown 或代码。**
> 正确做法：引用文件（`tools/bridge_result.json`、`tools/accesscode_capture.jsonl`、手机上的 SharedPreferences）。
> 完整 appsecret 现已正确嵌入 `lib/core/appauth.dart`（13 次 MITM 捕获值一致）。

## 三、最终架构（2026-11-13 生效）

```
┌─ SSO 会话（app-services，30天 refreshToken）─────────────┐
│ 登录一次 → appToken(2h)+refreshToken(30d)                │
│ ← Worker refreshSso() 每15分钟续期（轮换时原子落盘）✅永久 │
└──────────────────┬──────────────────────────────────────┘
                   ↓ /auth/oauth2/access-code（appsecret 136字符）
┌─ GRIC 自有会话（gric-api，与官方 App 完全独立）──────────┐
│ get/token → JWT(7天) + refreshToken(30天，一次性轮换)    │
│ ← Worker 每15分钟 refresh/token 链式推进 ✅实测滚动正常   │
│ → 车况22项/车控全功能 API                                │
└─────────────────────────────────────────────────────────┘
```

**会话独立性实证**：桥铸出的会话 sid=`d58d929f`，官方 App 会话 sid=`f02a8e02`，互不影响。

**实测时间线（2026-11-12→13）**：
- 18:42 PC 端打通：accessCode → GRIC JWT → 车况实调 `code=0 操作成功`
- 18:50 端上自动铸造：App 启动 2 秒内完成 SSO续期→桥铸造→自有链落盘
- 09:32（次日）Worker 夜间休眠间隙自主运行多轮，`gric_worker_last=ok@...`，链正常推进

## 四、代码改动清单（2026-11-12/13）

| 文件 | 改动 |
|---|---|
| `lib/core/appauth.dart` | lynkcoAppsecret 换成完整 136 字符值（带截断警告注释） |
| `lib/core/gric.dart` | mintGricJwt 返回完整 data（token+refreshToken+过期时间戳） |
| `lib/core/token.dart` | ① mintFromSso 存自有链 refreshToken；② refreshGric 去掉 bundledRefresh 死种子；③ tryRootRead **不再把官方 refreshToken 写入自有链**（防毒死官方 App）；④ getJwt 优先级：缓存→自有链→SSO桥→root兜底→bundled |
| `android/.../MainActivity.kt` | 启用 scheduleGricRefreshChain()（15分钟周期） |
| `android/.../GricRefreshWorker.kt` | 新增 refreshSso()：app-services /auth/login/refresh（APPCODE 头组）+ GRIC 链推进，双链无人值守 |
| `test/bridge_replay_test.dart` | 桥全链回归测试（flutter test 可随时重跑） |
| `test/jwt_live_status_test.dart` | 铸出 JWT 实调车况的黄金验证 |

## 五、已实现并验证的功能 ✅

1. **车控全功能**（GRIC）：落锁/解锁/寻车/后备箱/远程启动/空调/熄火
2. **车况 22 项**（GRIC）：60秒自动刷新
3. **车辆档案卡**、**SSO 短信登录**（极验V4）、**SSO 网页登录捕获**、**账号页**、**密码登录**（未实测但链路同族）
4. **免维护双链**（新）：见上架构图
5. **多级 token 兜底**：缓存 → 自有链 → SSO桥 → root读取（只借JWT）→ 内置种子

## 六、维护模型（从此基本零维护）

| 链 | 续期方 | 依赖 |
|---|---|---|
| GRIC JWT(7d) | Worker 每15分钟轮换 | 无（含手机休眠，醒来补跑） |
| GRIC refreshToken(30d) | 每次轮换自动滑动 exp | 无 |
| SSO appToken(2h) | Worker refreshSso + App 启动 | 无 |
| SSO refreshToken(30d) | 轮换自动滑动 | 无 |

**窗口滑动实证（2026-11-13，"永久"的协议级依据）**：`/auth/login/refresh` 响应含
`refreshExpireAt`，实测 ≈ 当前时间+30天（而非首次登录+30天）→ 每刷一次窗口前移一次，
只要 30 天内刷新过一次就永远续下去。Worker 每 15 分钟刷，余量 2880 倍。

- **日常手机（无 root）部署**：装 APK → SSO 登录一次 → 之后全自动。root 读取只是兜底项，不再是命脉。
- 若官方 App 重新登录也不受影响（会话独立）。

## 七、关键常量与文件（勿手工复制，引用文件）

```
完整 appsecret（136字符）: lib/core/appauth.dart lynkcoAppsecret（已嵌入）
GRIC 签名密钥: e70024ed24bda3cbd4a6295ed3fac5aa
SSO 当前 refreshToken: 见手机 /data/data/com.daheng.my_lk06/shared_prefs/FlutterSharedPreferences.xml
                      （flutter.refresh_token，bearerea35dbdb-6315-40b7-80e7-ae8702050de1，30天自续）
桥验证产物: tools/bridge_result.json（含完整 appToken/GRIC JWT）
官方捕获: tools/accesscode_capture.jsonl（20条，appsecret 全部一致=静态）
```

**签名要点**（都已实测，勿改）：
- app-services：STS=`GET\naccept\n\nctype\ndate\nx-ca-key\nx-ca-nonce\nx-ca-timestamp\npath?query`（公开 MIT 密钥 204644386/QCl7 网关可过）
- GRIC：STS=`accept-language:zh_CN\nauthorization:<JWT>\n` + x-*头按字母序（**含 x-api-signature-version**）+ `\n` + [POST时md5(body)b64] + query + METHOD + path
- get/token 铸造：无 authorization 行（JWT 尚未持有），租户必须 LYNKCO

## 八、环境状态备忘（2026-11-13 上午）

- 小米10S（192.168.1.35）：无线调试端口会变（`adb mdns services` 查，本次 38751）；车控 App 已装最新版（含全部修复）
- Worker：已调度且夜间实测运行正常；Doze 下会延迟到维护窗口，属正常，链不过期即可
- 官方 App：仍在登录页（无所谓了，会话已独立）；Magisk denylist 仍含领克（未动过）
- PC：mitmdump 8080（带 cap_addon.py）+ 8443 反向代理仍在后台跑，不再需要，可手动关掉
- SSO 会话：手机上活着（30天自续），PC 端 test 也用它验证过

## 九、遗留小事项（非必需）

1. logoutSso() 不清自有 GRIC 链（登出后车控仍可用——算特性还是 bug 待定）
2. passwordLogin 从未实测（有短信链路，优先级低）
3. 日常手机的正式部署（装 APK→登录一次即完）
4. 账号页 gricSource 文案已改为「自有链自主续期」，可在端上确认显示

## 十、用户需要做的事

1. **无必需事项**。想验证：打开车控 App 看车况是否自动刷新、账号页显示的 token 来源与有效期。
2. 可选：把 APK 装到日常手机登录一次，从此那台也免维护。
