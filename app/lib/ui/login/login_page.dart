import 'package:material_ui/material_ui.dart';

import '../../config/app_config.dart';
import '../../core/app_theme.dart';
import '../../data/ledger_repository.dart';
import '../../data/models/ledger_models.dart';

enum _AuthMode { signIn, ownerSignUp, staffJoin }

class LoginPage extends StatefulWidget {
  const LoginPage({
    super.key,
    required this.hasSupabaseConfig,
    required this.onLoginSuccess,
    required this.onEnterDemoMode,
    this.supabaseRepository,
    this.bannerMessage,
  });

  final bool hasSupabaseConfig;
  final LedgerRepository? supabaseRepository;
  final String? bannerMessage;
  final void Function(LedgerRepository repo, StaffSession session)
      onLoginSuccess;
  final Future<void> Function() onEnterDemoMode;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _confirmPwdCtrl = TextEditingController();
  final _shopNameCtrl = TextEditingController();
  final _joinCodeCtrl = TextEditingController();
  final _staffNameCtrl = TextEditingController();
  _AuthMode _mode = _AuthMode.signIn;
  bool _obscure = true;
  bool _loading = false;
  String? _error;

  bool get _isOwnerSignUp => _mode == _AuthMode.ownerSignUp;
  bool get _isStaffJoin => _mode == _AuthMode.staffJoin;
  bool get _needsConfirmPwd => _isOwnerSignUp || _isStaffJoin;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmPwdCtrl.dispose();
    _shopNameCtrl.dispose();
    _joinCodeCtrl.dispose();
    _staffNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final repo = widget.supabaseRepository;
    if (repo == null) {
      setState(() {
        _error = '当前构建未注入云端配置，请使用离线体验模式。';
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final StaffSession session;
      switch (_mode) {
        case _AuthMode.signIn:
          session = await repo.signIn(
            email: _emailCtrl.text.trim(),
            password: _passwordCtrl.text,
          );
        case _AuthMode.ownerSignUp:
          session = await repo.signUp(
            email: _emailCtrl.text.trim(),
            password: _passwordCtrl.text,
            shopName: _shopNameCtrl.text.trim().isEmpty
                ? '我的美业门店'
                : _shopNameCtrl.text.trim(),
          );
        case _AuthMode.staffJoin:
          session = await repo.signUpAsStaff(
            email: _emailCtrl.text.trim(),
            password: _passwordCtrl.text,
            joinCode: _joinCodeCtrl.text.trim().toUpperCase(),
            displayName: _staffNameCtrl.text.trim(),
          );
      }
      if (!mounted) return;
      widget.onLoginSuccess(repo, session);
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '提交失败：$e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    width: 60,
                    height: 60,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppTheme.primary,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(
                      Icons.content_cut_rounded,
                      color: Colors.white,
                      size: 30,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const Text(
                        AppConfig.appName,
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.ink,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.primarySoft,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: const Text(
                          'v${AppConfig.appVersion}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    '老板独立账本 · 员工邀请审批 · 离职秒级封禁权限',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: AppTheme.inkMuted,
                    ),
                  ),
                  const SizedBox(height: 18),
                  if (widget.bannerMessage != null &&
                      widget.bannerMessage!.isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppTheme.dangerSoft,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppTheme.danger.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.gpp_bad_outlined,
                              color: AppTheme.danger, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              widget.bannerMessage!,
                              style: const TextStyle(
                                fontSize: 13,
                                color: AppTheme.danger,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  SegmentedButton<_AuthMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: _AuthMode.signIn,
                        label: Text('账号登录'),
                      ),
                      ButtonSegment(
                        value: _AuthMode.ownerSignUp,
                        label: Text('老板开店'),
                      ),
                      ButtonSegment(
                        value: _AuthMode.staffJoin,
                        label: Text('员工加入'),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: _loading
                        ? null
                        : (s) => setState(() {
                              _mode = s.first;
                              _error = null;
                            }),
                  ),
                  const SizedBox(height: 14),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Form(
                        key: _formKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_isOwnerSignUp) ...[
                              TextFormField(
                                controller: _shopNameCtrl,
                                enabled: !_loading && widget.hasSupabaseConfig,
                                textInputAction: TextInputAction.next,
                                decoration: const InputDecoration(
                                  labelText: '门店名称（选填）',
                                  hintText: '例如：阿杰造型、悦美工作室',
                                  prefixIcon: Icon(Icons.store_outlined),
                                ),
                              ),
                              const SizedBox(height: 12),
                            ],
                            if (_isStaffJoin) ...[
                              TextFormField(
                                controller: _joinCodeCtrl,
                                enabled: !_loading && widget.hasSupabaseConfig,
                                textCapitalization:
                                    TextCapitalization.characters,
                                textInputAction: TextInputAction.next,
                                maxLength: 6,
                                decoration: const InputDecoration(
                                  labelText: '6 位门店邀请码 *',
                                  hintText: '向老板索取 6 位字母数字码',
                                  prefixIcon: Icon(Icons.vpn_key_outlined),
                                  counterText: '',
                                ),
                                validator: (v) {
                                  if ((v ?? '').trim().length != 6) {
                                    return '请输入老板提供的 6 位门店邀请码';
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: _staffNameCtrl,
                                enabled: !_loading && widget.hasSupabaseConfig,
                                textInputAction: TextInputAction.next,
                                decoration: const InputDecoration(
                                  labelText: '员工真实姓名 *',
                                  hintText: '将记录在每笔操作流水中',
                                  prefixIcon: Icon(Icons.badge_outlined),
                                ),
                                validator: (v) {
                                  if ((v ?? '').trim().isEmpty) {
                                    return '请输入员工姓名';
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 12),
                            ],
                            TextFormField(
                              controller: _emailCtrl,
                              enabled: !_loading && widget.hasSupabaseConfig,
                              keyboardType: TextInputType.emailAddress,
                              textInputAction: TextInputAction.next,
                              decoration: InputDecoration(
                                labelText: _isStaffJoin ? '员工邮箱 *' : '登录邮箱 *',
                                hintText: 'yourname@example.com',
                                prefixIcon: const Icon(Icons.email_outlined),
                              ),
                              validator: (v) {
                                final s = (v ?? '').trim();
                                if (s.isEmpty || !s.contains('@')) {
                                  return '请输入有效邮箱地址';
                                }
                                return null;
                              },
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _passwordCtrl,
                              enabled: !_loading && widget.hasSupabaseConfig,
                              obscureText: _obscure,
                              textInputAction: _needsConfirmPwd
                                  ? TextInputAction.next
                                  : TextInputAction.done,
                              onFieldSubmitted:
                                  _needsConfirmPwd ? null : (_) => _submit(),
                              decoration: InputDecoration(
                                labelText: _needsConfirmPwd
                                    ? '设置密码（至少 6 位）*'
                                    : '登录密码 *',
                                prefixIcon: const Icon(Icons.lock_outline),
                                suffixIcon: IconButton(
                                  onPressed: () =>
                                      setState(() => _obscure = !_obscure),
                                  icon: Icon(
                                    _obscure
                                        ? Icons.visibility_outlined
                                        : Icons.visibility_off_outlined,
                                  ),
                                ),
                              ),
                              validator: (v) {
                                if ((v ?? '').length < 6) {
                                  return '密码长度至少 6 位';
                                }
                                return null;
                              },
                            ),
                            if (_needsConfirmPwd) ...[
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: _confirmPwdCtrl,
                                enabled: !_loading && widget.hasSupabaseConfig,
                                obscureText: _obscure,
                                textInputAction: TextInputAction.done,
                                onFieldSubmitted: (_) => _submit(),
                                decoration: const InputDecoration(
                                  labelText: '确认密码 *',
                                  prefixIcon: Icon(Icons.lock_reset_outlined),
                                ),
                                validator: (v) {
                                  if (v != _passwordCtrl.text) {
                                    return '两次输入的密码不一致';
                                  }
                                  return null;
                                },
                              ),
                            ],
                            if (_error != null) ...[
                              const SizedBox(height: 12),
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AppTheme.dangerSoft,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  _error!,
                                  style: const TextStyle(
                                    color: AppTheme.danger,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 18),
                            FilledButton(
                              onPressed: (_loading || !widget.hasSupabaseConfig)
                                  ? null
                                  : _submit,
                              child: _loading
                                  ? const SizedBox(
                                      height: 20,
                                      width: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Text(switch (_mode) {
                                      _AuthMode.signIn => '登录美业通',
                                      _AuthMode.ownerSignUp => '注册并开通专属门店',
                                      _AuthMode.staffJoin => '提交加入申请（待老板审核）',
                                    }),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (!widget.hasSupabaseConfig ||
                      AppConfig.demoModeDefault) ...[
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: _loading ? null : widget.onEnterDemoMode,
                      icon: const Icon(Icons.play_circle_outline),
                      label: const Text('离线体验模式（本地演示数据）'),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Text(
                    _isStaffJoin
                        ? '员工申请提交后需由老板在「员工管理」点击通过才可收银；老板可随时一键移除员工权限。'
                        : '不同门店数据在数据库层通过 RLS 物理隔离，员工默认仅限收银与脱敏查卡。',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
