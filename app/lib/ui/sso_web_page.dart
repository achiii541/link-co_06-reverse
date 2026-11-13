import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

const bg = Color(0xFF000000);
const cardC = Color(0xFF1A1A1E);
const textPri = Color(0xFFF5F5F7);
const textSec = Color(0xFF8E8E93);
const accentC = Color(0xFF9EB1C7);

/// 官方 SSO 网页登录（实验模式）：
/// WebView 加载 sso.lynkco.com 官方登录页（滑块/短信/密码全部由官方页面处理），
/// JS 注入截获登录接口响应（redirectUrl / code / token），落盘供兑换调试。
class SsoWebViewPage extends StatefulWidget {
  const SsoWebViewPage({super.key});

  @override
  State<SsoWebViewPage> createState() => _SsoWebViewPageState();
}

class _SsoWebViewPageState extends State<SsoWebViewPage> {
  late final WebViewController _controller;
  final List<String> _events = [];
  bool _hookInjected = false;

  void _log(String m) {
    debugPrint('[SSO] $m');
    if (mounted) {
      setState(() {
        _events.insert(0, '[${DateTime.now().toString().substring(11, 19)}] $m');
        if (_events.length > 30) _events.removeLast();
      });
    }
    _persist('[$m]');
  }

  Future<void> _persist(String line) async {
    try {
      final sp = await SharedPreferences.getInstance();
      final prev = sp.getString('sso_capture_log') ?? '';
      await sp.setString('sso_capture_log',
          line + '\n' + (prev.length > 40000 ? prev.substring(0, 40000) : prev));
    } catch (_) {}
  }

  static const _hookJs = '''
(function() {
  if (window.__lkHooked) return; window.__lkHooked = true;
  function report(tag, url, body) {
    try { window.LkCapture && window.LkCapture.postMessage(tag + '|' + url + '|' + body); } catch(e) {}
  }
  const origFetch = window.fetch;
  window.fetch = async function() {
    const resp = await origFetch.apply(this, arguments);
    try {
      const u = (arguments[0] && arguments[0].url) || arguments[0];
      const us = String(u);
      if (us.indexOf('login') !== -1 || us.indexOf('oauth') !== -1 || us.indexOf('code') !== -1) {
        const clone = resp.clone();
        clone.text().then(t => report('FETCH', us, t.substring(0, 6000)));
      }
    } catch (e) {}
    return resp;
  };
  const origOpen = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function(m, u) {
    this.__lkUrl = u; return origOpen.apply(this, arguments);
  };
  const origSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.send = function() {
    this.addEventListener('load', function() {
      try {
        const us = String(this.__lkUrl || '');
        if (us.indexOf('login') !== -1 || us.indexOf('oauth') !== -1 || us.indexOf('code') !== -1) {
          report('XHR', us, String(this.responseText).substring(0, 6000));
        }
      } catch (e) {}
    });
    return origSend.apply(this, arguments);
  };
})();
''';

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(
          'Mozilla/5.0 (Linux; Android 13; M2102J2SC) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36')
      ..addJavaScriptChannel('LkCapture', onMessageReceived: (msg) {
        final payload = msg.message;
        _log('CAPTURED: ${payload.length > 260 ? payload.substring(0, 260) : payload}');
        _persist('CAPTURED: $payload');
        // 关键内容单独落盘
        if (payload.contains('redirectUrl') || payload.contains('accessCode') || payload.contains('code')) {
          _persist('>>> KEY: $payload');
        }
      })
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (url) {
          if (!_hookInjected) {
            _controller.runJavaScript(_hookJs).catchError((_) {});
          }
          _log('pageStart: ${url.substring(0, url.length > 110 ? 110 : url.length)}');
        },
        onPageFinished: (url) {
          _controller.runJavaScript(_hookJs).catchError((_) {});
          _hookInjected = true;
          _log('pageDone: ${url.substring(0, url.length > 110 ? 110 : url.length)}');
        },
        onNavigationRequest: (req) {
          final url = req.url;
          if (url.contains('code=') || url.contains('accessCode') || url.startsWith('lynkco')) {
            _log('★ nav: ${url.substring(0, url.length > 200 ? 200 : url.length)}');
            _persist('CODE_URL: $url');
          }
          return NavigationDecision.navigate;
        },
      ))
      ..loadRequest(Uri.parse('https://sso.lynkco.com/customer/login'));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        title: const Text('官方网页登录'),
        backgroundColor: bg,
        actions: [
          IconButton(
            icon: const Icon(Icons.save_outlined, size: 20),
            tooltip: '复制捕获日志',
            onPressed: () async {
              final sp = await SharedPreferences.getInstance();
              await Clipboard.setData(
                  ClipboardData(text: sp.getString('sso_capture_log') ?? ''));
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    behavior: SnackBarBehavior.floating,
                    content: Text('捕获日志已复制到剪贴板')));
              }
            },
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('完成', style: TextStyle(color: accentC)),
          ),
        ],
      ),
      body: Column(children: [
        const Padding(
          padding: EdgeInsets.all(8),
          child: Text('在官方登录页完成登录（滑块/短信/密码均可）。\n登录成功后页面会自动跳转，凭证会被自动截获保存。',
              style: TextStyle(color: textSec, fontSize: 11)),
        ),
        Expanded(child: WebViewWidget(controller: _controller)),
        Container(
          height: 110,
          color: cardC,
          padding: const EdgeInsets.all(8),
          child: ListView(children: [
            for (final e in _events)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(e,
                    style: const TextStyle(color: textSec, fontSize: 10),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
              ),
          ]),
        ),
      ]),
    );
  }
}
