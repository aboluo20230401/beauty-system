import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../config/app_config.dart';
import '../../core/app_theme.dart';
import '../../data/ledger_repository.dart';
import '../../data/models/ledger_models.dart';

class PlatformAdminPage extends StatefulWidget {
  const PlatformAdminPage({super.key, required this.repository});

  final LedgerRepository repository;

  @override
  State<PlatformAdminPage> createState() => _PlatformAdminPageState();
}

class _PlatformAdminPageState extends State<PlatformAdminPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('平台超管后台'),
        bottom: TabBar(
          controller: _tabCtrl,
          isScrollable: false,
          tabs: const [
            Tab(text: '门店收费'),
            Tab(text: '找回密码'),
            Tab(text: '激活卡密'),
            Tab(text: '客服配置'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabCtrl,
        children: [
          _AdminShopsTab(repository: widget.repository),
          _AdminPasswordTab(repository: widget.repository),
          _AdminCodesTab(repository: widget.repository),
          _AdminConfigTab(repository: widget.repository),
        ],
      ),
    );
  }
}

class _AdminShopsTab extends StatefulWidget {
  const _AdminShopsTab({required this.repository});
  final LedgerRepository repository;

  @override
  State<_AdminShopsTab> createState() => _AdminShopsTabState();
}

class _AdminShopsTabState extends State<_AdminShopsTab> {
  final _searchCtrl = TextEditingController();
  List<AdminShopItem> _shops = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list =
          await widget.repository.adminListShops(query: _searchCtrl.text);
      if (!mounted) return;
      setState(() => _shops = list);
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _grant(AdminShopItem shop, String action,
      {int days = 31, required String label}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('确认对「${shop.shopName}」执行$label？'),
        content: Text(
          '老板：${shop.ownerName.isEmpty ? '未填' : shop.ownerName}（${AppConfig.formatAccountDisplay(shop.ownerEmail, phone: shop.ownerPhone)}）',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await widget.repository.adminGrantLicense(
        shopOwnerId: shop.ownerId,
        action: action,
        days: days,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已为「${shop.shopName}」执行$label')),
      );
      await _load();
    } on LedgerException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dtFmt = DateFormat('yyyy-MM-dd');
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: '搜门店名 / 老板姓名 / 手机号',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
              ),
            ),
            onSubmitted: (_) => _load(),
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: _loading && _shops.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Text(_error!))
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                        itemCount: _shops.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, idx) {
                          final s = _shops[idx];
                          final (bg, fg) = switch (s.licenseStatus) {
                            LicenseStatus.active => (
                                AppTheme.primarySoft,
                                AppTheme.primary
                              ),
                            LicenseStatus.pendingActivation => (
                                AppTheme.amberSoft,
                                AppTheme.amber
                              ),
                            LicenseStatus.expired => (
                                AppTheme.dangerSoft,
                                AppTheme.danger
                              ),
                            LicenseStatus.suspended => (
                                AppTheme.border,
                                AppTheme.inkMuted
                              ),
                          };
                          final expiryText = s.licensePlan == 'lifetime'
                              ? '永久授权'
                              : (s.licenseExpiresAt != null
                                  ? '到期：${dtFmt.format(s.licenseExpiresAt!.toLocal())}'
                                  : '尚未开通');
                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          s.shopName,
                                          style: const TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: bg,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          s.licenseStatus.label,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: fg,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '老板：${s.ownerName.isEmpty ? '未填' : s.ownerName} · ${AppConfig.formatAccountDisplay(s.ownerEmail, phone: s.ownerPhone)}',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: AppTheme.inkMuted,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '$expiryText · 会员 ${s.memberCount} 人 · 在职员工 ${s.staffCount} 人',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: AppTheme.inkMuted,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      ActionChip(
                                        label: const Text('+1个月'),
                                        onPressed: _busy
                                            ? null
                                            : () => _grant(s, 'monthly',
                                                days: 31, label: '续费 1 个月'),
                                      ),
                                      ActionChip(
                                        label: const Text('+1年'),
                                        onPressed: _busy
                                            ? null
                                            : () => _grant(s, 'yearly',
                                                days: 366, label: '续费 1 年'),
                                      ),
                                      ActionChip(
                                        label: const Text('永久版'),
                                        onPressed: _busy
                                            ? null
                                            : () => _grant(s, 'lifetime',
                                                days: 0, label: '开通永久授权'),
                                      ),
                                      ActionChip(
                                        label: const Text(
                                          '停用',
                                          style:
                                              TextStyle(color: AppTheme.danger),
                                        ),
                                        onPressed: _busy
                                            ? null
                                            : () => _grant(s, 'suspend',
                                                days: 0, label: '停用授权'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ),
      ],
    );
  }
}

class _AdminPasswordTab extends StatefulWidget {
  const _AdminPasswordTab({required this.repository});
  final LedgerRepository repository;

  @override
  State<_AdminPasswordTab> createState() => _AdminPasswordTabState();
}

class _AdminPasswordTabState extends State<_AdminPasswordTab> {
  final _searchCtrl = TextEditingController();
  List<PasswordResetRequestItem> _requests = [];
  List<AdminUserItem> _users = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await Future.wait([
        widget.repository.adminListResetRequests(),
        widget.repository.adminSearchUsers(query: _searchCtrl.text),
      ]);
      if (!mounted) return;
      setState(() {
        _requests = res[0] as List<PasswordResetRequestItem>;
        _users = res[1] as List<AdminUserItem>;
      });
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _resetUserPassword({
    required String userId,
    required String label,
    required String account,
    String? requestId,
  }) async {
    final tempPwd = AppConfig.generateTempPassword();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('为「$label」重置临时密码'),
        content: Text(
          '登录账号：$account\n即将重置为 8 位临时密码：$tempPwd\n\n对方用此密码登录后将被强制要求修改为自己的新密码。确认执行？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认重置'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await widget.repository.adminResetUserPassword(
        targetUserId: userId,
        tempPassword: tempPwd,
        requestId: requestId,
      );
      if (!mounted) return;
      await Clipboard.setData(ClipboardData(text: tempPwd));
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('密码已重置并复制'),
          content: SelectableText(
            '用户：$label\n账号：$account\n临时密码：$tempPwd\n\n已自动复制，发微信给对方即可登录改密。',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('完成'),
            ),
          ],
        ),
      );
      await _load();
    } on LedgerException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rejectRequest(String requestId) async {
    setState(() => _busy = true);
    try {
      await widget.repository.adminRejectResetRequest(requestId);
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pendingReqs = _requests.where((r) => r.isPending).toList();
    final dtFmt = DateFormat('MM-dd HH:mm');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (pendingReqs.isNotEmpty) ...[
            Text(
              '待处理找回密码工单（${pendingReqs.length}）',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: AppTheme.danger,
              ),
            ),
            const SizedBox(height: 8),
            ...pendingReqs.map((r) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${r.realName}（${r.roleHint == 'owner' ? '老板' : '员工'}）· ${r.phone}',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '填报门店：${r.shopName.isEmpty ? '未填' : r.shopName} · 提交于 ${dtFmt.format(r.createdAt.toLocal())}',
                            style: const TextStyle(
                                fontSize: 12.5, color: AppTheme.inkMuted),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            r.matchedUserId != null
                                ? '系统匹配：${r.matchedRealName} / ${r.matchedShopName}'
                                : '未自动匹配到该手机号，请在下方手动搜索账号',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: r.matchedUserId != null
                                  ? AppTheme.primary
                                  : AppTheme.amber,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              if (r.matchedUserId != null) ...[
                                Expanded(
                                  child: FilledButton(
                                    onPressed: _busy
                                        ? null
                                        : () => _resetUserPassword(
                                              userId: r.matchedUserId!,
                                              label: r.matchedRealName.isEmpty
                                                  ? r.realName
                                                  : r.matchedRealName,
                                              account: r.phone,
                                              requestId: r.id,
                                            ),
                                    child: const Text('核实通过并重置密码'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              OutlinedButton(
                                onPressed:
                                    _busy ? null : () => _rejectRequest(r.id),
                                child: const Text('关闭工单'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                )),
            const SizedBox(height: 12),
          ],
          const Text(
            '全平台账号直查（一键重置老板或员工密码）',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: '输入手机号 / 真实姓名 / 门店名搜索',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
              ),
            ),
            onSubmitted: (_) => _load(),
          ),
          const SizedBox(height: 10),
          if (_loading && _users.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            Text(_error!, style: const TextStyle(color: AppTheme.danger))
          else
            ..._users.map((u) {
              final acc =
                  AppConfig.formatAccountDisplay(u.email, phone: u.phone);
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: ListTile(
                    title: Text(
                      '${u.realName}（${u.roleLabel}）',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      '$acc${u.shopName.isNotEmpty ? ' · ${u.shopName}' : ''}',
                    ),
                    trailing: FilledButton.tonal(
                      onPressed: _busy
                          ? null
                          : () => _resetUserPassword(
                                userId: u.userId,
                                label: u.realName,
                                account: acc,
                              ),
                      child: const Text('重置密码'),
                    ),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _AdminCodesTab extends StatefulWidget {
  const _AdminCodesTab({required this.repository});
  final LedgerRepository repository;

  @override
  State<_AdminCodesTab> createState() => _AdminCodesTabState();
}

class _AdminCodesTabState extends State<_AdminCodesTab> {
  String _planType = 'yearly';
  int _count = 1;
  final _noteCtrl = TextEditingController();
  List<ActivationCodeItem> _codes = [];
  bool _loading = true;
  bool _generating = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await widget.repository.adminListCodes(limit: 50);
      if (mounted) setState(() => _codes = list);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _generate() async {
    setState(() => _generating = true);
    try {
      final created = await widget.repository.adminGenerateCodes(
        planType: _planType,
        count: _count,
        note: _noteCtrl.text.trim(),
      );
      if (!mounted) return;
      final joined = created.map((c) => c.code).join('\n');
      await Clipboard.setData(ClipboardData(text: joined));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已生成 ${created.length} 个激活码并复制到剪贴板'),
        ),
      );
      _noteCtrl.clear();
      await _load();
    } on LedgerException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    '生成一次性激活卡密',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'monthly', label: Text('月卡')),
                      ButtonSegment(value: 'yearly', label: Text('年卡')),
                      ButtonSegment(value: 'lifetime', label: Text('永久版')),
                    ],
                    selected: {_planType},
                    onSelectionChanged: (s) =>
                        setState(() => _planType = s.first),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Text('生成数量：'),
                      const SizedBox(width: 8),
                      ...[1, 5, 10].map((n) => Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text('$n 个'),
                              selected: _count == n,
                              onSelected: (_) => setState(() => _count = n),
                            ),
                          )),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _noteCtrl,
                    decoration: const InputDecoration(
                      labelText: '备注（选填，如渠道或老板名）',
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _generating ? null : _generate,
                    icon: const Icon(Icons.confirmation_number_outlined),
                    label: Text(_generating ? '正在生成...' : '一键生成并复制激活码'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '卡密列表（最近 ${_codes.length} 条）',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          if (_loading && _codes.isEmpty)
            const Center(child: CircularProgressIndicator())
          else
            ..._codes.map((c) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    child: ListTile(
                      title: Text(
                        c.code,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1,
                          decoration:
                              c.isUsed ? TextDecoration.lineThrough : null,
                          color: c.isUsed ? AppTheme.inkMuted : AppTheme.primary,
                        ),
                      ),
                      subtitle: Text(
                        '${c.planLabel}${c.isUsed ? ' · 已由「${c.usedShopName}」核销' : ' · 未使用'}${c.note.isNotEmpty ? ' · ${c.note}' : ''}',
                      ),
                      trailing: c.isUsed
                          ? const Icon(Icons.check_circle,
                              color: AppTheme.inkMuted)
                          : IconButton(
                              icon: const Icon(Icons.copy_rounded),
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: c.code));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('已复制激活码 ${c.code}')),
                                );
                              },
                            ),
                    ),
                  ),
                )),
        ],
      ),
    );
  }
}

class _AdminConfigTab extends StatefulWidget {
  const _AdminConfigTab({required this.repository});
  final LedgerRepository repository;

  @override
  State<_AdminConfigTab> createState() => _AdminConfigTabState();
}

class _AdminConfigTabState extends State<_AdminConfigTab> {
  final _wechatCtrl = TextEditingController();
  final _pricingCtrl = TextEditingController();
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _wechatCtrl.dispose();
    _pricingCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final info = await widget.repository.getPlatformPublicInfo();
    if (!mounted) return;
    setState(() {
      _wechatCtrl.text = info.supportWechat;
      _pricingCtrl.text = info.pricingNotice;
      _loading = false;
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.repository.adminUpdatePlatformConfig(
        supportWechat: _wechatCtrl.text,
        pricingNotice: _pricingCtrl.text,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('客服联系方式与收费文案已保存，全网立即生效')),
      );
    } on LedgerException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  '在线更新客服微信与收费说明',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                const Text(
                  '保存后会实时展示在新老板「待开通授权」页面和「忘记密码」弹窗中，无需重新打包 APK。',
                  style: TextStyle(fontSize: 13, color: AppTheme.inkMuted),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _wechatCtrl,
                  decoration: const InputDecoration(
                    labelText: '平台客服微信号 / 联系电话',
                    hintText: '例如：微信 meiyetong888 / 手机 138xxxx',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _pricingCtrl,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: '收费套餐与开通指引文案',
                    hintText: '例如：月卡 39 元 / 年卡 299 元 / 永久版 699 元，加微信转账后秒级开通。',
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? '保存中...' : '保存并立即全网生效'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
