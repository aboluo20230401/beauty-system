import 'package:flutter/services.dart';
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
  final _accountCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _confirmPwdCtrl = TextEditingController();
  final _shopNameCtrl = TextEditingController();
  final _realNameCtrl = TextEditingController();
  final _joinCodeCtrl = TextEditingController();
  _AuthMode _mode = _AuthMode.signIn;
  bool _obscure = true;
  bool _loading = false;
  String? _error;

  bool get _isOwnerSignUp => _mode == _AuthMode.ownerSignUp;
  bool get _isStaffJoin => _mode == _AuthMode.staffJoin;
  bool get _needsConfirmPwd => _isOwnerSignUp || _isStaffJoin;

  @override
  void dispose() {
    _accountCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmPwdCtrl.dispose();
    _shopNameCtrl.dispose();
    _realNameCtrl.dispose();
    _joinCodeCtrl.dispose();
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
      final account = _accountCtrl.text.trim();
      switch (_mode) {
        case _AuthMode.signIn:
          session = await repo.signIn(
            email: account,
            password: _passwordCtrl.text,
          );
        case _AuthMode.ownerSignUp:
          session = await repo.signUp(
            email: account,
            phone: account,
            realName: _realNameCtrl.text.trim(),
            password: _passwordCtrl.text,
            shopName: _shopNameCtrl.text.trim().isEmpty
                ? '我的美业门店'
                : _shopNameCtrl.text.trim(),
          );
        case _AuthMode.staffJoin:
          session = await repo.signUpAsStaff(
            email: account,
            phone: account,
            password: _passwordCtrl.text,
            joinCode: _joinCodeCtrl.text.trim().toUpperCase(),
            displayName: _realNameCtrl.text.trim(),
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

  Future<void> _openForgotPassword() async {
    final repo = widget.supabaseRepository;
    if (repo == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('离线模式下无需找回密码')),
      );
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _ForgotPasswordSheet(
        repository: repo,
        initialPhone: AppConfig.isChinaMobile(_accountCtrl.text.trim())
            ? _accountCtrl.text.trim()
            : '',
      ),
    );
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
                    '手机号快捷开店 · 员工审批防作恶 · 后台极速找回密码',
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
                                  labelText: '门店名称 *',
                                  hintText: '例如：星辰造型、悦美工作室',
                                  prefixIcon: Icon(Icons.store_outlined),
                                ),
                                validator: (v) => (v ?? '').trim().isEmpty
                                    ? '请输入门店名称'
                                    : null,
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
                            ],
                            if (_isOwnerSignUp || _isStaffJoin) ...[
                              TextFormField(
                                controller: _realNameCtrl,
                                enabled: !_loading && widget.hasSupabaseConfig,
                                textInputAction: TextInputAction.next,
                                decoration: InputDecoration(
                                  labelText:
                                      _isOwnerSignUp ? '老板真实姓名 *' : '员工真实姓名 *',
                                  hintText: '用于账本实名与忘记密码身份核验',
                                  prefixIcon: const Icon(Icons.badge_outlined),
                                ),
                                validator: (v) => (v ?? '').trim().isEmpty
                                    ? '请输入真实姓名'
                                    : null,
                              ),
                              const SizedBox(height: 12),
                            ],
                            TextFormField(
                              controller: _accountCtrl,
                              enabled: !_loading && widget.hasSupabaseConfig,
                              keyboardType: _needsConfirmPwd
                                  ? TextInputType.phone
                                  : TextInputType.emailAddress,
                              textInputAction: TextInputAction.next,
                              decoration: InputDecoration(
                                labelText: _needsConfirmPwd
                                    ? '11 位手机号 *'
                                    : '手机号（兼容老邮箱）*',
                                hintText: _needsConfirmPwd
                                    ? '例如：13800138000'
                                    : '输入 11 位手机号或旧邮箱',
                                prefixIcon: const Icon(Icons.phone_iphone),
                              ),
                              validator: (v) {
                                final s = (v ?? '').trim();
                                if (_needsConfirmPwd) {
                                  if (!AppConfig.isChinaMobile(s)) {
                                    return '请输入正确的 11 位中国大陆手机号';
                                  }
                                  return null;
                                }
                                if (s.isEmpty) return '请输入手机号或邮箱';
                                if (!s.contains('@') &&
                                    !AppConfig.isChinaMobile(s)) {
                                  return '请输入正确的 11 位手机号或完整邮箱';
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
                                    ? '设置登录密码（至少 6 位）*'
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
                            const SizedBox(height: 16),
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
                                      _AuthMode.ownerSignUp => '注册门店账号',
                                      _AuthMode.staffJoin => '提交加入申请（待老板审核）',
                                    }),
                            ),
                            if (_mode == _AuthMode.signIn &&
                                widget.hasSupabaseConfig) ...[
                              const SizedBox(height: 6),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton.icon(
                                  onPressed:
                                      _loading ? null : _openForgotPassword,
                                  icon: const Icon(Icons.help_outline,
                                      size: 16),
                                  label: const Text('忘记密码？联系后台找回'),
                                ),
                              ),
                            ],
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
                    switch (_mode) {
                      _AuthMode.ownerSignUp =>
                        '新注册门店需联系平台客服开通正式授权或输入激活码后使用；所有门店数据严格隔离。',
                      _AuthMode.staffJoin =>
                        '员工申请提交后需由老板在「员工管理」点击通过才可收银；离职后老板可秒级移除。',
                      _AuthMode.signIn =>
                        '新账号请使用 11 位手机号登录，老测试邮箱账号亦可直接输入登录。',
                    },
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

class _ForgotPasswordSheet extends StatefulWidget {
  const _ForgotPasswordSheet({
    required this.repository,
    required this.initialPhone,
  });

  final LedgerRepository repository;
  final String initialPhone;

  @override
  State<_ForgotPasswordSheet> createState() => _ForgotPasswordSheetState();
}

class _ForgotPasswordSheetState extends State<_ForgotPasswordSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _phoneCtrl;
  final _nameCtrl = TextEditingController();
  final _shopCtrl = TextEditingController();
  String _roleHint = 'owner';
  PlatformPublicInfo? _info;
  bool _submitting = false;
  bool _submitted = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _phoneCtrl = TextEditingController(text: widget.initialPhone);
    _loadInfo();
  }

  Future<void> _loadInfo() async {
    final info = await widget.repository.getPlatformPublicInfo();
    if (mounted) setState(() => _info = info);
  }

  @override
  void dispose() {
    _phoneCtrl.dispose();
    _nameCtrl.dispose();
    _shopCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.repository.submitPasswordResetRequest(
        phone: _phoneCtrl.text.trim(),
        realName: _nameCtrl.text.trim(),
        shopName: _shopCtrl.text.trim(),
        roleHint: _roleHint,
      );
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _submitted = true;
      });
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = '提交失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.of(context).viewInsets.bottom;
    final support = _info?.supportWechat ?? '加载中...';

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, inset + 24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Text(
                  '忘记密码 · 后台协助找回',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'owner', label: Text('我是门店老板')),
                ButtonSegment(value: 'staff', label: Text('我是门店员工')),
              ],
              selected: {_roleHint},
              onSelectionChanged: (s) => setState(() => _roleHint = s.first),
            ),
            const SizedBox(height: 12),
            if (_roleHint == 'staff')
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.primarySoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  '最快方式：直接联系本店老板，老板在 App 右上角「员工管理」点「重置密码」即可秒级生成临时密码给你！如老板不方便处理，也可在下方提交平台工单。',
                  style: TextStyle(
                    fontSize: 13,
                    color: AppTheme.primary,
                    height: 1.5,
                  ),
                ),
              )
            else
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.amberSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '平台客服联系方式（核验身份后后台一键重置临时密码）：',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.amber,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            support,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: support));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('已复制客服联系方式')),
                            );
                          },
                          child: const Text('复制'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            if (_submitted)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppTheme.primarySoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  children: [
                    const Icon(Icons.check_circle_rounded,
                        color: AppTheme.primary, size: 42),
                    const SizedBox(height: 8),
                    const Text(
                      '找回密码工单已提交到后台',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.primary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '请联系客服（$support）核验身份，后台重置后会给你一个一次性临时密码，登录后设置新密码即可。',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13, height: 1.5),
                    ),
                  ],
                ),
              )
            else
              Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      controller: _phoneCtrl,
                      enabled: !_submitting,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: '注册手机号 *',
                        hintText: '输入你的 11 位手机号',
                      ),
                      validator: (v) => (v ?? '').trim().length < 4
                          ? '请输入正确的手机号'
                          : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _nameCtrl,
                      enabled: !_submitting,
                      decoration: const InputDecoration(
                        labelText: '真实姓名 *',
                        hintText: '用于后台核对本人身份',
                      ),
                      validator: (v) =>
                          (v ?? '').trim().isEmpty ? '请输入真实姓名' : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _shopCtrl,
                      enabled: !_submitting,
                      decoration: const InputDecoration(
                        labelText: '所属门店名称（选填）',
                        hintText: '例如：星辰造型',
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(_error!,
                          style: const TextStyle(color: AppTheme.danger)),
                    ],
                    const SizedBox(height: 14),
                    FilledButton(
                      onPressed: _submitting ? null : _submit,
                      child: _submitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: Colors.white,
                              ),
                            )
                          : const Text('提交密码重置工单'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
