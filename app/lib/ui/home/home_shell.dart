import 'package:material_ui/material_ui.dart';

import '../../config/app_config.dart';
import '../../core/app_theme.dart';
import '../../data/ledger_repository.dart';
import '../../data/models/ledger_models.dart';
import '../cashier/cashier_tab.dart';
import '../ledger/ledger_tab.dart';
import '../members/members_tab.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.repository,
    required this.session,
    required this.onSignedOut,
  });

  final LedgerRepository repository;
  final StaffSession session;
  final VoidCallback onSignedOut;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tabIndex = 0;
  int _refreshSignal = 0;
  String _shopName = AppConfig.shopName;

  @override
  void initState() {
    super.initState();
    _loadShopProfile();
  }

  Future<void> _loadShopProfile() async {
    try {
      final profile = await widget.repository.getOrCreateShopProfile(
        defaultName: AppConfig.shopName,
      );
      if (!mounted) return;
      setState(() => _shopName = profile.shopName);
    } catch (_) {
      // 弱网下保留默认标题，不阻断收银主流程
    }
  }

  void _notifyDataChanged() {
    setState(() => _refreshSignal++);
  }

  Future<void> _openShopSettings() async {
    final newName = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _ShopSettingsSheet(
        repository: widget.repository,
        session: widget.session,
        currentShopName: _shopName,
      ),
    );
    if (newName != null && mounted) {
      setState(() => _shopName = newName);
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
              : '当前账号：${widget.session.email}\n退出后可切换其他老板邮箱登录。',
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
    if (mounted) widget.onSignedOut();
  }

  @override
  Widget build(BuildContext context) {
    final titles = [_shopName, '今日账本与冲正', '会员管理与备份'];
    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_tabIndex]),
        actions: [
          IconButton(
            tooltip: '门店与账号设置',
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
          Expanded(
            child: IndexedStack(
              index: _tabIndex,
              children: [
                CashierTab(
                  repository: widget.repository,
                  refreshSignal: _refreshSignal,
                  onDataChanged: _notifyDataChanged,
                ),
                LedgerTab(
                  repository: widget.repository,
                  refreshSignal: _refreshSignal,
                  onDataChanged: _notifyDataChanged,
                ),
                MembersTab(
                  repository: widget.repository,
                  shopName: _shopName,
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
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.point_of_sale_outlined),
            selectedIcon: Icon(Icons.point_of_sale_rounded),
            label: '收银查卡',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long_rounded),
            label: '今日账本',
          ),
          NavigationDestination(
            icon: Icon(Icons.people_outline_rounded),
            selectedIcon: Icon(Icons.people_rounded),
            label: '会员备份',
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
    required this.currentShopName,
  });

  final LedgerRepository repository;
  final StaffSession session;
  final String currentShopName;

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
    _nameCtrl = TextEditingController(text: widget.currentShopName);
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
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, inset + 24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Row(
              children: [
                Text(
                  '专属门店与账号设置',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
                Spacer(),
                Text(
                  '${AppConfig.appName} v${AppConfig.appVersion}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.inkMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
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
                    '当前老板账号：${widget.session.email}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    '本账号下的会员、流水与备份与其他老板账号完全隔离。',
                    style: TextStyle(fontSize: 12.5, color: AppTheme.inkMuted),
                  ),
                ],
              ),
            ),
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
        ),
      ),
    );
  }
}
