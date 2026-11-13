#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# 探测GRIC车控端点的参数格式（用无效参数让服务器报错，从错误信息反推正确格式）
import json, re, uuid, time, hmac, hashlib, base64
from urllib.request import Request, urlopen
from urllib.parse import urlparse
from base64 import b64encode as b64e
from Crypto.Cipher import AES

SECRET = open(r"C:\Users\PC\Desktop\fifa\lynk_car_control\gricSecret.txt").read().strip()
MMKV = open(r"C:\Users\PC\Desktop\fifa\linkco\mi10s_extract\files\mmkv\MOD_LOGIN", "rb").read()
JWT = re.search(rb"(eyJ[A-Za-z0-9+/_-]{50,}\.[A-Za-z0-9+/_-]{50,}\.[A-Za-z0-9+/_-]{50,})", MMKV).group(1).decode()
VIN = "L6T7622ZXNF077355"
HOST = "https://gric-hf-api.geely.com"

key = b"2cd8bafdd1c4789a"; iv = b"765a61ce8a29a2e1"
d = VIN.encode(); pad = 16 - len(d) % 16
XVI = b64e(AES.new(key, AES.MODE_CBC, iv).encrypt(d + bytes([pad]) * pad)).decode()

def gric_call(method, path, body=None):
    p = urlparse(path); q = p.query
    nonce = str(uuid.uuid4()); ts = str(int(time.time() * 1000))
    hdrs = {
        "accept-language": "zh_CN", "authorization": JWT,
        "x-api-signature-nonce": nonce, "x-api-signature-version": "2.1",
        "x-app-id": "GEELYCNCH001M0001", "x-app-version": "4.2.9",
        "x-device-brand": "xiaomi", "x-device-id": "a0fecfde-af37-4bee-b646-fd96ad5cae5a",
        "x-device-model": "M2102J2SC", "x-device-os-version": "Android 13 (API 33)",
        "x-platform": "Android", "x-sales-platform": "LYNKCO", "x-tenant-id": "LYNKCO",
        "x-timestamp": ts, "x-tsp-platform": "2", "x-vehicle-brand": "LYNKCO",
        "x-vehicle-identifier": XVI, "x-vehicle-series": "QlgxMS1BMQ==",
    }
    lines = []
    if hdrs.get("accept-language"): lines.append("accept-language:" + hdrs["accept-language"])
    if hdrs.get("authorization"): lines.append("authorization:" + hdrs["authorization"])
    for k in sorted(k for k in hdrs if k.startswith("x-") and k != "x-signature"):
        lines.append(f"{k}:{hdrs[k]}")
    if q: lines.append(q)
    lines.append(method.upper()); lines.append(p.path)
    if body:
        import hashlib as _h
        lines.append(base64.b64encode(_h.md5(body.encode()).digest()).decode())
    sig = base64.b64encode(hmac.new(SECRET.encode(), "\n".join(lines).encode(), hashlib.sha256).digest()).decode()
    h = {k.upper(): v for k, v in hdrs.items()}
    h["X-SIGNATURE"] = sig
    h["Accept"] = "application/json; charset=UTF-8"
    h["Content-Type"] = "application/json; charset=UTF-8"
    h["User-Agent"] = "okhttp/3.12.6"
    req = Request(HOST + path, data=body.encode() if body else None, headers=h, method=method)
    try:
        with urlopen(req, timeout=25) as r:
            return r.status, r.read().decode("utf-8", "replace")[:400]
    except Exception as e:
        msg = ""
        if hasattr(e, "read"):
            try: msg = e.read().decode("utf-8", "replace")[:400]
            except Exception: pass
        return getattr(e, "code", 0), msg or type(e).__name__

# 参数格式探测（全部用无效值，不触发真实指令）
PROBES = [
    ("control端点-空body", "POST", "/ms-remote-control/api/v1.0/remoteControl/control", "{}"),
    ("control端点-vin+serviceId", "POST", "/ms-remote-control/api/v1.0/remoteControl/control",
     json.dumps({"vin": VIN, "serviceId": "XXX", "command": "test"})),
    ("control端点-fineemb风格", "POST", "/ms-remote-control/api/v1.0/remoteControl/control",
     json.dumps({"command": "", "creator": "tc", "serviceId": "XXX", "timestamp": int(time.time()*1000), "userId": "3694882463269585268"})),
    ("jou/switch sendCommand", "POST", "/ms-remote-control/api/v1.0/remoteControl/jou/switch/sendCommand",
     json.dumps({"vin": VIN, "serviceId": "XXX"})),
    ("queryProcessResult无参对照", "GET", "/ms-remote-control/api/v1.0/remoteControl/queryProcessResult", None),
]
for label, method, path, body in PROBES:
    st, r = gric_call(method, path, body)
    print(f"[{label}] {st} {r[:300]}")
