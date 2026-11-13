# Weex Bundle 公开资源分析（补充）

来源：`https://app-cdn.lynkco.com/path-map/pathMap-prod.json` → 匿名可下载的前端 JS bundle。
**无需任何鉴权或抓包**，全部为公开资源。

已下载样本（均为打包压缩后的 JS）：

| 文件 | 大小 |
|---|---|
| `lynkco2-prod/pages/protocol/privacy/page-resources-notice.js` | 538 KB |
| `lynkco2-prod/pages/user/homePage/post-article/notice/index.js` | 547 KB |
| `lynkco2-ssc-prod/pages/industryCircle_page/page-defaultIndustry.js` | 930 KB |
| `lynkco2-ssc-prod/pages/productCircle_page/page-defaultProduct.js` | 931 KB |
| `lynkco3-user-prod/pages/user-sign/index.js` | 31 KB |
| `lynkco3-user-prod/pages/user-task/index.js` | 452 KB |

---

## 1. 生产环境路由表（实证）

bundle 内嵌了完整的环境路由配置，**证实**了此前对域名归属的推断：

```
production:
  "/app, /auth, /up"   → https://app-services.lynkco.com.cn
  "/i"                 → https://ub-api.geely.com
  "/consumer"          → https://cmsapi.lynkco.com/consumerApp
  "/aftersaleMall/api" → https://app-services.lynkco.com.cn

canary_prod:
  "/app, /auth, /up"   → https://app-services.lynkco.com.cn
  "/i"                 → https://ub-api.geely.com

UAT（测试）:
  "/app, /auth, /up"   → https://lynkco-app-uat.test.geely.com
  "/aftersaleMall/api" → https://lynkco-app-uat.test.geely.com
```

结论：`/app/*`、`/auth/*` 确实挂在 `app-services.lynkco.com.cn`。

## 2. Token 结构

```js
// 新版（3.4.7+）
data.centerTokenDto.token      // accessToken
data.centerTokenDto.svcToken   // 服务令牌

// 旧版
{ refreshToken: data.refreshToken,
  token:        data.accessToken,
  svcToken:     data.accessToken }
```

三个关键凭证：`refreshToken`（长效，用于刷新）、`accessToken`（`token`）、`svcToken`。

## 3. 鉴权接口（真实调用代码）

```js
// 刷新 token —— GET，参数直接拼在 URL 里，无可见签名
GET /auth/login/refresh
    ?refreshToken=<encodeURIComponent(rt)>
    &deviceId=<x-push-deviceId>
    &deviceType=ANDROID          // IOS | Web | ANDROID

// 登出
GET /auth/login/logout
    ?refreshToken=<encoded>&deviceId=...&hardwareDeviceId=...
    &deviceType=...&deviceModel=...&appVersion=...

// 用户信息（需已持有 token）
GET /auth/user/info

// 第三方登录
GET  /auth/login/thirdparty/login?<deviceQuery>&type=WEIXIN|WEIBO|QQ|APPLE
POST /auth/login/thirdParty/login?<deviceQuery>
```

`refresh` 走 GET 且 token 直接暴露在 URL —— 与吉利银河开源项目
（`suyunkai/geely-galaxy-assistant`）的发现同构，暗示**该链路本身不要求请求体签名**。

## 4. 设备参数构造（完整）

```js
getDeviceQuery() {
  deviceId         = WXEnvironment["x-push-deviceId"] || ""
  hardwareDeviceId = WXEnvironment["x-new-deviceId"]  || ""
  deviceType       = IOS | Web | ANDROID
  deviceModel      = WXEnvironment.deviceModel || "unknow"
  appVersion       = WXEnvironment.appVersion  || ""
}
```

## 5. 关键安全标志 `use_security`

```js
extraHeaders: { use_security: "true", certifyId: this.certifyId }
```

Weex 的 XHR 经由**原生模块**（`SWXXHR`）发出，`use_security` 是传给原生层的标志位，
指示该请求需要走安全通道（由原生层补签名字段）。

**这解释了此前 `curl` 直连返回 400 空响应**：裸请求缺少原生层注入的安全头，
网关直接丢弃且不返回 401/403。

推论：
- 真正发往服务端的签名头由原生层生成，算法位于
  `libHttpSecretKey.so` / `libEncryptorP.so` / `libwhite-box.so`
- 自行实现客户端必须复现该签名，或复用已有 token 走不需要签名的链路

## 6. 其他

- 微信 `appId`：`wxba0c1a3ba7c182a2`
- UAT 环境第三方 clientId（**非生产主登录**）：
  - `questionAuth.clientId = "30000275"`
  - `nineTripGiftAuth.clientId = "21942124"`，且含 `ak=563adcef51`、`sk=419430ad148ad219c714771acb1b0a99`
- 短信登录（`sendSms` / `mobileCodeLogin`）**不在 bundle 中**，属原生代码，
  需抓包或逆向 dex/so 才能拿到参数结构

---

## 待验证

1. `refreshToken` 是否可脱离签名直接使用（银河项目暗示可行）
2. 短信登录接口的完整参数
3. 原生层注入的安全头具体字段名
