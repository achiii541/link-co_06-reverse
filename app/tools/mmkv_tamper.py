#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""MMKV 篡改 v3：追加模式（last-writer-wins 保证生效）"""
import os, sys, struct, zlib, shutil, base64, json, time

BASE = os.path.dirname(os.path.abspath(__file__))
BIN = os.path.join(BASE, 'MOD_LOGIN_now.bin')
CRC = os.path.join(BASE, 'MOD_LOGIN_now.crc')

def rdvarint(buf, pos):
    val = 0; shift = 0
    while True:
        b = buf[pos]; pos += 1
        val |= (b & 0x7F) << shift
        if b < 0x80: return val, pos
        shift += 7

def wrvarint(val):
    out = b''
    while True:
        b = val & 0x7F; val >>= 7
        if val: out += bytes([b | 0x80])
        else: return out + bytes([b])

def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else 'check'
    buf = open(BIN, 'rb').read()
    crcrec = open(CRC, 'rb').read()
    actual = struct.unpack('<I', buf[:4])[0]
    crc_stored = struct.unpack('<I', crcrec[:4])[0]
    crc_calc = zlib.crc32(buf[4:4+actual]) & 0xFFFFFFFF
    print(f'actual={actual} crc {"MATCH" if crc_stored==crc_calc else "MISMATCH"}')
    if crc_stored != crc_calc:
        print('!! crc 不匹配，先确认文件新鲜度'); return

    # 定位当前 JWT（数据区第一个 ACCESS_TOKEN 完整值）
    pos = 8
    end = 4 + actual
    jwt = None
    while pos < end:
        klen, p1 = rdvarint(buf, pos)
        key = buf[p1:p1+klen]
        vlen, p2 = rdvarint(buf, p1+klen)
        val = buf[p2:p2+vlen]
        if b'ACCESS_TOKEN' in key and vlen > 100:
            # value = varint(strlen)+str
            slen, sp = rdvarint(val, 0)
            jwt = val[sp:sp+slen].decode()
            break
        pos = p2 + vlen
    if not jwt:
        print('!! 未找到 JWT'); return
    p = jwt.split('.')[1]; p += '=' * (-len(p) % 4)
    payload = json.loads(base64.urlsafe_b64decode(p))
    print(f'JWT exp={payload["exp"]} ({time.strftime("%m-%d %H:%M", time.localtime(payload["exp"]))}) now={int(time.time())}')

    if cmd != 'apply': return

    exp_new = int(time.time()) - 3600
    s_old = str(payload['exp']); s_new = str(exp_new)
    if len(s_old) != len(s_new):
        s_new = s_new.rjust(len(s_old), '0')  # 保长度：高位补 0（1970 年附近，必然已过期）
        exp_new = int(s_new)
    p = jwt.split('.')[1]; p += '=' * (-len(p) % 4)
    text = base64.urlsafe_b64decode(p).decode()
    new_text = text.replace(s_old, s_new, 1)
    assert new_text != text, 'exp 数字在 payload 中未找到'
    newp = base64.urlsafe_b64encode(new_text.encode()).decode().rstrip('=')
    tampered = jwt.split('.')[0] + '.' + newp + '.' + jwt.split('.')[2]
    # 保长度校验（位数相同时 b64 长度必然一致）
    if len(tampered) != len(jwt):
        print(f'!! 长度差异 {len(jwt)} vs {len(tampered)}，改用追加条目方式处理（append 本身已兼容变长）')

    # 追加条目：[klen varint][key][vlen varint][value]，value = [varint strlen][jwt]
    key_b = b'MODULE_LOGIN_ACCESS_TOKEN'
    val_b = wrvarint(len(tampered.encode())) + tampered.encode()
    entry = wrvarint(len(key_b)) + key_b + wrvarint(len(val_b)) + val_b
    data = bytearray(buf[4:4+actual]) + entry
    new_actual = len(data)
    newbuf = bytearray(struct.pack('<I', new_actual)) + data + buf[4+actual:]
    crc_new = zlib.crc32(bytes(newbuf[4:4+new_actual])) & 0xFFFFFFFF
    newcrc = bytearray(crcrec)
    newcrc[0:4] = struct.pack('<I', crc_new)
    newcrc[4:8] = struct.pack('<I', new_actual)

    shutil.copy(BIN, os.path.join(BASE, 'MOD_LOGIN.bak.bin'))
    shutil.copy(CRC, os.path.join(BASE, 'MOD_LOGIN.bak.crc'))
    open(os.path.join(BASE, 'MOD_LOGIN_new.bin'), 'wb').write(bytes(newbuf))
    open(os.path.join(BASE, 'MOD_LOGIN_new.crc'), 'wb').write(bytes(newcrc))
    print(f'✓ 生成完成（备份 .bak） exp {payload["exp"]} → {exp_new}')

if __name__ == '__main__':
    main()
