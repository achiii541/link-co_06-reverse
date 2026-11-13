import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/appauth.dart';
import '../core/token.dart';
import 'sso_web_page.dart';

const bg = Color(0xFF000000);
const cardC = Color(0xFF1A1A1E);
const cardC2 = Color(0xFF202026);
const borderC = Color(0xFF2A2A30);
const textPri = Color(0xFFF5F5F7);
const textSec = Color(0xFF8E8E93);
const textTri = Color(0xFF636366);
const accentC = Color(0xFF9EB1C7);
const redC = Color(0xFFC76A6A);

/// 登录页：两种模式
/// - 短信登录（默认）：手机号 → 极验滑块（内嵌 WebView，官方 GeeTest V4）→ 短信码
/// - 密码登录：账号 + 密码 → 老协议会话（无验证码，无短信，纯自主）
class LoginPage extends StatefulWidget {
  final TokenStore tokens;
  final VoidCallback onLoggedIn;
  const LoginPage({super.key, required this.tokens, required this.onLoggedIn});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _mobileCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _pwdCtrl = TextEditingController();
  String _stage = 'input'; // input | captcha | code | busy
  bool _pwdMode = false; // 密码登录模式
  bool _pwdPending = false; // 滑块完成后走密码登录
  String _status = '';
  int _countdown = 0;

  bool get _mobileValid {
    final m = _mobileCtrl.text.trim();
    return m.length == 11 && m.startsWith('1') && int.tryParse(m) != null;
  }

  bool get _pwdValid =>
      _mobileValid && _pwdCtrl.text.trim().length >= 6;

  Future<void> _startCaptcha() async {
    setState(() { _stage = 'captcha'; _status = ''; });
  }

  /// 滑块结果 → 服务端校验 → certifyId → 分流（短信/密码）
  Future<void> _onCaptchaResult(Map<String, dynamic> v) async {
    setState(() { _stage = 'busy'; _status = '极验通过，服务端校验中…'; });
    try {
      final certify = await AppAuth.geetestValidate(
        lotNumber: '${v['lot_number'] ?? ''}',
        captchaOutput: '${v['captcha_output'] ?? ''}',
        passToken: '${v['pass_token'] ?? ''}',
        genTime: '${v['gen_time'] ?? ''}',
      );
      if (_pwdPending) {
        setState(() { _stage = 'busy'; _status = '密码登录中…'; });
        await widget.tokens.loginWithPassword(
            _mobileCtrl.text.trim(), _pwdCtrl.text.trim(), certify);
        setState(() => _status = '密码登录成功');
        widget.onLoggedIn();
        if (mounted) Navigator.of(context).pop(true);
      } else {
        setState(() { _status = '正在发送短信…'; });
        await widget.tokens.sendSms(_mobileCtrl.text.trim(), certify);
        setState(() { _stage = 'code'; _countdown = 60; _status = '验证码已发送'; });
        _tick();
      }
    } catch (e) {
      setState(() { _stage = _pwdPending ? 'pwd' : 'input'; _status = '失败：$e'; });
    }
  }

  void _tick() {
    Future.delayed(const Duration(seconds: 1), () async {
      if (!mounted) return;
      if (_countdown > 1) {
        setState(() => _countdown -= 1);
        _tick();
      } else {
        setState(() => _countdown = 0);
      }
    });
  }

  Future<void> _login() async {
    final code = _codeCtrl.text.trim();
    if (code.length < 4) {
      setState(() => _status = '请输入短信验证码');
      return;
    }
    setState(() { _stage = 'busy'; _status = '登录中…'; });
    try {
      final deviceId = AppAuth.officialDevId;
      await widget.tokens.loginWithSms(_mobileCtrl.text.trim(), code, deviceId);
      setState(() => _status = '登录成功');
      widget.onLoggedIn();
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() { _stage = 'code'; _status = '$e'; });
    }
  }

  /// 密码模式：滑块完成后走 app-services 密码登录（AES 加密 + challenge）
  void _startPasswordFlow() {
    if (!_mobileValid || _pwdCtrl.text.trim().length < 6) {
      setState(() => _status = '请输入手机号和密码（密码至少6位）');
      return;
    }
    setState(() { _pwdPending = true; _stage = 'captcha'; _status = ''; });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        title: const Text('登录领克账号'),
        backgroundColor: bg,
      ),
      body: _stage == 'captcha'
          ? _CaptchaWebView(onResult: _onCaptchaResult, onCancel: () => setState(() => _stage = 'input'))
          : Padding(
              padding: const EdgeInsets.all(20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(child: _modeTab('短信登录', _stage != 'pwd',
                      () => setState(() { _stage = 'input'; _status = ''; }))),
                ]),
                const SizedBox(height: 18),
                _field('手机号', _mobileCtrl,
                    enabled: _stage != 'busy',
                    keyboardType: TextInputType.phone,
                    maxLength: 11),
                const SizedBox(height: 14),
                if (_stage == 'code') ...[
                  Row(children: [
                    Expanded(child: _field('短信验证码', _codeCtrl,
                        keyboardType: TextInputType.number, maxLength: 6)),
                    const SizedBox(width: 12),
                    TextButton(
                      onPressed: _countdown > 0 ? null : _startCaptcha,
                      child: Text(_countdown > 0 ? '${_countdown}s' : '重新发送',
                          style: const TextStyle(color: accentC)),
                    ),
                  ]),
                  const SizedBox(height: 18),
                  FilledButton(
                    style: FilledButton.styleFrom(
                        backgroundColor: accentC,
                        padding: const EdgeInsets.symmetric(vertical: 14)),
                    onPressed: _stage == 'busy' ? null : _login,
                    child: const Text('登 录', style: TextStyle(color: Colors.black, fontSize: 16)),
                  ),
                ] else if (_stage == 'pwd') ...[
                  const SizedBox(height: 14),
                  _field('账号密码（领克App密码）', _pwdCtrl,
                      enabled: true, obscure: true),
                  const SizedBox(height: 18),
                  FilledButton(
                    style: FilledButton.styleFrom(
                        backgroundColor: accentC,
                        padding: const EdgeInsets.symmetric(vertical: 14)),
                    onPressed: (_stage == 'pwd' && _mobileValid && _pwdCtrl.text.trim().length >= 6)
                        ? _startPasswordFlow
                        : null,
                    child: const Text('滑块验证后密码登录', style: TextStyle(color: Colors.black, fontSize: 16)),
                  ),
                ] else ...[
                  const SizedBox(height: 18),
                  FilledButton(
                    style: FilledButton.styleFrom(
                        backgroundColor: accentC,
                        padding: const EdgeInsets.symmetric(vertical: 14)),
                    onPressed: (_stage == 'input' && _mobileValid) ? _startCaptcha : null,
                    child: const Text('获取验证码', style: TextStyle(color: Colors.black, fontSize: 16)),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: accentC),
                        padding: const EdgeInsets.symmetric(vertical: 14)),
                    onPressed: () {
                      Navigator.of(context)
                          .push(MaterialPageRoute(
                              builder: (_) => const SsoWebViewPage()))
                          .then((_) => widget.onLoggedIn());
                    },
                    child: const Text('官方网页登录（推荐·支持所有账号）',
                        style: TextStyle(color: accentC)),
                  ),
                ],
                if (_status.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Text(_status, style: TextStyle(
                        color: _status.contains('失败') || _status.contains('错误') ? redC : textSec,
                        fontSize: 12)),
                  ),
                const Spacer(),
                const Text(
                  '· 短信登录：建立官方同款会话（30天自动续期）\n'
                  '· 密码登录：建立独立老协议会话（无验证码，自主续期）\n'
                  '· 凭证仅保存在本机，不会上传',
                  style: TextStyle(color: textTri, fontSize: 11, height: 1.6),
                ),
                const SizedBox(height: 10),
              ]),
            ),
    );
  }

  Widget _modeTab(String label, bool active, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: active ? cardC2 : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: active ? accentC : borderC),
        ),
        child: Text(label,
            textAlign: TextAlign.center,
            style: TextStyle(color: active ? accentC : textTri, fontSize: 13)),
      ),
    );
  }

  Widget _field(String hint, TextEditingController ctrl,
      {bool enabled = true, TextInputType? keyboardType, int maxLength = 20,
       bool obscure = false}) {
    return TextField(
      controller: ctrl,
      enabled: enabled,
      obscureText: obscure,
      keyboardType: keyboardType,
      maxLength: maxLength,
      onChanged: (_) => setState(() {}),
      style: const TextStyle(color: textPri, fontSize: 16),
      decoration: InputDecoration(
        counterText: '',
        hintText: hint,
        hintStyle: const TextStyle(color: textTri),
        filled: true,
        fillColor: cardC,
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: borderC)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: borderC)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: accentC)),
      ),
    );
  }
}

/// 极验 V4 滑块 WebView（与 lynkco_auth.py 同款页面，JS 桥回传结果）
class _CaptchaWebView extends StatefulWidget {
  final void Function(Map<String, dynamic>) onResult;
  final VoidCallback onCancel;
  const _CaptchaWebView({required this.onResult, required this.onCancel});

  @override
  State<_CaptchaWebView> createState() => _CaptchaWebViewState();
}

class _CaptchaWebViewState extends State<_CaptchaWebView> {
  String _html = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    String captchaId = AppAuth.geetestCaptchaId;
    String apiServer = AppAuth.geetestApi;
    String staticServer = '$AppAuth.geetestApi/www/js/';
    try {
      final cfg = await AppAuth.geetestConfig();
      if (AppAuth.ok(cfg) && cfg['data'] is Map) {
        final d = cfg['data'] as Map;
        captchaId = '${d['captchaId'] ?? captchaId}';
        apiServer = '${d['apiServer'] ?? apiServer}';
        staticServer = '${d['staticServer'] ?? staticServer}';
      }
    } catch (_) {}
    final html = _geetestHtml
        .replaceAll('__CAPTCHA_ID__', captchaId)
        .replaceAll('__API_SERVER__', apiServer)
        .replaceAll('__STATIC_SERVER__', staticServer);
    setState(() => _html = html);
  }

  @override
  Widget build(BuildContext context) {
    if (_html.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: accentC));
    }
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          TextButton(onPressed: widget.onCancel, child: const Text('取消', style: TextStyle(color: textSec))),
          const Expanded(
            child: Text('完成人机验证后自动发送短信',
                textAlign: TextAlign.center, style: TextStyle(color: textSec, fontSize: 12)),
          ),
          const SizedBox(width: 48),
        ]),
      ),
      Expanded(
        child: WebViewWidget(
          controller: WebViewController()
            ..setJavaScriptMode(JavaScriptMode.unrestricted)
            ..addJavaScriptChannel('LkCaptcha', onMessageReceived: (msg) {
              try {
                final v = jsonDecode(msg.message) as Map<String, dynamic>;
                if (v['ok'] == true) widget.onResult(v);
              } catch (_) {}
            })
            ..loadHtmlString(_html),
        ),
      ),
    ]);
  }
}

const _geetestHtml = '''<!DOCTYPE html>
<html lang="zh-CN">
<head>
  <meta charset="UTF-8"/>
  <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1"/>
  <style>
    body { margin:0; min-height:100vh; display:flex; align-items:center; justify-content:center;
      font-family:-apple-system,"PingFang SC",sans-serif; background:#0f1115; color:#e8e8e8; }
    .card { width:min(420px,92vw); padding:28px 24px 32px; border-radius:16px; background:#1a1d24; }
    h1 { font-size:18px; margin:0 0 8px; font-weight:600; }
    p { margin:0 0 18px; color:#9aa0a6; font-size:13px; }
    #box { min-height:50px; display:flex; justify-content:center; }
    #status { margin-top:16px; font-size:13px; color:#9aa0a6; word-break:break-all; }
    #status.ok { color:#3dd68c; }
    #status.err { color:#ff6b6b; }
    button { margin-top:14px; width:100%; height:44px; border:0; border-radius:10px;
      background:#1ef1c6; color:#131313; font-weight:600; }
    button:disabled { opacity:.5; }
    code { color:#1ef1c6; }
  </style>
  <script src="https://captcha4.geely.com/www/gt4.js"></script>
</head>
<body>
  <div class="card">
    <h1>完成人机验证</h1>
    <p>这是领克登录发短信前的 <code>GeeTest V4</code>，与官方 App 同一验证体系。</p>
    <div id="box"></div>
    <button id="btn" type="button" disabled>开始验证</button>
    <div id="status">准备中…</div>
  </div>
  <script>
    const CFG = { captchaId: '__CAPTCHA_ID__', apiServer: '__API_SERVER__', staticServer: '__STATIC_SERVER__' };
    const statusEl = document.getElementById('status');
    const btn = document.getElementById('btn');
    let captchaObj = null;

    function send(payload) {
      if (window.LkCaptcha && window.LkCaptcha.postMessage) {
        window.LkCaptcha.postMessage(JSON.stringify(payload));
        setStatus('验证成功，正在发送短信…', 'ok');
      }
    }
    function setStatus(m, c) { statusEl.className = c || ''; statusEl.textContent = m; }

    function boot() {
      if (typeof initGeetest4 !== 'function' && typeof initGeetest !== 'function') {
        const s = document.createElement('script');
        s.src = 'https://static.geetest.com/v4/gt4.js';
        s.onload = initCaptcha;
        s.onerror = () => setStatus('极验 SDK 加载失败，请检查网络', 'err');
        document.head.appendChild(s);
      } else { initCaptcha(); }
    }
    function initCaptcha() {
      const config = { captchaId: CFG.captchaId, product: 'bind', language: 'zho', protocol: 'https://' };
      if (CFG.apiServer) config.apiServers = [CFG.apiServer.replace(/\\/\$/, '')];
      if (CFG.staticServer) config.staticServers = [CFG.staticServer.replace(/\\/\$/, '')];
      const starter = typeof initGeetest4 === 'function' ? initGeetest4 : initGeetest;
      setStatus('正在初始化极验…');
      starter(config, function (captcha) {
        captchaObj = captcha;
        try { captcha.appendTo('#box'); } catch (e) {}
        setStatus('点击「开始验证」完成滑块');
        btn.disabled = false;
        captcha.onSuccess(function () {
          const v = captcha.getValidate() || {};
          send({ ok: true, captcha_id: v.captcha_id || CFG.captchaId,
            lot_number: v.lot_number, captcha_output: v.captcha_output,
            pass_token: v.pass_token, gen_time: v.gen_time });
        });
        captcha.onError(e => setStatus('极验错误: ' + JSON.stringify(e), 'err'));
        captcha.onClose(() => setStatus('验证被关闭，可重新点击'));
      });
    }
    btn.addEventListener('click', function () {
      if (!captchaObj) return;
      if (typeof captchaObj.showCaptcha === 'function') captchaObj.showCaptcha();
      else if (typeof captchaObj.verify === 'function') captchaObj.verify();
    });
    boot();
  </script>
</body>
</html>''';
