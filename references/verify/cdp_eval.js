// cdp_eval.js —— 在领克App的uni-app bridge页里枚举JS桥接环境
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

function evalInPage(wsUrl, expr) {
  return new Promise((resolve) => {
    const ws = new WebSocket(wsUrl, {perMessageDeflate: false});
    const id = 1;
    const timer = setTimeout(() => { try { ws.close(); } catch {} resolve('(timeout)'); }, 8000);
    ws.on('open', () => {
      ws.send(JSON.stringify({id, method: 'Runtime.evaluate', params: {expression: expr, returnByValue: true}}));
    });
    ws.on('error', () => { clearTimeout(timer); resolve('(ws error)'); });
    ws.on('message', m => {
      let msg;
      try { msg = JSON.parse(m); } catch { return; }
      if (msg.id === id && msg.result) {
        clearTimeout(timer);
        try { ws.close(); } catch {}
        resolve(msg.result.result ? msg.result.result.value : JSON.stringify(msg.result));
      }
    });
  });
}

(async () => {
  const pages = (await getList()).filter(p => p.type === 'page' && p.url.includes('bridge'));
  console.log(`bridge 页: ${pages.length} 个`);
  const EXPR = `JSON.stringify((function(){
    var r = {};
    r.href = location.href;
    r.windowKeys = Object.getOwnPropertyNames(window).filter(function(k){return /plus|uni|bridge|native|weex|xhr|request|api|lynk/i.test(k)});
    r.plusType = typeof plus; r.uniType = typeof uni;
    try { r.plusKeys = typeof plus === 'object' && plus ? Object.keys(plus).slice(0,40) : null; } catch(e) { r.plusKeys = 'err:'+e.message; }
    try { r.uniKeys = typeof uni === 'object' && uni ? Object.keys(uni).slice(0,40) : null; } catch(e) { r.uniKeys = 'err:'+e.message; }
    try { r.xhrOpen = XMLHttpRequest.prototype.open.toString().slice(0,200); } catch(e) {}
    try { r.docState = document.readyState; } catch(e) {}
    return r;
  })())`;
  for (const p of pages) {
    const out = await evalInPage(p.webSocketDebuggerUrl, EXPR);
    console.log(`\n===== ${p.url} =====`);
    console.log(out);
  }
  process.exit(0);
})();
