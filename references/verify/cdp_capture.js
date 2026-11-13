// cdp_capture.js —— 挂上领克App的WebView调试口，捕获网络请求（自用研究）
const http = require('http');
const fs = require('fs');
const WebSocket = require('ws');

const DURATION = parseInt(process.argv[2] || '120', 10) * 1000;

function getList() {
  return new Promise((resolve, reject) => {
    http.get('http://127.0.0.1:9222/json/list', res => {
      let d = '';
      res.on('data', c => d += c);
      res.on('end', () => resolve(JSON.parse(d)));
    }).on('error', reject);
  });
}

(async () => {
  const pages = (await getList()).filter(p => p.type === 'page');
  console.log(`发现 ${pages.length} 个可检视页面，全部挂载监听...`);
  const SKIP = /\.(png|jpg|jpeg|gif|webp|css|woff2?|ttf|svg|ico|mp4)/i;
  const seen = new Set();
  const log = [];

  for (const p of pages) {
    const ws = new WebSocket(p.webSocketDebuggerUrl, {perMessageDeflate: false});
    ws.on('open', () => {
      ws.send(JSON.stringify({id: 1, method: 'Network.enable'}));
      console.log(`[已挂载] "${p.title || '(空)'}" ${p.url.slice(0, 60)}`);
    });
    ws.on('error', () => {});
    ws.on('message', m => {
      let msg;
      try { msg = JSON.parse(m); } catch { return; }
      if (msg.method === 'Network.requestWillBeSent') {
        const r = msg.params.request;
        if (SKIP.test(r.url)) return;
        const key = r.method + ' ' + r.url;
        if (seen.has(key)) return;
        seen.add(key);
        const entry = {url: r.url, method: r.method, headers: r.headers, postData: r.postData || null};
        log.push(entry);
        console.log(`\n[REQ] ${r.method} ${r.url}`);
        if (r.postData) console.log('  BODY: ' + String(r.postData).slice(0, 600));
        for (const k of Object.keys(r.headers || {})) {
          if (/sign|token|secret|key|security|x-ca|appcode|vin/i.test(k))
            console.log(`  ${k}: ${String(r.headers[k]).slice(0, 220)}`);
        }
      }
      if (msg.method === 'Network.responseReceived') {
        const r = msg.params.response;
        if (SKIP.test(r.url) || seen.has('R:' + r.url)) return;
        seen.add('R:' + r.url);
        console.log(`  [RESP ${r.status}] ${r.url.slice(0, 140)}`);
      }
    });
  }

  setTimeout(() => {
    fs.writeFileSync(__dirname + '/cdp_capture_log.json', JSON.stringify(log, null, 1));
    console.log(`\n== 捕获 ${log.length} 条唯一请求，已存 cdp_capture_log.json，退出 ==`);
    process.exit(0);
  }, DURATION);
  console.log(`监听 ${DURATION / 1000} 秒，请在手机上操作：下拉刷新车控页 / 切换页面...\n`);
})();
