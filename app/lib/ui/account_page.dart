import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../core/appauth.dart';
import '../core/token.dart';
import 'car_widgets.dart';
import 'theme.dart';

/// 账号页：资料头部 + 登录会话 + 车控凭证（GRIC JWT）+ 退出。
/// 布局原则：信息分层（主行/副行各自单行省略），按钮不与文字挤在一行，避免换行挤压。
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
    setState(() {
      _busy = true;
      _note = '续期中…';
    });
    final ok = await widget.tokens.refreshSsoSession();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = ok ? '会话已续期' : '续期失败（refreshToken 可能已失效，请重新登录）';
    });
    await _load();
  }

  Future<void> _logout() async {
    final ok = await showIosConfirmDialog(
      context,
      title: '退出登录',
      message: '将清除本机的 SSO 登录凭证。车控页仍可用 root/内置 token。',
      confirm: '退出',
      destructive: true,
    );
    if (ok != true) return;
    await widget.tokens.logoutSso();
    widget.onChanged();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final name = (_nickname != null && _nickname!.isNotEmpty) ? _nickname! : '领克用户';
    final mobile = _mobile ?? '';
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(CupertinoIcons.chevron_back, size: 24),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('账号'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        physics: const BouncingScrollPhysics(),
        children: [
          _profileCard(name, mobile),
          const SizedBox(height: 20),
          const SectionHeader('登录会话', padding: EdgeInsets.fromLTRB(4, 0, 4, 8)),
          _sessionCard(),
          const SizedBox(height: 20),
          const SectionHeader('车控凭证（GRIC JWT）', padding: EdgeInsets.fromLTRB(4, 0, 4, 8)),
          _gricCard(),
          if (_note.isNotEmpty) ...[
            const SizedBox(height: 12),
            _noteRow(),
          ],
          const SizedBox(height: 24),
          _logoutButton(),
        ],
      ),
    );
  }

  // ==================== 资料头部 ====================
  Widget _profileCard(String name, String mobile) {
    return IosCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      child: Column(children: [
        Row(children: [
          ClipOval(
            child: (_avatar != null && _avatar!.isNotEmpty)
                ? Image.network(_avatar!, width: 60, height: 60, fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => _avatarPlaceholder())
                : _avatarPlaceholder(),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.label)),
              const SizedBox(height: 5),
              Row(children: [
                if (mobile.isNotEmpty) ...[
                  Text(_formatMobile(mobile),
                      style: const TextStyle(fontSize: 13.5, color: AppColors.secondary)),
                  const SizedBox(width: 8),
                ],
                StatusPill(_ssoAlive ? '已登录' : '未登录',
                    color: _ssoAlive ? AppColors.green : AppColors.red,
                    icon: _ssoAlive ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.xmark_circle_fill,
                    small: true),
              ]),
            ]),
          ),
        ]),
        const SizedBox(height: 14),
        InkWell(
          onTap: _busy ? null : _manualRefresh,
          borderRadius: BorderRadius.circular(12),
          child: Ink(
            height: 42,
            decoration: BoxDecoration(
              color: AppColors.fill,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (_busy)
                const SizedBox(
                    width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.label))
              else
                const Icon(CupertinoIcons.arrow_clockwise, size: 15, color: AppColors.label),
              const SizedBox(width: 6),
              Text(_busy ? '续期中…' : '立即续期',
                  style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: _busy ? AppColors.tertiary : AppColors.label)),
            ]),
          ),
        ),
      ]),
    );
  }

  // ==================== 登录会话 ====================
  Widget _sessionCard() {
    return IosCard(
      padding: EdgeInsets.zero,
      child: Column(children: [
        SettingRow(
          icon: CupertinoIcons.person_fill,
          iconBg: AppColors.green,
          title: 'SSO 登录会话',
          value: _ssoAlive ? '已登录' : '未登录',
          valueColor: _ssoAlive ? AppColors.green : AppColors.red,
        ),
        SettingRow(
          icon: CupertinoIcons.phone_fill,
          iconBg: AppColors.accent,
          title: '手机号',
          value: _mobile ?? '—',
        ),
        SettingRow(
          icon: CupertinoIcons.arrow_2_squarepath,
          iconBg: AppColors.indigo,
          title: '自动续期',
          value: '每次启动自动续期',
          showDivider: false,
        ),
        paddingText('refreshToken 约 30 天有效；每次打开 App 会自动续期，失败时请重新登录。'),
      ]),
    );
  }

  // ==================== GRIC 凭证 ====================
  Widget _gricCard() {
    return IosCard(
      padding: EdgeInsets.zero,
      child: Column(children: [
        SettingRow(
          icon: CupertinoIcons.lock_shield_fill,
          iconBg: AppColors.teal,
          title: '有效期至',
          value: _gricExp ?? '—',
        ),
        SettingRow(
          icon: CupertinoIcons.arrow_2_squarepath,
          iconBg: AppColors.orange,
          title: '当前来源',
          value: _gricSource,
          showDivider: false,
        ),
        paddingText('来源优先级：refreshToken 自续期 → SSO 桥铸造 → root 读取 → 本地缓存 → 内置兜底'),
      ]),
    );
  }

  Widget paddingText(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(text, style: AppText.caption.copyWith(height: 1.5, color: AppColors.secondary)),
        ),
      );

  Widget _noteRow() {
    final failed = _note.contains('失败');
    final c = failed ? AppColors.orange : AppColors.green;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: c.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.withValues(alpha: .2), width: 0.8),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(failed ? CupertinoIcons.exclamationmark_circle_fill : CupertinoIcons.checkmark_circle_fill,
            size: 16, color: c),
        const SizedBox(width: 8),
        Expanded(
          child: Text(_note, style: TextStyle(color: c, fontSize: 12.5, height: 1.4, fontWeight: FontWeight.w500)),
        ),
      ]),
    );
  }

  Widget _logoutButton() {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _logout,
        child: const SizedBox(
          height: 52,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(CupertinoIcons.square_arrow_right, size: 17, color: AppColors.red),
            SizedBox(width: 7),
            Text('退出登录', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.red)),
          ]),
        ),
      ),
    );
  }

  static String _formatMobile(String m) {
    if (m.length == 11) return '${m.substring(0, 3)} **** ${m.substring(7)}';
    return m;
  }

  Widget _avatarPlaceholder() => Container(
        width: 60,
        height: 60,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF3C7A67), Color(0xFF1F4A3D)],
          ),
        ),
        child: const Icon(CupertinoIcons.person_fill, size: 30, color: Colors.white),
      );
}
