#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
lynkco_verify.py —— 领克车控协议最小验证客户端（只读探测，不下发任何车控指令）
用法:
  python lynkco_verify.py login    # 首次登录: 浏览器滑块 + 短信码 → 保存会话
  python lynkco_verify.py probe    # 用会话 token 探测车辆相关接口
  python lynkco_verify.py refresh  # 刷新 token
认证栈来自 lynkco_auth.py (MIT, JackyCZJ/lynkco-checkin)，密钥为该仓库公开的生产常量。
仅限自用研究，勿分发。
"""
import json
import sys
import time
from pathlib import Path

import lynkco_auth as A

SESSION = Path(__file__).parent / "session.json"
IOV_BASE = "https://iov-service.lynkco.com"


def need_session() -> dict:
    if not SESSION.exists():
        sys.exit("!! 没有 session.json，请先执行: python lynkco_verify.py login")
    return json.loads(SESSION.read_text(encoding="utf-8"))


def save_session(d: dict):
    SESSION.write_text(json.dumps(d, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"[ok] 会话已保存 → {SESSION}")


def cmd_login():
    mobile = input("手机号: ").strip()
    print("[..] 浏览器将打开极验滑块页，请人工完成滑动（5 分钟内）...")
    certify, sliding, raw = A.solve_geetest_for_login(timeout=300)
    print("[ok] 滑块通过, certifyId =", certify or "(空)")
    print("[..] 发送短信...")
    # 正确报文体 = {"mobile","challenge"}（LynkCoHelper 实证；带 lotNumber 等字段会被 SendSmsDto 拒收）
    r = A.send_sms(mobile, challenge=certify)
    print("[sms]", json.dumps(r, ensure_ascii=False)[:300])
    if not A._ok(r) and str(r.get("status", r.get("code", ""))) not in ("200", "success"):
        # 兜底：换滑块字段完整版再试一次
        print("[..] challenge 形式失败，改用滑块字段完整版重试...")
        r = A.send_sms(mobile, challenge=certify, sliding=sliding)
        print("[sms2]", json.dumps(r, ensure_ascii=False)[:300])
        if not A._ok(r) and str(r.get("status", r.get("code", ""))) not in ("200", "success"):
            sys.exit(f"!! 短信发送失败: {json.dumps(r, ensure_ascii=False)[:300]}")
    code = input("短信验证码: ").strip()
    print("[..] 登录中...")
    import uuid
    dev = str(uuid.uuid4())  # 固定设备身份：登录与续期必须同一 deviceId
    r = A.login_sms(mobile, code, device_id=dev, device_model="Pixel 7")
    tokens = A.extract_tokens(r)
    if not tokens.get("token"):
        sys.exit(f"!! 登录响应里没抽到 token: {json.dumps(r, ensure_ascii=False)[:400]}")
    save_session({"mobile": mobile, "deviceId": dev, **tokens, "ts": int(time.time() * 1000)})


def cmd_refresh():
    s = need_session()
    # 带 deviceId 的完整续期（文档要求三件套：refreshToken+deviceId+deviceType）
    from urllib.parse import urlencode
    q = urlencode({"refreshToken": s["refreshToken"], "deviceId": s.get("deviceId", ""),
                   "deviceType": "ANDROID"})
    r = A.request("GET", "/auth/login/refresh?" + q, auth_mode="appcode")
    tokens = A.extract_tokens(r)
    if tokens.get("token"):
        s.update(tokens)
        save_session(s)
    else:
        print("[refresh 原始响应]", json.dumps(r, ensure_ascii=False)[:400])


def _try(label, method, url, variants):
    """对同一接口尝试多种鉴权变体，打印首个非空成功结果。"""
    print(f"\n--- {label} ---")
    for name, headers in variants.items():
        try:
            import lynkco_auth as A2
            from urllib.request import Request, urlopen
            import ssl
            req = Request(url, headers=headers, method=method)
            with urlopen(req, timeout=20, context=ssl.create_default_context()) as resp:
                raw = resp.read().decode("utf-8", errors="replace")
            body = raw[:500].replace("\n", " ")
            mark = "✓" if raw.strip() and '"status":400' not in raw[:80] else "✗"
            print(f"  [{mark}] {name}: {resp.status} {body}")
            if mark == "✓" and len(raw) > 2:
                return raw
        except Exception as e:
            print(f"  [✗] {name}: {type(e).__name__} {str(e)[:120]}")
    return None


def _signed(method, url, token=None, body=None):
    """用 x-ca 签名对任意网关发请求（签名算法同 auth 栈）。"""
    import lynkco_auth as A2
    from urllib.parse import urlparse
    p = urlparse(url)
    path = p.path + (("?" + p.query) if p.query else "")
    h = A2._ca_sign_headers(method, path)
    h.update({
        "User-Agent": A2.UA,
        "Content-Type": "application/json; charset=utf-8",
        "tenantId": A2.TENANT_ID,
        "Authentication": f"AppId={A2.CEP_APP_ID}",
        "Authorization": f"APPCODE {A2.APPCODE}",
        "use_security": "true",
    })
    if token:
        h["token"] = token
        h["Authorization"] = f"Bearer {token}"
    from urllib.request import Request, urlopen
    import ssl
    data = json.dumps(body).encode() if body is not None else None
    req = Request(url, data=data, headers=h, method=method)
    try:
        with urlopen(req, timeout=20, context=ssl.create_default_context()) as resp:
            return resp.status, resp.read().decode("utf-8", errors="replace")[:600]
    except Exception as e:
        msg = ""
        if hasattr(e, "read"):
            try:
                msg = e.read().decode("utf-8", errors="replace")[:300]
            except Exception:
                pass
        return getattr(e, "code", 0), f"{type(e).__name__} {str(e)[:100]} {msg}"


def cmd_probe():
    s = need_session()
    t = s["token"]
    print(f"token: {t[:24]}...\n")

    def show(label, r):
        print(f"--- {label} ---")
        print("   ", json.dumps(r, ensure_ascii=False)[:400], "\n")

    # 1) 基线：用户信息（验证 token 鉴权方式）
    show("用户信息 /auth/user/info (APPCODE+token头)", A.request("GET", "/auth/user/info", token=t))

    # 2) app-services 车辆相关
    for label, method, path, body in [
        ("车辆档案 /app/car/vehicleFile", "POST", "/app/car/vehicleFile", {}),
        ("能力查询 /api/v1/usp/vehicle-ability/query", "POST", "/api/v1/usp/vehicle-ability/query", {}),
        ("车控UI配置 /app/car/ui/config", "POST", "/app/car/ui/config", {}),
    ]:
        show(label, A.request(method, path, body=body, token=t))

    # 3) IoV 网关：两个候选 host × 两种鉴权
    for base, name in [(IOV_BASE, "iov-service"), ("https://app-api-gw-toc.lynkco.com", "app-gw")]:
        r = A.request("GET", "/iov/api/v1/car/list", base=base, token=t)
        print(f"--- IoV car/list @ {name} (APPCODE+token头) ---")
        print("   ", json.dumps(r, ensure_ascii=False)[:300], "\n")
        if r.get("code") in ("user-not-login", "http_error") or r.get("http_status") in (401, 403):
            from urllib.request import Request, urlopen
            import ssl
            req = Request(f"{base}/iov/api/v1/car/list",
                          headers={"Authorization": f"Bearer {t}", "Accept": "application/json",
                                   "tenantId": A.TENANT_ID, "User-Agent": A.UA})
            try:
                with urlopen(req, timeout=15, context=ssl.create_default_context()) as resp:
                    print(f"    [Bearer变体] {resp.status} {resp.read().decode('utf-8', 'replace')[:300]}\n")
            except Exception as e:
                msg = ""
                if hasattr(e, "read"):
                    try: msg = e.read().decode("utf-8", "replace")[:300]
                    except Exception: pass
                print(f"    [Bearer变体] {getattr(e, 'code', 0)} {msg}\n")

    # 4) GRIC 链路第一步：换一次性 access-code（两种鉴权都试）
    show("GRIC access-code (APPCODE+token头)",
         A.request("GET", "/auth/oauth2/access-code?scope=openid&state=vehiclenet", token=t))
    show("GRIC access-code (ca签名+token头)",
         A.request("GET", "/auth/oauth2/access-code?scope=openid&state=vehiclenet", token=t, auth_mode="ca"))


def cmd_legacy():
    """老协议（api.xchanger.cn，2020 fineemb 路线）：登录 → 车辆列表(VIN) → 车况。密码不落盘。"""
    import hashlib
    import getpass
    from urllib.request import Request, urlopen
    from urllib.parse import urlencode
    import ssl
    mobile = input("手机号: ").strip()
    pwd = getpass.getpass("账号密码（不回显，只发MD5，不保存）: ")
    body = urlencode({"username": mobile, "password": hashlib.md5(pwd.encode()).hexdigest().lower()}).encode()
    req = Request("https://api.xchanger.cn/api/v1/user/login", data=body, method="POST", headers={
        "Accept": "application/json;charset=UTF-8", "X-APP-ID": "xiaokanl",
        "Content-Type": "application/x-www-form-urlencoded"})
    try:
        with urlopen(req, timeout=20, context=ssl.create_default_context()) as resp:
            r = json.loads(resp.read().decode("utf-8"))
    except Exception as e:
        msg = ""
        if hasattr(e, "read"):
            try: msg = e.read().decode("utf-8", "replace")
            except Exception: pass
        sys.exit(f"!! 登录请求失败: {getattr(e, 'code', 0)} {msg[:400]}")
    if r.get("resultMessage") != "Success":
        sys.exit(f"!! 登录失败: {json.dumps(r, ensure_ascii=False)[:300]}")
    at, uid = r["accessToken"], r["userId"]
    print(f"[ok] 老协议登录成功 userId={uid}")

    h = {"Accept": "application/json;charset=UTF-8", "X-APP-ID": "xiaokanl",
         "x-operator-code": "LYNKCO", "authorization": at}
    req = Request(f"https://api.xchanger.cn/device_platform/user/vehicle?id={uid}", headers=h)
    with urlopen(req, timeout=20, context=ssl.create_default_context()) as resp:
        v = json.loads(resp.read().decode("utf-8"))
    cars = v.get("list") or []
    print(f"[ok] 车辆 {len(cars)} 辆:")
    for c in cars:
        print("   ", json.dumps({k: c.get(k) for k in ("vin", "plateNo", "seriesName", "colorCode", "tboxPlatform")}, ensure_ascii=False))
    if not cars:
        sys.exit("!! 没有车辆记录")
    vin = cars[0].get("vin", "")
    Path("legacy_session.json").write_text(json.dumps(
        {"accessToken": at, "userId": uid, "vin": vin, "car": cars[0]}, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"[ok] VIN={vin} 已保存 → legacy_session.json")

    # 车况（只读）
    req = Request(f"https://api.xchanger.cn/geelyTCAccess/tcservices/vehicle/status/{vin}?userId={uid}&latest=false&target=more%2Cbasic",
                  headers={**h, "Accept": "application/json;responseformat=3"})
    with urlopen(req, timeout=25, context=ssl.create_default_context()) as resp:
        st = json.loads(resp.read().decode("utf-8"))
    print("[车况]", json.dumps(st, ensure_ascii=False)[:800])

    # 用新协议 token 查能力清单（需 VIN）
    try:
        s = need_session()
        r = A.request("POST", "/api/v1/usp/vehicle-ability/query", body={"clientType": "ANDROID", "vin": vin}, token=s["token"])
        print("[能力清单]", json.dumps(r, ensure_ascii=False)[:1000])
    except Exception as e:
        print("[能力清单] 跳过:", e)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    {"login": cmd_login, "probe": cmd_probe, "refresh": cmd_refresh, "legacy": cmd_legacy}.get(cmd, lambda: print(__doc__))()
