#!/bin/bash
# 一键提取领克登录态：root 小米10S → Windows 剪贴板
# 用法：在 Git Bash 里 ./pull_token.sh，然后拿起手机打开车控App（回前台自动导入）
set -e
cd "$(dirname "$0")"
TH=adb-fe9dac86-ATDcpD._adb-tls-connect._tcp   # 小米10S
PY=/d/workEnvironment/Python312/python.exe

adb -s $TH shell "su -c 'cat /data/data/com.lynkco.customer/files/mmkv/MOD_LOGIN'" > modlogin.tmp
"$PY" - << 'EOF' > jwt.tmp
import re, time, base64, json
raw = open('modlogin.tmp', 'rb').read()
cands = re.findall(rb'eyJ[A-Za-z0-9+/_-]{50,}\.[A-Za-z0-9+/_-]{50,}\.[A-Za-z0-9+/_-]{50,}', raw)
assert cands, 'MOD_LOGIN 里没有 JWT——官方App是否已登录？'
jwt = max(cands, key=len).decode()
p = jwt.split('.')[1]; p += '=' * (-len(p) % 4)
exp = json.loads(base64.urlsafe_b64decode(p))['exp']
left = (exp - time.time()) / 3600
assert left > 0, f'JWT 已过期 {-left:.1f} 小时，先打开官方App刷新登录再运行'
print(jwt)
EOF
cat jwt.tmp | clip
echo "✓ JWT（剩余 $(python - << 'E2'
import time, base64, json
jwt = open('jwt.tmp').read().strip()
p = jwt.split('.')[1]; p += '=' * (-len(p) % 4)
print(f"{(json.loads(base64.urlsafe_b64decode(p))['exp']-time.time())/3600:.0f}")
E2
) 小时有效）已复制到剪贴板 → 拿起手机打开「领克06车控」即自动导入"
rm -f modlogin.tmp jwt.tmp
