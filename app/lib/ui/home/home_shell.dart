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

  void _notifyDataChanged() {
    setState(() => _refreshSignal++);
  }

  Future<void> _confirmSignOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出登录'),
        content: Text(
          widget.session.isDemo
              ? '确认退出演示模式返回登录页？'
              : '当前账号：${widget.session.email}\n确认退出门店账本登录吗？',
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
    final titles = [AppConfig.shopName, '今日账本与冲正', '会员管理与备份'];
    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_tabIndex]),
        actions: [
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
