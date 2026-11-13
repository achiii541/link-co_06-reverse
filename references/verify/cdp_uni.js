// cdp_uni.js —— 通过官方App自己的 uni.request 管线发请求（自动带它的签名）
const http = require('http');
const WebSocket = require('ws');

function getList() {
  return new Promise((resolve, reject) => {
    http.get('http://127.0.0.1:9222/json/list', res => {
      let d = '';
      res.on('data', c => d += c);
      res.on('end', () => resolve(JSON.parse(d)));
    }).on('error', reject);
  });
}

function evalInPage(wsUrl, expr, timeoutMs = 15000) {
  return new Promise((resolve) => {
    const ws = new WebSocket(wsUrl, {perMessageDeflate: false});
    let id = 0;
    const send = (method, params) => { id++; ws.send(JSON.stringify({id, method, params})); return id; };
    const pending = new Map();
    const timer = setTimeout(() => { try { ws.close(); } catch {} resolve('(timeout)'); }, timeoutMs);
    ws.on('open', () => {
      send('Runtime.enable');
      const eid = send('Runtime.evaluate', {expression: expr, returnByValue: true, awaitPromise: true});
      pending.set(eid, true);
    });
    ws.on('error', () => { clearTimeout(timer); resolve('(ws error)'); });
    ws.on('message', m => {
      let msg;
      try { msg = JSON.parse(m); } catch { return; }
      if (msg.id && pending.has(msg.id) && msg.result) {
        clearTimeout(timer);
        try { ws.close(); } catch {}
        resolve(msg.result.exceptionDetails
          ? '(exception) ' + JSON.stringify(msg.result.exceptionDetails).slice(0, 300)
          : (msg.result.result ? msg.result.result.value : JSON.stringify(msg.result)));
      }
    });
  });
}

const mask = s => String(s).replace(/(bearer|[A-Za-z0-9]{8})[A-Za-z0-9\-._]{10,}/gi, (m) => m.slice(0, 14) + '…');

(async () => {
  const pages = (await getList()).filter(p => p.type === 'page' && p.url.includes('bridge'));
  if (!pages.length) { console.log('无bridge页'); process.exit(1); }
  const wsUrl = pages[0].webSocketDebuggerUrl;

  // 1) 存储键清单
  const keys = await evalInPage(wsUrl, `JSON.stringify(uni.getStorageInfoSync())`);
  console.log('=== 本地存储 ===');
  console.log(mask(keys));

  // 2) 拦截器
  const itc = await evalInPage(wsUrl, `JSON.stringify((function(){ try { return Object.keys(uni.interceptors||{}); } catch(e){ return 'err:'+e.message } })())`);
  console.log('\n=== 已注册拦截器 ===');
  console.log(itc);

  // 3) 关键存储内容（脱敏）
  const kv = await evalInPage(wsUrl, `JSON.stringify((function(){
    var out = {};
    try { (uni.getStorageInfoSync().keys||[]).forEach(function(k){
      var v = uni.getStorageSync(k);
      if (v === '' || v === null) return;
      if (/token|user|car|vin|login/i.test(k)) out[k] = String(v).slice(0, 400);
    }); } catch(e){ out.err = e.message }
    return out;
  })())`);
  console.log('\n=== 关键存储内容（脱敏） ===');
  console.log(mask(kv));

  // 4) 用 uni.request 发车辆档案请求（走App自己的管线）
  const VIN = 'L6T7622ZXNF077355';
  const req = await evalInPage(wsUrl, `new Promise(function(resolve){
    uni.request({
      url: 'https://app-services.lynkco.com.cn/app/car/vehicleFile',
      method: 'POST',
      data: {vin: '${VIN}'},
      timeout: 15000,
      success: function(res){ resolve(JSON.stringify(res.statusCode) + ' :: ' + JSON.stringify(res.data).slice(0, 900)) },
      fail: function(err){ resolve('FAIL: ' + JSON.stringify(err).slice(0, 300)) }
    });
  })`, 20000);
  console.log('\n=== uni.request → vehicleFile ===');
  console.log(mask(req));

  process.exit(0);
})();
