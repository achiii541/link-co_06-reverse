import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'theme.dart';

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

  Future<void> _copyLog() async {
    final sp = await SharedPreferences.getInstance();
    await Clipboard.setData(ClipboardData(text: sp.getString('sso_capture_log') ?? ''));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('捕获日志已复制到剪贴板')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(CupertinoIcons.chevron_back, size: 24),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('官方网页登录'),
        actions: [
          IconButton(
            onPressed: _copyLog,
            tooltip: '复制捕获日志',
            icon: const Icon(CupertinoIcons.doc_on_doc, size: 20, color: AppColors.label),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('完成',
                style: TextStyle(color: AppColors.accent, fontSize: 16, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
      body: Column(children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Text('在官方登录页完成登录（滑块/短信/密码均可）。\n登录成功后页面会自动跳转，凭证会被自动截获保存。',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.secondary, fontSize: 12, height: 1.45)),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(18),
            ),
            clipBehavior: Clip.antiAlias,
            child: WebViewWidget(controller: _controller),
          ),
        ),
        Container(
          height: 104,
          margin: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
          ),
          child: _events.isEmpty
              ? const Center(child: Text('等待捕获日志…', style: AppText.caption))
              : ListView(children: [
                  for (final e in _events)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(e,
                          style: const TextStyle(color: AppColors.secondary, fontSize: 10),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ),
                ]),
        ),
      ]),
    );
  }
}
