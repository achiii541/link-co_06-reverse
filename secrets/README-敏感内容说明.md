# secrets/ — 敏感凭证说明

本目录存放早期研究阶段的密钥与 token 备份（私有仓库自用）：

| 文件 | 内容 | 备注 |
|---|---|---|
| `gricSecret.txt` | GRIC X-SIGNATURE 签名密钥 `e70024ed24bda3cbd4a6295ed3fac5aa` | HMAC 密钥，泄露=可伪造该设备身份的 GRIC 请求 |
| `app_tokens.txt` | 早期记录的 appToken/refreshToken | 多数已过期，价值为取证记录 |

⚠️ **其余活跃凭证不集中在此**，散布于：
- `app/tools/bridge_result.json`（桥验证产物：appToken/GRIC JWT，7天内有效）
- `app/tools/captured_appsecret.txt`、`app/tools/accesscode_capture.jsonl`（官方 appsecret）
- `app/lib/core/bundled_token.dart`（编译进 App 的内置种子 JWT）
- `app/tools/MOD_LOGIN*.bin`、`app/tools/prefs*.xml`（官方 App 会话样本）

**转公开前删除以上全部文件**。所有会话可由一次重新登录重新铸造，删除不影响 App 能力；
但 `bundled_token.dart` 中的常量名会被代码引用，删除后需同步改 `token.dart`（或留空串）。

真机上的活 token 在手机 `/data/data/com.daheng.my_lk06/shared_prefs/FlutterSharedPreferences.xml`，不在仓库内。
