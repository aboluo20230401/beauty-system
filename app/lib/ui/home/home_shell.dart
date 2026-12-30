import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../config/app_config.dart';
import '../../core/app_theme.dart';
import '../../core/money_format.dart';
import '../../data/ledger_repository.dart';
import '../../data/models/ledger_models.dart';
import '../admin/platform_admin_page.dart';
import '../cashier/cashier_tab.dart';
import '../ledger/ledger_tab.dart';
import '../members/members_tab.dart';
import '../staff/staff_management_page.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.repository,
    required this.session,
    required this.onSignedOut,
  });

  final LedgerRepository repository;
  final StaffSession session;
  final void Function(String? reason) onSignedOut;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tabIndex = 0;
  int _refreshSignal = 0;
  bool _loadingCtx = true;
  String? _ctxError;
  WorkspaceContext? _workspace;

  @override
  void initState() {
    super.initState();
    _loadWorkspace();
  }

  Future<void> _loadWorkspace() async {
    setState(() {
      _loadingCtx = true;
      _ctxError = null;
    });
    try {
      var ctx = await widget.repository.getWorkspaceStatus();
      if (ctx.status == WorkspaceStatus.unassigned) {
        await widget.repository.getOrCreateShopProfile(
          defaultName: AppConfig.shopName,
        );
        ctx = await widget.repository.getWorkspaceStatus();
      }
      if (!mounted) return;
      if (ctx.status == WorkspaceStatus.staffRemoved) {
        await _forceKickOut('您的员工权限已被「${ctx.shopName}」移除，无法继续访问门店账本。');
        return;
      }
      setState(() {
        _workspace = ctx;
        if (!ctx.isOwner && _tabIndex > 1) {
          _tabIndex = 0;
        }
      });
    } on StaffRemovedException catch (e) {
      if (!mounted) return;
      await _forceKickOut(e.message);
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() => _ctxError = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _ctxError = '加载门店权限失败：$e');
    } finally {
      if (mounted) setState(() => _loadingCtx = false);
    }
  }

  Future<void> _forceKickOut(String? reason) async {
    try {
      await widget.repository.signOut();
    } catch (_) {}
    if (!mounted) return;
    widget.onSignedOut(reason);
  }

  void _notifyDataChanged() {
    setState(() => _refreshSignal++);
  }

  Future<void> _openPlatformAdmin() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlatformAdminPage(repository: widget.repository),
      ),
    );
    if (mounted) await _loadWorkspace();
  }

  Future<void> _openStaffManagement() async {
    final ctx = _workspace;
    if (ctx == null || !ctx.isOwner) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => StaffManagementPage(
          repository: widget.repository,
          initialContext: ctx,
        ),
      ),
    );
    if (mounted) await _loadWorkspace();
  }

  Future<void> _openRedeemDialog() async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _RedeemCodeSheet(repository: widget.repository),
    );
    if (ok == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('激活码兑换成功，正式授权已生效！')),
      );
      await _loadWorkspace();
    }
  }

  Future<void> _openChangePassword() async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _ChangePasswordSheet(repository: widget.repository),
    );
    if (ok == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('登录密码已更新')),
      );
      await _loadWorkspace();
    }
  }

  Future<void> _openShopSettings() async {
    final ctx = _workspace;
    if (ctx == null) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => _ShopSettingsSheet(
        repository: widget.repository,
        session: widget.session,
        workspace: ctx,
      ),
    );
    if (!mounted || action == null) return;
    if (action == '__change_password__') {
      await _openChangePassword();
    } else if (action == '__redeem_code__') {
      await _openRedeemDialog();
    } else {
      setState(() {
        _workspace = _workspace?.copyWith(shopName: action);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('门店名称已更新为「$action」')),
      );
    }
  }

  Future<void> _confirmSignOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出登录'),
        content: Text(
          widget.session.isDemo
              ? '确认退出演示模式返回登录页？'
              : '当前账号：${AppConfig.formatAccountDisplay(widget.session.email)}\n退出后可切换其他账号登录。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认退出'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.repository.signOut();
    if (mounted) widget.onSignedOut(null);
  }

  @override
  Widget build(BuildContext context) {
    if (_loadingCtx && _workspace == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (_ctxError != null && _workspace == null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_ctxError!, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(onPressed: _loadWorkspace, child: const Text('重试')),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => _forceKickOut(null),
                  child: const Text('返回登录页'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final ctx = _workspace!;

    // 1. 后台重置临时密码后，强制修改为新密码
    if (ctx.mustChangePassword) {
      return _ForceChangePasswordScreen(
        repository: widget.repository,
        accountLabel: AppConfig.formatAccountDisplay(widget.session.email),
        onChanged: _loadWorkspace,
        onSignOut: () => _forceKickOut(null),
      );
    }

    // 2. 员工待老板审核通过
    if (ctx.status == WorkspaceStatus.staffPending) {
      return _PendingApprovalScreen(
        shopName: ctx.shopName,
        displayName: ctx.displayName,
        account: AppConfig.formatAccountDisplay(widget.session.email),
        refreshing: _loadingCtx,
        onRefresh: _loadWorkspace,
        onSignOut: () => _forceKickOut(null),
      );
    }

    // 3. 收费拦截：新注册未开通或已停用门店（绝不放行写操作；若为超管可始终进入平台后台）
    if (!ctx.isPlatformAdmin &&
        (ctx.licenseStatus == LicenseStatus.pendingActivation ||
            ctx.licenseStatus == LicenseStatus.suspended)) {
      return _LicenseActivationScreen(
        repository: widget.repository,
        workspace: ctx,
        account: AppConfig.formatAccountDisplay(widget.session.email),
        refreshing: _loadingCtx,
        onRefresh: _loadWorkspace,
        onSignOut: () => _forceKickOut(null),
      );
    }

    final isOwner = ctx.isOwner;
    final titles = isOwner
        ? [ctx.shopName, '今日账本与冲正', '会员管理与备份']
        : [ctx.shopName, '我的经手流水'];

    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_tabIndex]),
        actions: [
          if (ctx.isPlatformAdmin)
            IconButton(
              tooltip: '平台超管后台',
              onPressed: _openPlatformAdmin,
              icon: Badge(
                isLabelVisible: ctx.pendingResetCount > 0,
                label: Text('${ctx.pendingResetCount}'),
                child: const Icon(
                  Icons.admin_panel_settings_outlined,
                  color: AppTheme.primary,
                ),
              ),
            ),
          if (isOwner)
            IconButton(
              tooltip: '员工管理与防作恶',
              onPressed: _openStaffManagement,
              icon: Badge(
                isLabelVisible: ctx.pendingStaffCount > 0,
                label: Text('${ctx.pendingStaffCount}'),
                child: const Icon(Icons.group_add_outlined),
              ),
            ),
          IconButton(
            tooltip: isOwner ? '门店与账号设置' : '账号设置',
            onPressed: _openShopSettings,
            icon: const Icon(Icons.storefront_outlined),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: TextButton.icon(
              onPressed: _confirmSignOut,
              icon: const Icon(Icons.logout_rounded, size: 18),
              label: Text(widget.session.isDemo ? '退出演示' : '退出'),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (widget.session.isDemo)
            Container(
              width: double.infinity,
              color: AppTheme.amberSoft,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: const Row(
                children: [
                  Icon(Icons.science_outlined, size: 16, color: AppTheme.amber),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '离线体验模式：当前数据保存在本机内存，不会同步云端。',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.amber,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (ctx.licenseStatus == LicenseStatus.expired)
            Container(
              width: double.infinity,
              color: AppTheme.dangerSoft,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  const Icon(Icons.lock_clock_outlined,
                      size: 18, color: AppTheme.danger),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '授权已到期（只读模式：可查账与导出 CSV，续费后恢复收银）',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.danger,
                      ),
                    ),
                  ),
                  if (isOwner)
                    TextButton(
                      onPressed: _openRedeemDialog,
                      child: const Text('输激活码'),
                    ),
                ],
              ),
            ),
          if (!isOwner)
            Container(
              width: double.infinity,
              color: AppTheme.primarySoft,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: Row(
                children: [
                  const Icon(Icons.badge_outlined,
                      size: 16, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '员工端（${ctx.displayName}）· 仅可查卡/建档/充值/扣款${ctx.staffMaxAmountCents > 0 ? ' · 单笔上限 ${MoneyFormat.formatCents(ctx.staffMaxAmountCents)}' : ''}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: IndexedStack(
              index: _tabIndex,
              children: [
                CashierTab(
                  repository: widget.repository,
                  isOwner: isOwner,
                  staffMaxAmountCents: ctx.staffMaxAmountCents,
                  refreshSignal: _refreshSignal,
                  onDataChanged: _notifyDataChanged,
                  onAccessRevoked: () =>
                      _forceKickOut('您的员工权限已被门店移除，已自动退出登录。'),
                ),
                LedgerTab(
                  repository: widget.repository,
                  isOwner: isOwner,
                  refreshSignal: _refreshSignal,
                  onDataChanged: _notifyDataChanged,
                  onAccessRevoked: () =>
                      _forceKickOut('您的员工权限已被门店移除，已自动退出登录。'),
                ),
                if (isOwner)
                  MembersTab(
                    repository: widget.repository,
                    shopName: ctx.shopName,
                    refreshSignal: _refreshSignal,
                    onDataChanged: _notifyDataChanged,
                  ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) {
          setState(() {
            _tabIndex = idx;
            _refreshSignal++;
          });
        },
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.point_of_sale_outlined),
            selectedIcon: Icon(Icons.point_of_sale_rounded),
            label: '收银查卡',
          ),
          NavigationDestination(
            icon: const Icon(Icons.receipt_long_outlined),
            selectedIcon: const Icon(Icons.receipt_long_rounded),
            label: isOwner ? '今日账本' : '我的流水',
          ),
          if (isOwner)
            const NavigationDestination(
              icon: Icon(Icons.people_outline_rounded),
              selectedIcon: Icon(Icons.people_rounded),
              label: '会员备份',
            ),
        ],
      ),
    );
  }
}

class _ForceChangePasswordScreen extends StatefulWidget {
  const _ForceChangePasswordScreen({
    required this.repository,
    required this.accountLabel,
    required this.onChanged,
    required this.onSignOut,
  });

  final LedgerRepository repository;
  final String accountLabel;
  final VoidCallback onChanged;
  final VoidCallback onSignOut;

  @override
  State<_ForceChangePasswordScreen> createState() =>
      _ForceChangePasswordScreenState();
}

class _ForceChangePasswordScreenState
    extends State<_ForceChangePasswordScreen> {
  final _pwdCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _pwdCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_pwdCtrl.text.length < 6) {
      setState(() => _error = '新密码长度至少 6 位');
      return;
    }
    if (_pwdCtrl.text != _confirmCtrl.text) {
      setState(() => _error = '两次输入的密码不一致');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.changeOwnPassword(_pwdCtrl.text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('新密码已生效，欢迎回来！')),
      );
      widget.onChanged();
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '修改密码失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(Icons.lock_reset_rounded,
                          size: 52, color: AppTheme.primary),
                      const SizedBox(height: 12),
                      const Text(
                        '请设置您的新密码',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 22, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '账号 ${widget.accountLabel} 刚由管理员重置过临时密码，为保障账本安全，请立即修改为您本人记住的新密码。',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 13.5, color: AppTheme.inkMuted),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _pwdCtrl,
                        enabled: !_saving,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: '新密码（至少 6 位）',
                          prefixIcon: Icon(Icons.lock_outline),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _confirmCtrl,
                        enabled: !_saving,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: '再次确认新密码',
                          prefixIcon: Icon(Icons.lock_outline),
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 10),
                        Text(_error!,
                            style: const TextStyle(color: AppTheme.danger)),
                      ],
                      const SizedBox(height: 18),
                      FilledButton(
                        onPressed: _saving ? null : _submit,
                        child: Text(_saving ? '保存中...' : '确认修改并进入账本'),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _saving ? null : widget.onSignOut,
                        child: const Text('退出登录'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LicenseActivationScreen extends StatefulWidget {
  const _LicenseActivationScreen({
    required this.repository,
    required this.workspace,
    required this.account,
    required this.refreshing,
    required this.onRefresh,
    required this.onSignOut,
  });

  final LedgerRepository repository;
  final WorkspaceContext workspace;
  final String account;
  final bool refreshing;
  final VoidCallback onRefresh;
  final VoidCallback onSignOut;

  @override
  State<_LicenseActivationScreen> createState() =>
      _LicenseActivationScreenState();
}

class _LicenseActivationScreenState extends State<_LicenseActivationScreen> {
  final _codeCtrl = TextEditingController();
  bool _redeeming = false;
  String? _error;

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _redeem() async {
    final code = _codeCtrl.text.trim();
    if (code.isEmpty) {
      setState(() => _error = '请输入激活码（例如 MYT-XXXX-XXXX）');
      return;
    }
    setState(() {
      _redeeming = true;
      _error = null;
    });
    try {
      await widget.repository.redeemActivationCode(code);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('激活成功，正在进入专属门店账本！')),
      );
      widget.onRefresh();
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() {
        _redeeming = false;
        _error = e.message;
      });
    } finally {
      if (mounted) setState(() => _redeeming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final isSuspended = ws.licenseStatus == LicenseStatus.suspended;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Icon(
                        isSuspended
                            ? Icons.block_rounded
                            : Icons.verified_user_outlined,
                        size: 54,
                        color: isSuspended ? AppTheme.danger : AppTheme.amber,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        isSuspended ? '门店授权已停用' : '门店待开通正式授权',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 22, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '门店：${ws.shopName} · 账号：${widget.account}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 13.5, color: AppTheme.inkMuted),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppTheme.canvas,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              ws.pricingNotice.isEmpty
                                  ? '请联系平台客服开通正式授权，开通后立即可用。'
                                  : ws.pricingNotice,
                              style: const TextStyle(fontSize: 13, height: 1.5),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '客服：${ws.supportWechat}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.primary,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () {
                                    Clipboard.setData(
                                      ClipboardData(text: ws.supportWechat),
                                    );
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
                      if (ws.isOwner && !isSuspended) ...[
                        const SizedBox(height: 16),
                        TextField(
                          controller: _codeCtrl,
                          enabled: !_redeeming,
                          textCapitalization: TextCapitalization.characters,
                          decoration: const InputDecoration(
                            labelText: '已有激活码？输入立即开通',
                            hintText: 'MYT-XXXX-XXXX',
                            prefixIcon:
                                Icon(Icons.confirmation_number_outlined),
                          ),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 8),
                          Text(_error!,
                              style: const TextStyle(color: AppTheme.danger)),
                        ],
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _redeeming ? null : _redeem,
                          child: Text(_redeeming ? '正在校验...' : '兑换激活码开通'),
                        ),
                      ],
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: widget.refreshing ? null : widget.onRefresh,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('客服已开通？点此刷新状态'),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: widget.onSignOut,
                        child: const Text('退出登录'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PendingApprovalScreen extends StatelessWidget {
  const _PendingApprovalScreen({
    required this.shopName,
    required this.displayName,
    required this.account,
    required this.refreshing,
    required this.onRefresh,
    required this.onSignOut,
  });

  final String shopName;
  final String displayName;
  final String account;
  final bool refreshing;
  final VoidCallback onRefresh;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(
                        Icons.hourglass_top_rounded,
                        size: 56,
                        color: AppTheme.amber,
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        '等待老板审核通过',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '已向「$shopName」提交员工入店申请（姓名：$displayName，账号：$account）。\n请通知老板打开 App 右上角「员工管理」点击通过。',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 14,
                          color: AppTheme.inkMuted,
                          height: 1.55,
                        ),
                      ),
                      const SizedBox(height: 22),
                      FilledButton.icon(
                        onPressed: refreshing ? null : onRefresh,
                        icon: refreshing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.refresh_rounded),
                        label: const Text('刷新审核状态'),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton(
                        onPressed: onSignOut,
                        child: const Text('退出登录'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RedeemCodeSheet extends StatefulWidget {
  const _RedeemCodeSheet({required this.repository});
  final LedgerRepository repository;

  @override
  State<_RedeemCodeSheet> createState() => _RedeemCodeSheetState();
}

class _RedeemCodeSheetState extends State<_RedeemCodeSheet> {
  final _ctrl = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.repository.redeemActivationCode(_ctrl.text.trim());
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, inset + 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '兑换激活码续费',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            enabled: !_submitting,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: '输入激活码',
              hintText: 'MYT-XXXX-XXXX',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: AppTheme.danger)),
          ],
          const SizedBox(height: 14),
          FilledButton(
            onPressed: _submitting ? null : _submit,
            child: Text(_submitting ? '正在兑换...' : '立即兑换'),
          ),
        ],
      ),
    );
  }
}

class _ChangePasswordSheet extends StatefulWidget {
  const _ChangePasswordSheet({required this.repository});
  final LedgerRepository repository;

  @override
  State<_ChangePasswordSheet> createState() => _ChangePasswordSheetState();
}

class _ChangePasswordSheetState extends State<_ChangePasswordSheet> {
  final _pwdCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _pwdCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_pwdCtrl.text.length < 6) {
      setState(() => _error = '新密码长度至少 6 位');
      return;
    }
    if (_pwdCtrl.text != _confirmCtrl.text) {
      setState(() => _error = '两次输入的密码不一致');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.changeOwnPassword(_pwdCtrl.text);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, inset + 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '修改登录密码',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pwdCtrl,
            enabled: !_saving,
            obscureText: true,
            decoration: const InputDecoration(labelText: '新密码（至少 6 位）'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _confirmCtrl,
            enabled: !_saving,
            obscureText: true,
            decoration: const InputDecoration(labelText: '再次确认新密码'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: AppTheme.danger)),
          ],
          const SizedBox(height: 14),
          FilledButton(
            onPressed: _saving ? null : _submit,
            child: Text(_saving ? '保存中...' : '确认修改密码'),
          ),
        ],
      ),
    );
  }
}

class _ShopSettingsSheet extends StatefulWidget {
  const _ShopSettingsSheet({
    required this.repository,
    required this.session,
    required this.workspace,
  });

  final LedgerRepository repository;
  final StaffSession session;
  final WorkspaceContext workspace;

  @override
  State<_ShopSettingsSheet> createState() => _ShopSettingsSheetState();
}

class _ShopSettingsSheetState extends State<_ShopSettingsSheet> {
  late final TextEditingController _nameCtrl;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.workspace.shopName);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '门店名称不能为空');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final updated = await widget.repository.updateShopName(name);
      if (!mounted) return;
      Navigator.of(context).pop(updated.shopName);
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '保存失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.of(context).viewInsets.bottom;
    final ws = widget.workspace;
    final isOwner = ws.isOwner;
    final expiryStr = ws.licensePlan == 'lifetime'
        ? '永久有效'
        : (ws.licenseExpiresAt != null
            ? '有效期至 ${DateFormat('yyyy-MM-dd').format(ws.licenseExpiresAt!.toLocal())}'
            : ws.licenseStatus.label);

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, inset + 24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  isOwner ? '专属门店与账号设置' : '当前员工账号信息',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                const Text(
                  '${AppConfig.appName} v${AppConfig.appVersion}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.inkMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.canvas,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '当前角色：${ws.isPlatformAdmin ? '平台超级管理员 + 门店老板' : (isOwner ? '门店老板（${ws.displayName}）' : '在职员工（${ws.displayName}）')}',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '登录账号：${AppConfig.formatAccountDisplay(widget.session.email)}',
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppTheme.inkMuted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '授权状态：${ws.licensePlanLabel}（$expiryStr）',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            if (isOwner) ...[
              const SizedBox(height: 14),
              TextField(
                controller: _nameCtrl,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: '门店显示名称',
                  hintText: '例如：星辰造型',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: const TextStyle(color: AppTheme.danger)),
              ],
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? '保存中...' : '保存门店名称'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _saving
                    ? null
                    : () => Navigator.of(context).pop('__redeem_code__'),
                icon: const Icon(Icons.confirmation_number_outlined, size: 18),
                label: const Text('输入激活码续费 / 升级'),
              ),
            ],
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _saving
                  ? null
                  : () => Navigator.of(context).pop('__change_password__'),
              icon: const Icon(Icons.lock_outline, size: 18),
              label: const Text('修改登录密码'),
            ),
          ],
        ),
      ),
    );
  }
}
