# 领克 SSO 登录流程（公开前端资源逆向）

**来源**：`https://sso.lynkco.com/customer/login` 的 Vue SPA 前端 chunk，全部匿名可下载。
**不涉及**：抓包、改包、root、客户端证书。

---

## 1. API 基址

前端两个 axios 实例（`assets/index.cd3e0930.js` 中定义）：

```js
Xg = { baseURL: "/api/user" };  Rn = axios.create(Xg);   // 主实例
sm = { baseURL: "/api" };       ir = axios.create(sm);   // 次实例
```

| 实例 | 基址 |
|---|---|
| xhr | `https://sso.lynkco.com/api/user/` |
| xhr2 | `https://sso.lynkco.com/api/` |

## 2. 统一响应格式

```json
{
  "status": 200,
  "error": "maskit.success.general",
  "message": "Maskit general success",
  "timestamp": "1793325540915",
  "data": { ... },
  "path": null
}
```

业务码在 `status` 字段（HTTP 恒为 200）。错误示例：
`{"status":400,"error":"maskit.failure.general","data":null}`

## 3. 完整登录流程

### 3.1 获取极验配置

```
GET https://sso.lynkco.com/api/v1/security/config?type=GEE_TEST_V4
```

实测响应：

```json
{
  "status": 200,
  "data": {
    "certifyId": null,
    "type": "GEE_TEST_V4",
    "typeSwitch": true,
    "accountId": null,
    "apiServer": "https://captcha4.geely.com",
    "staticServer": "https://captcha4.geely.com/www/js/",
    "captchaId": "c0c2cbf62cbea3fab121d32a6389585a"
  }
}
```

关键分支（前端逻辑）：

```js
if (typeSwitch) {
  window.initGeetest({width:"100%", product:"bind", captchaId,
                      apiServers:[apiServer], staticServers:[staticServer],
                      protocol:"https://"}, cb)
} else {
  cb({ certifyId })     // 开关关闭时直接拿 certifyId，无需验证
}
```

当前 `typeSwitch = true`，**必须完成一次人机验证**。

### 3.2 发送短信验证码

```
POST https://sso.lynkco.com/api/user/loginSmsGeeTest
Content-Type: application/json

{ "mobile": "<手机号>", "platform": 3, "tokenCode": "<极验结果>" }
```

`platform: 3` 疑为 Android。响应 `status === 200` 即发送成功，前端开始倒计时。

### 3.3 短信登录

```
POST https://sso.lynkco.com/api/user/userlogin/sms
Content-Type: application/json

{ "mobile": "<手机号>", "code": "<验证码>", "category": 10 }
```

成功响应：

```js
{ status: 200, data: { redirectUrl: "...", openId: "..." } }
```

- `redirectUrl`：OAuth2 回调地址，内含 authorization code
- `openId`：用户标识

### 3.4 密码登录（备用）

```
POST https://sso.lynkco.com/api/user/userlogin

{ "mobile": "...", "password": "<RSA 加密后的密码>", "tokenCode": "..." }
```

RSA 公钥由前端 `encryptOption:{publicKey, random}` 提供，需另行提取。

### 3.5 其他接口

| 接口 | 方法 | 说明 |
|---|---|---|
| `/api/user/getCurrentUser` | GET | 当前登录用户，未登录返回 `status:400` |
| `/api/user/function/config/clientId` | GET | 功能开关，**实测 200** |
| `/api/user/function/config/agreementList?clientId=` | GET | 协议列表 |
| `/auth/oauth2/qrcode/authorize?uuid=&action=` | GET | 二维码授权 |
| `/auth/oauth2/v3/access-code` | — | code 换 token（来自 dex 静态提取，未实测） |
| `/auth/login/refresh?refreshToken=&deviceId=&deviceType=` | GET | 刷新 token（来自 Weex bundle） |

## 4. 关于 client_id

**登录流程不需要 client_id**。前端仅在一处使用它：

```js
let t = this.$route.query.client_id;
this.xhr.get(`function/config/agreementList?clientId=${t}`)
```

即仅用于展示用户协议。短信登录、密码登录的请求体均不含 client_id。

App 打开 SSO 时的 URL 形如：
`https://sso.lynkco.com/customer/login?client_id=<运行时拼接>`
该值不在明文资源中，但**对登录非必需**。

## 5. 结论与实现方案

可行路径：**App 内嵌 WebView 完成首次登录**

1. WebView 加载 `https://sso.lynkco.com/customer/login`
2. 用户在 WebView 内完成手机号 + 极验 + 验证码（人工，仅首次）
3. 拦截登录后跳转的 `redirectUrl`，提取 authorization code
4. 用 code 换取 token（`/auth/oauth2/v3/access-code`）
5. 持久化 `refreshToken` / `accessToken` / `svcToken`
6. 后续调用一律走 `/auth/login/refresh` 续期

**极验只在登录时需要，refresh 不需要**——结合低频使用场景，
首次人工登录后长期用 refreshToken 续期即可，体验可接受。

## 6. 待验证

1. `loginSmsGeeTest` / `userlogin/sms` 的真实响应（需真实手机号 + 极验）
2. code 换 token 的准确参数
3. 登录后车辆信息接口（`/app/*`，挂 `app-services.lynkco.com.cn`）
4. 业务网关是否对 `/app/*` 要求签名（此前 curl 直连返回 400 空响应）
