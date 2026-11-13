#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# 用官方App的 prefs 凭证实测车辆接口（token来自登录态，自用研究）
import json, re, sys, time, uuid, hashlib, base64
from urllib.request import Request, urlopen

PREFS = r"C:\Users\PC\Desktop\fifa\linkco\mi10s_extract\shared_prefs\c_3694882463269585268_app_vars.xml"
VIN = "L6T7622ZXNF077355"

x = open(PREFS, encoding="utf-8").read()
TOKEN = re.search(r'name="user_business_token">([^<]+)', x).group(1)
UBID = re.search(r'name="user_business_id">([^<]+)', x).group(1)
UBSIG = re.search(r'name="user_business_sig">([^<]+)', x).group(1)
print(f"token: {TOKEN[:16]}… ({len(TOKEN)})  sig: {UBSIG[:16]}… ({len(UBSIG)})  uid: {UBID}")

AUTH_BASE = "https://app-services.lynkco.com.cn"
APPCODE = "3fa3314998bd4195a9fe2df3e85e6a12"
X_CA_KEY = "204644386"
X_CA_SECRET = b"QCl7udM3PB9cOIOwquwPglikFQnzJRsX"
TENANT_ID = "569001643002"

def ca_sign_headers(method, path_with_query, content_type="application/json", accept="*/*"):
    nonce = str(uuid.uuid4()); ts = str(int(time.time() * 1000))
    signed = {"X-Ca-Key": X_CA_KEY, "X-Ca-Nonce": nonce,
              "X-Ca-Signature-Method": "HmacSHA256", "X-Ca-Timestamp": ts}
    md5 = base64.b64encode(hashlib.md5(b"").digest()).decode()
    sts = "\n".join([method.upper(), accept, md5, content_type,
                     time.strftime("%a, %d %b %Y %H:%M:%S GMT", time.gmtime()),
                     f"x-ca-key:{X_CA_KEY}", f"x-ca-nonce:{nonce}", f"x-ca-timestamp:{ts}"])
    import hmac as _h
    sig = base64.b64encode(_h.new(X_CA_SECRET, sts.encode(), hashlib.sha256).digest()).decode()
    return {"X-Ca-Key": X_CA_KEY, "X-Ca-Nonce": nonce, "X-Ca-Signature-Method": "HmacSHA256",
            "X-Ca-Timestamp": ts, "X-Ca-Signature": sig,
            "X-Ca-Signature-Headers": "x-ca-key,x-ca-nonce,x-ca-timestamp"}

def probe(label, method, url, headers, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = Request(url, data=data, headers=headers, method=method)
    try:
        with urlopen(req, timeout=20) as resp:
            print(f"[{label}] {resp.status} {resp.read().decode('utf-8','replace')[:350]}")
    except Exception as e:
        msg = ""
        if hasattr(e, "read"):
            try: msg = e.read().decode("utf-8", "replace")[:350]
            except Exception: pass
        print(f"[{label}] {getattr(e,'code',0)} {msg or (type(e).__name__ + ' ' + str(e)[:80])}")

BASE = AUTH_BASE
common = {"Accept": "application/json", "Content-Type": "application/json; charset=utf-8",
          "tenantId": TENANT_ID, "User-Agent": "okhttp/4.9.3 LynkCo/4.2.9 (Android)"}
vheaders = {"vin": VIN}

# A组：token头组合
for name, extra in [
    ("A1 token头", {"token": TOKEN}),
    ("A2 Authorization Bearer", {"Authorization": f"Bearer {TOKEN}"}),
    ("A3 token+sig头", {"token": TOKEN, "sign": UBSIG, "user_business_sig": UBSIG}),
]:
    h = dict(common); h.update(extra); h.update(vheaders)
    probe(f"vehicleFile {name}", "POST", BASE + "/app/car/vehicleFile", h, {"vin": VIN})

# B组：ca签名 + token（模拟官方网关形态）
h = dict(common); h.update(ca_sign_headers("POST", "/app/car/vehicleFile"))
h.update({"Authorization": f"APPCODE {APPCODE}", "token": TOKEN, "use_security": "true"}); h.update(vheaders)
probe("vehicleFile ca+APPCODE+token", "POST", BASE + "/app/car/vehicleFile", h, {"vin": VIN})

# C组：uspAggregation + usp 在 app-services
for path in ["/api/v1/uspAggregation/queryVehicleState", "/api/v1/usp/vehicle-ability/query"]:
    h = dict(common); h.update({"token": TOKEN, "Authorization": f"APPCODE {APPCODE}"}); h.update(vheaders)
    probe(f"{path} APPCODE+token", "POST", BASE + path, h, {"clientType": 1, "vin": VIN} if "ability" in path else {"vin": VIN})

# D组：GRIC access-code（验证token在GRIC链路依然有效）
h = dict(common); h.update(ca_sign_headers("GET", "/auth/oauth2/access-code?scope=openid&state=vehiclenet"))
h.update({"Authorization": f"APPCODE {APPCODE}", "token": TOKEN})
probe("GRIC access-code", "GET", BASE + "/auth/oauth2/access-code?scope=openid&state=vehiclenet", h)
