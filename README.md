# 领克06 车控逆向 & 自研 App — 完整归档

> 归档时间：2026-11-13 | 私有仓库 | 仅用于本人车辆（VIN L6T7622ZXNF077355，粤E009KA）的自用互操作研究

## 一句话成果

**自研 Flutter 车控 App 已达成「一次登录，永久免维护」**：SSO 短信登录一次后，
SSO 与 GRIC 双链由后台 Worker 自动滚动续期（30 天窗口每次刷新前移，协议级确认），
不依赖 root、不依赖官方 App、不依赖打开 App。车控（落锁/解锁/寻车/后备箱/远程启动/
空调/熄火）与车况 22 项数据全功能可用。

## 目录导航

| 目录 | 内容 |
|---|---|
| `app/` | **Flutter 车控 App 完整工程**（当前可用版本）。根目录 `HANDOFF.md` 是项目最新状态文档；`lib/core/` 是认证栈（appauth.dart=app-services、gric.dart=GRIC 签名+刷新链、token.dart=凭证中心）；`test/` 含桥全链回归测试；`tools/` 是逆向工作集（抓包捕获、MMKV 样本、脚本、过程截图） |
| `docs/` | 逆向文档。`协议与签名速查.md`（可复现的协议细节）、`攻关时间线与教训.md`（卡点复盘）、`领克车控自研总体方案.md`（早期总体方案）、`early-notes/`（最早期研究笔记：REVERSE_NOTES、SSO_LOGIN_FLOW、VEHICLE_CONTROL_API 等 6 篇）、`mi10s-findings/`（官方 App 内存 dump 分析记录）、`gric_candidates.json`（签名密钥候选） |
| `captures/` | 抓包产物：`captured_flows.json`（官方 App 79 条流量）、`gric_capture.har`、`capture.flows` |
| `scripts-legacy/` | 早期 Python 客户端与内存 dump 脚本（`gric_client_reference.py` 等）、mitm 配置 |
| `references/` | 收集的开源参考项目（LynkCoHelper、lynkco-checkin、Hass-Lynk-Co 等，已去 .git） |
| `secrets/` | 敏感凭证备份（GRIC 签名密钥等）。**⚠️ 见下安全声明** |

## 两层会话体系（最终打通架构）

```
┌─ SSO 会话（app-services.lynkco.com.cn，30天 refreshToken）─┐
│ 短信/密码登录一次 → appToken(2h) + refreshToken(30d)        │
│ refreshExpireAt ≈ now+30d（每次刷新窗口滑动）→ 永久          │
└──────────────────┬─────────────────────────────────────────┘
                   ↓ GET /auth/oauth2/access-code（静态 appsecret 头）
┌─ GRIC 自有会话（gric-api.geely.com，与官方 App 独立）──────┐
│ get/token → JWT(7d) + refreshToken(30d，一次性轮换)         │
│ Worker 每 15 分钟推进轮换链 → 永久                          │
│ → 车况/车控全功能 API（X-SIGNATURE v2.1 HMAC 签名）         │
└─────────────────────────────────────────────────────────────┘
```

关键实现文件：`app/lib/core/appauth.dart`（SSO 栈+桥）、`app/lib/core/gric.dart`（GRIC 栈）、
`app/lib/core/token.dart`（凭证中心与优先级）、`app/android/.../GricRefreshWorker.kt`（后台双链续期）。

## ⚠️ 安全声明（仓库转公开/分享前必读）

本仓库**包含真实凭证与个人信息**（私有仓库自用）：

- 手机号、VIN、车牌（文档与代码注释中）
- 活跃 token：`app/tools/bridge_result.json`、`app/tools/*.jwt`、`app/tools/captured_appsecret.txt`、`secrets/`、`app/lib/core/bundled_token.dart`（内置种子）、`app/tools/MOD_LOGIN*.bin`（官方 App 会话 MMKV 样本）、`app/tools/prefs*.xml`
- 过程截图 `app/tools/shot_*.png` 可能含有以上信息

转公开前请清除以上文件或整体脱敏。所有 token 可由一次重新登录重新铸造，删除不影响能力。

## 大体积排除项（2026-11-13 本地源已全部删除，本仓库是唯一留存）

原分析用大文件未入仓库，已随本地清理删除：

| 内容 | 原位置（已删除） | 再获取方式 |
|---|---|---|
| 官方 App 内存 dump ×2（约8GB） | Desktop\fifa\linkco\mi10s_extract | 不可恢复；分析结论已沉淀于 docs/mi10s-findings |
| 官方 App APK（303MB） | myLk06\tools\base_lk.apk | 应用商店重下 / 手机已装版本提取 |
| frida-server 二进制 | myLk06\tools | GitHub releases（hluwa/strongR-frida 或 frida） |
| App 构建产物 | myLk06\build | `cd app && flutter build apk --release` |
| boot.img / Magisk 镜像 | Desktop\fifa\lynk_car_control | Magisk.apk 已在 references 时代常见渠道可下 |
| 早期工具链副本（tools/out2 等 1GB+） | Desktop\fifa\lk\linkco | 不可恢复；结论已沉淀于 docs/early-notes |

> `Desktop\fifa\lk` 残留一个空目录壳（为本工作会话的工作目录所占用），关闭本会话后手动删除即可。

## 上传 Gitee（私有仓库）

```bash
cd "D:\interestingThing\Link&Co-06-reverse"
git remote add origin git@gitee.com:<你的用户名>/<仓库名>.git
git push -u origin master
```

（仓库已 git init 并完成首次提交；Gitee 上先建同名**私有**空仓库，不要勾选初始化 README）
