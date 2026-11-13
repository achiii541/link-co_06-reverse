#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# 用破解的gricSecret计算全新签名，请求06实时车况（自用研究）
import json, hmac, hashlib, base64, time, uuid
from urllib.request import Request, urlopen

SECRET = open(r"C:\Users\PC\Desktop\fifa\lynk_car_control\gricSecret.txt").read().strip()
import re
MMKV = open(r"C:\Users\PC\Desktop\fifa\linkco\mi10s_extract\files\mmkv\MOD_LOGIN", "rb").read()
JWT = re.search(rb"(eyJ[A-Za-z0-9+/_-]{50,}\.[A-Za-z0-9+/_-]{50,}\.[A-Za-z0-9+/_-]{50,})", MMKV).group(1).decode()
VIN = "L6T7622ZXNF077355"

def gric_sign(method, path, headers, query="", body=""):
    """X-SIGNATURE v2.1: HMAC-SHA256(secret, STS)，STS行序按geely_gric.py作者实现"""
    lh = {k.lower(): v for k, v in headers.items()}
    lines = []
    if lh.get("accept-language"):
        lines.append("accept-language:" + lh["accept-language"])
    if lh.get("authorization"):
        lines.append("authorization:" + lh["authorization"])
    for k in sorted(k for k in lh if k.startswith("x-") and k != "x-signature"):
        lines.append(f"{k}:{lh[k]}")
    if body:
        import hashlib as _h
        lines.append(base64.b64encode(_h.md5(body.encode()).digest()).decode())
    if query:
        lines.append(query)
    lines.append(method.upper())
    lines.append(path)
    sts = "\n".join(lines).encode()
    return base64.b64encode(hmac.new(SECRET.encode(), sts, hashlib.sha256).digest()).decode()

def gric_get(host, path, query=""):
    headers = {
        "X-TENANT-ID": "LYNKCO", "X-PLATFORM": "Android", "X-SALES-PLATFORM": "LYNKCO",
        "X-DEVICE-BRAND": "xiaomi", "X-DEVICE-MODEL": "M2102J2SC",
        "X-DEVICE-OS-VERSION": "Android 13 (API 33)", "X-APP-VERSION": "4.2.9",
        "X-APP-ID": "GEELYCNCH001M0001", "ACCEPT": "application/json; charset=UTF-8",
        "ACCEPT-LANGUAGE": "zh_CN",
        "AUTHORIZATION": JWT,
        "X-DEVICE-ID": "a0fecfde-af37-4bee-b646-fd96ad5cae5a",
        "X-TIMESTAMP": str(int(time.time() * 1000)),
        "X-API-SIGNATURE-VERSION": "2.1",
        "X-API-SIGNATURE-NONCE": str(uuid.uuid4()),
        "X-VEHICLE-BRAND": "LYNKCO", "X-TSP-PLATFORM": "2",
    }
    from base64 import b64encode as b64e
    key = b"2cd8bafdd1c4789a"; iv = b"765a61ce8a29a2e1"
    d = VIN.encode(); pad = 16 - len(d) % 16
    from Crypto.Cipher import AES
    enc = b64e(AES.new(key, AES.MODE_CBC, iv).encrypt(d + bytes([pad]) * pad)).decode()
    headers["X-VEHICLE-IDENTIFIER"] = enc
    headers["X-VEHICLE-SERIES"] = "QlgxMS1BMQ=="
    from urllib.parse import urlparse
    p = urlparse(path)
    full_path = p.path + (("?" + p.query) if p.query else "")
    headers["X-SIGNATURE"] = gric_sign("GET", p.path, headers, query=p.query)
    url = host + path
    from urllib.request import Request, urlopen
    import ssl
    req = Request(url, headers=headers, method="GET")
    try:
        with urlopen(req, timeout=30, context=ssl.create_default_context()) as r:
            return r.status, r.read().decode("utf-8", "replace")
    except Exception as e:
        msg = ""
        if hasattr(e, "read"):
            try: msg = e.read().decode("utf-8", "replace")[:400]
            except Exception: pass
        return getattr(e, "code", 0), msg or type(e).__name__

st, body = gric_get("https://gric-hf-api.geely.com", "/ms-vehicle-status/api/v2.0/vehicle/status/latest", "latest=&target=new")
print(f"[车辆实时状态] {st}")
print(body[:1800])
print()
st, body = gric_get("https://gric-api.geely.com", "/ms-vehicle-core/api/v1.0/vehicle/favorite-vehicles")
print(f"[车辆列表] {st}")
print(body[:500])
