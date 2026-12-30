import 'package:material_ui/material_ui.dart';

import '../../config/app_config.dart';
import '../../core/app_theme.dart';
import '../../core/money_format.dart';
import '../../data/ledger_repository.dart';
import '../../data/models/ledger_models.dart';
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
      // 兼容首次登录但未初始化门店的老板老账号（未申请任何员工关系时自动初始化专属门店）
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
    if (mounted) {
      await _loadWorkspace();
    }
  }

  Future<void> _openShopSettings() async {
    final ctx = _workspace;
    if (ctx == null) return;
    final newName = await showModalBottomSheet<String>(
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
    if (newName != null && mounted) {
      setState(() {
        _workspace = _workspace?.copyWith(shopName: newName);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('门店名称已更新为「$newName」')),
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
              : '当前账号：${widget.session.email}\n退出后可切换老板或员工账号登录。',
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
    if (ctx.status == WorkspaceStatus.staffPending) {
      return _PendingApprovalScreen(
        shopName: ctx.shopName,
        displayName: ctx.displayName,
        email: widget.session.email,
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
            tooltip: isOwner ? '门店与账号设置' : '账号信息',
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

class _PendingApprovalScreen extends StatelessWidget {
  const _PendingApprovalScreen({
    required this.shopName,
    required this.displayName,
    required this.email,
    required this.refreshing,
    required this.onRefresh,
    required this.onSignOut,
  });

  final String shopName;
  final String displayName;
  final String email;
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
                        '已向「$shopName」提交员工入店申请（姓名：$displayName，账号：$email）。\n请通知老板打开 App 右上角「员工管理」点击通过。',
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
    final isOwner = widget.workspace.isOwner;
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
                    '当前角色：${isOwner ? '门店老板（全部权限）' : '在职员工（${widget.workspace.displayName}）'}',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '登录邮箱：${widget.session.email}',
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppTheme.inkMuted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    isOwner
                        ? '门店邀请码：${widget.workspace.joinCode} · 员工单笔上限：${widget.workspace.staffMaxAmountCents == 0 ? '不限' : MoneyFormat.formatCents(widget.workspace.staffMaxAmountCents)}'
                        : '所属门店：${widget.workspace.shopName}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.inkMuted,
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
                  hintText: '例如：阿杰造型工作室',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: const TextStyle(color: AppTheme.danger)),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('保存门店名称'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
