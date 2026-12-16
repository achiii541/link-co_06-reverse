import 'dart:convert';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/appauth.dart';
import '../core/token.dart';
import 'sso_web_page.dart';
import 'theme.dart';

/// 登录页：两种模式
/// - 短信登录（默认）：手机号 → 极验滑块（内嵌 WebView，官方 GeeTest V4）→ 短信码
/// - 密码登录：账号 + 密码 → 实测可用后建立老协议会话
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

  bool _pwdMode = false; // false=短信登录 true=密码登录
  bool _showCaptcha = false; // 滑块 WebView
  bool _smsSent = false; // 短信已发送 → 展示验证码框
  bool _busy = false;
  String _busyText = '';
  bool _pwdPending = false; // 滑块完成后走密码登录
  bool _obscure = true;
  String _status = '';
  int _countdown = 0;

  bool get _mobileValid {
    final m = _mobileCtrl.text.trim();
    return m.length == 11 && m.startsWith('1') && int.tryParse(m) != null;
  }

  bool get _pwdValid => _mobileValid && _pwdCtrl.text.trim().length >= 6;

  void _toast(String s, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _status = s;
      if (error) _statusIsError = true;
    });
  }

  bool _statusIsError = false;

  Future<void> _openCaptchaForSms() async {
    if (!_mobileValid) return;
    setState(() {
      _pwdPending = false;
      _showCaptcha = true;
      _status = '';
    });
  }

  /// 密码模式：滑块完成后走 app-services 密码登录（AES 加密 + challenge）
  void _openCaptchaForPwd() {
    if (!_pwdValid) {
      _toast('请输入 11 位手机号和至少 6 位密码', error: true);
      return;
    }
    setState(() {
      _pwdPending = true;
      _showCaptcha = true;
      _status = '';
    });
  }

  /// 滑块结果 → 服务端校验 → certifyId → 分流（短信/密码）
  Future<void> _onCaptchaResult(Map<String, dynamic> v) async {
    setState(() {
      _showCaptcha = false;
      _busy = true;
      _busyText = '极验通过，服务端校验中…';
    });
    try {
      final certify = await AppAuth.geetestValidate(
        lotNumber: '${v['lot_number'] ?? ''}',
        captchaOutput: '${v['captcha_output'] ?? ''}',
        passToken: '${v['pass_token'] ?? ''}',
        genTime: '${v['gen_time'] ?? ''}',
      );
      if (_pwdPending) {
        setState(() => _busyText = '密码登录中…');
        await widget.tokens.loginWithPassword(_mobileCtrl.text.trim(), _pwdCtrl.text.trim(), certify);
        if (!mounted) return;
        setState(() => _busy = false);
        widget.onLoggedIn();
        Navigator.of(context).pop(true);
      } else {
        setState(() => _busyText = '正在发送短信…');
        await widget.tokens.sendSms(_mobileCtrl.text.trim(), certify);
        if (!mounted) return;
        setState(() {
          _busy = false;
          _smsSent = true;
          _countdown = 60;
          _status = '验证码已发送，请注意查收';
          _statusIsError = false;
        });
        _tick();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '失败：$e';
        _statusIsError = true;
      });
    }
  }

  void _tick() {
    Future.delayed(const Duration(seconds: 1), () {
      if (!mounted) return;
      if (_countdown > 1) {
        setState(() => _countdown -= 1);
        _tick();
      } else {
        setState(() => _countdown = 0);
      }
    });
  }

  Future<void> _loginWithSms() async {
    final code = _codeCtrl.text.trim();
    if (code.length < 4) {
      _toast('请输入短信验证码', error: true);
      return;
    }
    setState(() {
      _busy = true;
      _busyText = '登录中…';
      _status = '';
      _statusIsError = false;
    });
    try {
      final deviceId = AppAuth.officialDevId;
      await widget.tokens.loginWithSms(_mobileCtrl.text.trim(), code, deviceId);
      if (!mounted) return;
      setState(() => _busy = false);
      widget.onLoggedIn();
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '$e';
        _statusIsError = true;
      });
    }
  }

  void _switchMode(bool pwd) {
    if (_busy) return;
    setState(() {
      _pwdMode = pwd;
      _status = '';
      _statusIsError = false;
    });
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
        title: const Text('登录领克账号'),
      ),
      body: _showCaptcha
          ? _CaptchaWebView(
              onResult: _onCaptchaResult,
              onCancel: () => setState(() => _showCaptcha = false),
            )
          : SafeArea(
              top: false,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                physics: const BouncingScrollPhysics(),
                children: [
                  _hero(),
                  const SizedBox(height: 20),
                  _card(),
                  const SizedBox(height: 14),
                  _webLoginTile(),
                  const SizedBox(height: 18),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      '· 短信登录：建立官方同款会话（30 天自动续期）\n'
                      '· 密码登录：建立独立会话，无需短信\n'
                      '· 凭证仅保存在本机，不会上传',
                      style: TextStyle(color: AppColors.tertiary, fontSize: 12, height: 1.65),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _hero() => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF2E6B5A), Color(0xFF173A30)],
              ),
              borderRadius: BorderRadius.circular(15),
            ),
            child: const Icon(CupertinoIcons.car_fill, color: Colors.white, size: 26),
          ),
          const SizedBox(height: 16),
          const Text('登录后即可远程控制车辆', style: AppText.title),
          const SizedBox(height: 6),
          Text('使用领克账号手机号登录，凭证仅保存在本机，登录一次长期有效。',
              style: AppText.sub.copyWith(height: 1.4)),
        ]),
      );

  Widget _card() {
    return IosCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _segmented(),
        const SizedBox(height: 18),
        _field('手机号', _mobileCtrl,
            enabled: !_busy,
            keyboardType: TextInputType.phone,
            maxLength: 11,
            prefixIcon: CupertinoIcons.person,
            onChanged: (_) => setState(() {})),
        const SizedBox(height: 12),
        if (_pwdMode) ...[
          _field('账号密码（领克 App 密码）', _pwdCtrl,
              enabled: !_busy,
              obscure: _obscure,
              prefixIcon: CupertinoIcons.lock,
              suffix: IconButton(
                icon: Icon(_obscure ? CupertinoIcons.eye_slash : CupertinoIcons.eye,
                    size: 18, color: AppColors.tertiary),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
              onChanged: (_) => setState(() {})),
          const SizedBox(height: 16),
          PrimaryButton(
            _busy ? _busyText : '滑块验证后密码登录',
            icon: _busy ? null : CupertinoIcons.lock_shield,
            loading: _busy,
            onPressed: (_busy || !_pwdValid) ? null : _openCaptchaForPwd,
          ),
        ] else if (_smsSent) ...[
          _field('短信验证码', _codeCtrl,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              maxLength: 6,
              prefixIcon: CupertinoIcons.lock,
              onChanged: (_) => setState(() {})),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: PrimaryButton(
                _busy ? _busyText : '登录',
                loading: _busy,
                onPressed: _busy ? null : _loginWithSms,
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 104,
              child: SecondaryButton(
                _countdown > 0 ? '${_countdown}s 后重发' : '重新发送',
                onPressed: (_countdown > 0 || _busy) ? null : _openCaptchaForSms,
              ),
            ),
          ]),
        ] else ...[
          PrimaryButton(
            _busy ? _busyText : '获取验证码',
            icon: _busy ? null : CupertinoIcons.phone_fill,
            loading: _busy,
            onPressed: (_busy || !_mobileValid) ? null : _openCaptchaForSms,
          ),
          const SizedBox(height: 10),
          Text('验证前会先完成一次官方滑块校验，随后向手机号发送验证码',
              textAlign: TextAlign.center, style: AppText.caption.copyWith(color: AppColors.tertiary)),
        ],
        if (_status.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_status,
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: _statusIsError ? AppColors.red : AppColors.secondary,
                    fontSize: 12.5,
                    height: 1.4)),
          ),
      ]),
    );
  }

  Widget _segmented() => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: AppColors.fill, borderRadius: BorderRadius.circular(11)),
        child: Row(children: [
          Expanded(child: _segTab('短信登录', !_pwdMode, () => _switchMode(false))),
          Expanded(child: _segTab('密码登录', _pwdMode, () => _switchMode(true))),
        ]),
      );

  Widget _segTab(String label, bool active, VoidCallback onTap) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: active ? null : onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? AppColors.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: active
                ? [BoxShadow(color: Colors.black.withValues(alpha: .06), blurRadius: 6, offset: const Offset(0, 2))]
                : null,
          ),
          child: Text(label,
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: active ? AppColors.label : AppColors.secondary)),
        ),
      );

  Widget _field(String hint, TextEditingController ctrl,
      {bool enabled = true,
      TextInputType? keyboardType,
      int maxLength = 20,
      bool obscure = false,
      IconData? prefixIcon,
      Widget? suffix,
      ValueChanged<String>? onChanged}) {
    return TextField(
      controller: ctrl,
      enabled: enabled,
      obscureText: obscure,
      keyboardType: keyboardType,
      maxLength: maxLength,
      onChanged: onChanged,
      style: const TextStyle(color: AppColors.label, fontSize: 16),
      decoration: InputDecoration(
        counterText: '',
        hintText: hint,
        hintStyle: const TextStyle(color: AppColors.tertiary, fontSize: 15),
        filled: true,
        fillColor: AppColors.fill,
        prefixIcon: prefixIcon == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(left: 14, right: 8),
                child: Icon(prefixIcon, size: 17, color: AppColors.secondary),
              ),
        prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
        suffixIcon: suffix,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide.none),
        disabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(13),
            borderSide: const BorderSide(color: AppColors.accent, width: 1.4)),
      ),
    );
  }

  Widget _webLoginTile() => IosCard(
        padding: EdgeInsets.zero,
        child: SettingRow(
          icon: CupertinoIcons.globe,
          iconBg: AppColors.teal,
          title: '官方网页登录',
          value: '支持所有账号',
          showDivider: false,
          onTap: () {
            Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const SsoWebViewPage()))
                .then((_) => widget.onLoggedIn());
          },
          trailing: const Padding(
            padding: EdgeInsets.only(left: 4),
            child: Icon(CupertinoIcons.chevron_right, size: 15, color: AppColors.tertiary),
          ),
        ),
      );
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
      return const Center(child: CircularProgressIndicator(color: AppColors.accent));
    }
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        child: Row(children: [
          TextButton(
              onPressed: widget.onCancel,
              child: const Text('取消', style: TextStyle(color: AppColors.secondary))),
          const Expanded(
            child: Text('完成人机验证后自动继续',
                textAlign: TextAlign.center, style: TextStyle(color: AppColors.secondary, fontSize: 12.5)),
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
      font-family:-apple-system,"PingFang SC",sans-serif; background:#F2F2F7; color:#1C1C1E; }
    .card { width:min(420px,92vw); padding:28px 24px 30px; border-radius:22px; background:#fff; }
    h1 { font-size:19px; margin:0 0 8px; font-weight:700; }
    p { margin:0 0 18px; color:#6C6C70; font-size:13.5px; line-height:1.5; }
    #box { min-height:50px; display:flex; justify-content:center; }
    #status { margin-top:16px; font-size:13px; color:#6C6C70; word-break:break-all; }
    #status.ok { color:#34C759; }
    #status.err { color:#FF3B30; }
    button { margin-top:14px; width:100%; height:48px; border:0; border-radius:14px;
      background:#007AFF; color:#fff; font-weight:600; font-size:15px; }
    button:disabled { opacity:.4; }
    code { color:#007AFF; }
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
        setStatus('验证成功，正在继续…', 'ok');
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
