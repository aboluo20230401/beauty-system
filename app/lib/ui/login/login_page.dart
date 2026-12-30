import 'package:material_ui/material_ui.dart';

import '../../config/app_config.dart';
import '../../core/app_theme.dart';
import '../../data/ledger_repository.dart';
import '../../data/models/ledger_models.dart';

enum _AuthMode { signIn, signUp }

class LoginPage extends StatefulWidget {
  const LoginPage({
    super.key,
    required this.hasSupabaseConfig,
    required this.onLoginSuccess,
    required this.onEnterDemoMode,
    this.supabaseRepository,
  });

  final bool hasSupabaseConfig;
  final LedgerRepository? supabaseRepository;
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
  _AuthMode _mode = _AuthMode.signIn;
  bool _obscure = true;
  bool _loading = false;
  String? _error;

  bool get _isSignUp => _mode == _AuthMode.signUp;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmPwdCtrl.dispose();
    _shopNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final repo = widget.supabaseRepository;
    if (repo == null) {
      setState(() {
        _error = '当前构建未注入 Supabase 地址与密钥，请先配置 .env.json 或使用离线体验模式。';
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final session = _isSignUp
          ? await repo.signUp(
              email: _emailCtrl.text.trim(),
              password: _passwordCtrl.text,
              shopName: _shopNameCtrl.text.trim().isEmpty
                  ? '我的美业门店'
                  : _shopNameCtrl.text.trim(),
            )
          : await repo.signIn(
              email: _emailCtrl.text.trim(),
              password: _passwordCtrl.text,
            );
      if (!mounted) return;
      widget.onLoginSuccess(repo, session);
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '${_isSignUp ? '注册' : '登录'}失败：$e');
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
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppTheme.primary,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Icon(
                      Icons.content_cut_rounded,
                      color: Colors.white,
                      size: 32,
                    ),
                  ),
                  const SizedBox(height: 18),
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
                    '每位老板使用独立邮箱登录或注册，各自拥有完全隔离的专属门店账本与后台',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: AppTheme.inkMuted,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (!widget.hasSupabaseConfig) ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppTheme.amberSoft,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppTheme.amber.withValues(alpha: 0.35),
                        ),
                      ),
                      child: const Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.info_outline,
                              color: AppTheme.amber, size: 20),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '当前安装包未注入云端配置，可点击下方「离线体验模式」预览全部功能。',
                              style: TextStyle(
                                fontSize: 13,
                                color: AppTheme.ink,
                                height: 1.45,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  SegmentedButton<_AuthMode>(
                    segments: const [
                      ButtonSegment(
                        value: _AuthMode.signIn,
                        icon: Icon(Icons.login_rounded),
                        label: Text('老板登录'),
                      ),
                      ButtonSegment(
                        value: _AuthMode.signUp,
                        icon: Icon(Icons.storefront_outlined),
                        label: Text('新店注册'),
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
                            if (_isSignUp) ...[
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
                              const SizedBox(height: 14),
                            ],
                            TextFormField(
                              controller: _emailCtrl,
                              enabled: !_loading && widget.hasSupabaseConfig,
                              keyboardType: TextInputType.emailAddress,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: '老板邮箱',
                                hintText: 'yourname@example.com',
                                prefixIcon: Icon(Icons.email_outlined),
                              ),
                              validator: (v) {
                                final s = (v ?? '').trim();
                                if (s.isEmpty || !s.contains('@')) {
                                  return '请输入有效邮箱地址';
                                }
                                return null;
                              },
                            ),
                            const SizedBox(height: 14),
                            TextFormField(
                              controller: _passwordCtrl,
                              enabled: !_loading && widget.hasSupabaseConfig,
                              obscureText: _obscure,
                              textInputAction: _isSignUp
                                  ? TextInputAction.next
                                  : TextInputAction.done,
                              onFieldSubmitted:
                                  _isSignUp ? null : (_) => _submit(),
                              decoration: InputDecoration(
                                labelText: _isSignUp ? '设置密码（至少 6 位）' : '登录密码',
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
                            if (_isSignUp) ...[
                              const SizedBox(height: 14),
                              TextFormField(
                                controller: _confirmPwdCtrl,
                                enabled: !_loading && widget.hasSupabaseConfig,
                                obscureText: _obscure,
                                textInputAction: TextInputAction.done,
                                onFieldSubmitted: (_) => _submit(),
                                decoration: const InputDecoration(
                                  labelText: '确认密码',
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
                                  : Text(_isSignUp ? '注册并开通专属账本' : '登录我的门店账本'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (!widget.hasSupabaseConfig ||
                      AppConfig.demoModeDefault) ...[
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      onPressed: _loading ? null : widget.onEnterDemoMode,
                      icon: const Icon(Icons.play_circle_outline),
                      label: const Text('离线体验模式（本地演示数据）'),
                    ),
                  ],
                  const SizedBox(height: 18),
                  const Text(
                    '数据库采用 PostgreSQL 行级安全（RLS）物理隔离，不同邮箱账号之间完全不可互看。',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: AppTheme.inkMuted),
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
