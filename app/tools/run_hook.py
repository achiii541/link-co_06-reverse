# run_hook.py — spawn 官方 App + okhttp hook，抓网络请求（带防冻结心跳）
import frida, sys, time, subprocess

TH = 'adb-fe9dac86-ATDcpD._adb-tls-connect._tcp'

def poke():
    subprocess.run(['adb', '-s', TH, 'shell', 'input', 'keyevent', 'KEYCODE_WAKEUP'],
                   capture_output=True)
    subprocess.run(['adb', '-s', TH, 'shell', 'input', 'swipe', '540', '1500', '540', '1400', '200'],
                   capture_output=True)

dev = frida.get_device_manager().add_remote_device('127.0.0.1:27042')
pid = dev.spawn(['com.lynkco.customer'])
print('[*] spawned pid', pid)
session = dev.attach(pid)
script = session.create_script(open(r'D:\interestingThing\myLk06\tools\hook_okhttp.js', encoding='utf-8').read())
out = open(r'D:\interestingThing\myLk06\tools\hook_out.txt', 'w', encoding='utf-8')

def on_message(msg, data):
    if msg['type'] == 'send':
        line = msg['payload']
        print(line[:400])
        out.write(line + '\n')
        out.flush()
    elif msg['type'] == 'error':
        print('ERR:', str(msg.get('description', ''))[:300])
        out.write('ERR: ' + str(msg) + '\n')
        out.flush()

script.on('message', on_message)
script.load()
dev.resume(pid)
print('[*] resumed，抓 120 秒……')
start = time.time()
while time.time() - start < 120:
    time.sleep(12)
    poke()
session.detach()
out.close()
print('[*] done')
