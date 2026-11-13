# run_mmkv_hook.py — spawn 官方 App，伪造 JWT 过期 + 内存扫 appsecret
import frida, time, subprocess, base64, os

TH = 'adb-fe9dac86-ATDcpD._adb-tls-connect._tcp'

def poke():
    subprocess.run(['adb', '-s', TH, 'shell', 'input', 'keyevent', 'KEYCODE_WAKEUP'], capture_output=True)
    subprocess.run(['adb', '-s', TH, 'shell', 'input', 'swipe', '540', '1500', '540', '1400', '200'], capture_output=True)

dev = frida.get_device_manager().add_remote_device('127.0.0.1:27042')
pid = dev.spawn(['com.lynkco.customer'])
print('[*] spawned', pid)
session = dev.attach(pid)
script = session.create_script(open(r'D:\interestingThing\myLk06\tools\hook_mmkv.js', encoding='utf-8').read())
outdir = r'D:\interestingThing\myLk06\tools'
done = {'flag': False}

def on_message(msg, data):
    if msg['type'] == 'send':
        p = msg['payload']
        if isinstance(p, dict):
            tag = p.get('tag')
            print('[msg]', tag, {k: v for k, v in p.items() if k != 'tag'})
            if tag == 'appsecret-found' and data:
                blob = base64.b64decode(data)
                open(os.path.join(outdir, 'appsecret_ctx.bin'), 'wb').write(blob)
                print('[!!!] appsecret 上下文已保存 appsecret_ctx.bin,', len(blob), 'bytes')
                done['flag'] = True
        else:
            print('[msg]', str(p)[:200])
    elif msg['type'] == 'error':
        print('[ERR]', str(msg.get('description', ''))[:300])

script.on('message', on_message)
script.load()
dev.resume(pid)
print('[*] resumed，运行 150 秒……')
start = time.time()
while time.time() - start < 210:
    time.sleep(12)
    poke()
    if done['flag'] and time.time() - start > 40:
        break
session.detach()
print('[*] done')
