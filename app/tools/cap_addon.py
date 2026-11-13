# cap_addon.py — 抓 access-code/get-token 请求头落盘
import json
from mitmproxy import http

OUT = r'D:\interestingThing\myLk06\tools\accesscode_capture.jsonl'

def response(flow: http.HTTPFlow):
    url = flow.request.url
    if any(k in url for k in ('access-code', 'get/token', 'oauth')):
        rec = {
            'url': url,
            'method': flow.request.method,
            'headers': dict(flow.request.headers),
            'body': flow.request.get_text() if flow.request.content else '',
            'status': flow.response.status_code if flow.response else 0,
            'resp': (flow.response.get_text()[:600] if flow.response else ''),
        }
        with open(OUT, 'a', encoding='utf-8') as f:
            f.write(json.dumps(rec, ensure_ascii=False) + '\n')
        print('[CAPTURED]', flow.request.method, url[:120])

def request(flow: http.HTTPFlow):
    host = flow.request.host
    if 'lynkco' in host or 'geely' in host:
        print('[traffic]', flow.request.method, host + flow.request.path[:80])
