import 'package:flutter/material.dart';

import '../core/appauth.dart';
import '../core/token.dart';

const bg = Color(0xFF000000);
const cardC = Color(0xFF1A1A1E);
const cardC2 = Color(0xFF202026);
const borderC = Color(0xFF2A2A30);
const textPri = Color(0xFFF5F5F7);
const textSec = Color(0xFF8E8E93);
const textTri = Color(0xFF636366);
const accentC = Color(0xFF9EB1C7);
const greenC = Color(0xFF7FB77E);
const orangeC = Color(0xFFD0A06A);
const redC = Color(0xFFC76A6A);

/// 账号页：资料 + 会话状态 + 登出
class AccountPage extends StatefulWidget {
  final TokenStore tokens;
  final VoidCallback onChanged;
  const AccountPage({super.key, required this.tokens, required this.onChanged});

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  String? _nickname;
  String? _avatar;
  String? _mobile;
  String? _gricExp;
  String _gricSource = '…';
  bool _ssoAlive = false;
  bool _busy = false;
  String _note = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final mobile = await widget.tokens.mobile;
    if (mounted) setState(() => _mobile = mobile);
    // 资料接口
    final sp = await widget.tokens.getAppToken();
    if (sp != null && sp.isNotEmpty) {
      try {
        final r = await AppAuth.userInfo(sp);
        if (AppAuth.ok(r) && r['data'] is Map) {
          final d = r['data'] as Map;
          if (mounted) {
            setState(() {
              _nickname = '${d['displayName'] ?? ''}';
              _avatar = '${d['avatarUrl'] ?? ''}';
            });
          }
        }
      } catch (_) {}
    }
    // GRIC JWT 状态
    final jwt = await widget.tokens.currentJwt();
    if (mounted) setState(() => _gricExp = TokenStore.expiryLabel(jwt));
    final src = await widget.tokens.gricSource();
    if (mounted) setState(() => _gricSource = src);
    final alive = await widget.tokens.hasSsoSession();
    if (mounted) setState(() => _ssoAlive = alive);
  }

  Future<void> _manualRefresh() async {
    setState(() { _busy = true; _note = '续期中…'; });
    final ok = await widget.tokens.refreshSsoSession();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = ok ? '会话已续期' : '续期失败（refreshToken 可能已失效，请重新登录）';
    });
    await _load();
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: cardC,
        title: const Text('退出登录', style: TextStyle(color: textPri)),
        content: const Text('将清除本机的 SSO 登录凭证。车控页仍可用 root/内置 token。',
            style: TextStyle(color: textSec)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: redC),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('退出', style: TextStyle(color: Colors.black)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.tokens.logoutSso();
    widget.onChanged();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(title: const Text('账号'), backgroundColor: bg),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 资料
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(color: cardC, borderRadius: BorderRadius.circular(18)),
            child: Row(children: [
              ClipOval(
                child: (_avatar != null && _avatar!.isNotEmpty)
                    ? Image.network(_avatar!, width: 56, height: 56, fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => _avatarPlaceholder())
                    : _avatarPlaceholder(),
              ),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_nickname ?? _mobile ?? '…',
                    style: const TextStyle(color: textPri, fontSize: 17, fontWeight: FontWeight.w600)),
                if (_nickname != null && _mobile != null)
                  Padding(padding: const EdgeInsets.only(top: 3),
                      child: Text(_mobile!, style: const TextStyle(color: textTri, fontSize: 12))),
              ])),
            ]),
          ),
          const SizedBox(height: 14),
          // SSO 会话
          _card('SSO 登录会话', [
            _kv('状态', _ssoAlive ? '已登录' : '未登录', valueColor: _ssoAlive ? greenC : redC),
            _kv('手机号', _mobile ?? '—'),
            _kv('续期', 'refreshToken 约 30 天有效，启动时自动续期'),
          ], action: TextButton(
            onPressed: _busy ? null : _manualRefresh,
            child: const Text('立即续期', style: TextStyle(color: accentC)),
          )),
          const SizedBox(height: 14),
          // 车控凭证
          _card('车控凭证（GRIC JWT）', [
            _kv('有效期至', _gricExp ?? '—'),
            _kv('当前来源', _gricSource),
            const SizedBox(height: 6),
            const Text('来源优先级：root 读取官方App → refreshToken 自续期 → 本地缓存 → 内置',
                style: TextStyle(color: textTri, fontSize: 11)),
          ]),
          if (_note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(_note, style: const TextStyle(color: textSec, fontSize: 12)),
            ),
          const SizedBox(height: 14),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: cardC,
                padding: const EdgeInsets.symmetric(vertical: 14),
                side: const BorderSide(color: borderC)),
            onPressed: _logout,
            child: const Text('退出登录', style: TextStyle(color: redC)),
          ),
        ],
      ),
    );
  }

  Widget _avatarPlaceholder() => Container(
        width: 56, height: 56, color: cardC2,
        child: const Icon(Icons.account_circle_rounded, size: 34, color: textSec),
      );

  Widget _card(String title, List<Widget> children, {Widget? action}) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: cardC, borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(title,
                style: const TextStyle(color: textPri, fontSize: 14, fontWeight: FontWeight.w600))),
            if (action != null) action,
          ]),
          const SizedBox(height: 10),
          ...children,
        ]),
      );

  Widget _kv(String k, String v, {Color? valueColor}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k, style: const TextStyle(color: textTri, fontSize: 12)),
          const Spacer(),
          Flexible(child: Text(v, textAlign: TextAlign.right,
              style: TextStyle(color: valueColor ?? textPri, fontSize: 12))),
        ]),
      );
}
