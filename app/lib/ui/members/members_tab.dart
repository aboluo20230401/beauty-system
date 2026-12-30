import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../core/app_theme.dart';
import '../../core/csv_exporter.dart';
import '../../core/money_format.dart';
import '../../core/phone_mask.dart';
import '../../data/ledger_repository.dart';
import '../../data/models/ledger_models.dart';
import '../cashier/transaction_sheets.dart';

enum _MemberSort { recent, balanceDesc }

class MembersTab extends StatefulWidget {
  const MembersTab({
    super.key,
    required this.repository,
    required this.shopName,
    required this.refreshSignal,
    required this.onDataChanged,
  });

  final LedgerRepository repository;
  final String shopName;
  final int refreshSignal;
  final VoidCallback onDataChanged;

  @override
  State<MembersTab> createState() => _MembersTabState();
}

class _MembersTabState extends State<MembersTab> {
  final _filterCtrl = TextEditingController();
  _MemberSort _sort = _MemberSort.recent;
  bool _loading = false;
  bool _exporting = false;
  String? _error;
  List<Member> _members = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant MembersTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal ||
        oldWidget.repository != widget.repository) {
      _load();
    }
  }

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.repository.listAllMembers();
      if (!mounted) return;
      setState(() => _members = list);
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '加载会员列表失败：$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _exportCsv() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final members = await widget.repository.listAllMembers();
      final entries = await widget.repository.listAllLedgerEntries();
      await CsvExporter.exportAndShare(
        members: members,
        entries: entries,
        shopName: widget.shopName,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已生成备份（${members.length} 位会员 / ${entries.length} 笔流水），可保存到手机或微信收藏',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出备份失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _openDetail(Member member) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MemberDetailPage(
          repository: widget.repository,
          initialMember: member,
        ),
      ),
    );
    if (changed == true && mounted) {
      widget.onDataChanged();
      await _load();
    }
  }

  List<Member> _visibleMembers() {
    final q = _filterCtrl.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? List<Member>.from(_members)
        : _members
            .where((m) =>
                m.name.toLowerCase().contains(q) ||
                m.phone.toLowerCase().contains(q))
            .toList();
    if (_sort == _MemberSort.balanceDesc) {
      filtered.sort((a, b) => b.balanceCents.compareTo(a.balanceCents));
    } else {
      filtered.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    }
    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    final totalBalanceCents =
        _members.fold<int>(0, (acc, m) => acc + m.balanceCents);
    final visible = _visibleMembers();

    return Column(
      children: [
        Container(
          color: AppTheme.surface,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppTheme.canvas,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '会员总数',
                            style: TextStyle(
                                fontSize: 12, color: AppTheme.inkMuted),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${_members.length} 人',
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppTheme.primarySoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '全部会员总余额（待消费负债）',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.primary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            MoneyFormat.formatCents(totalBalanceCents),
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.primary,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _exporting ? null : _exportCsv,
                icon: _exporting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.download_rounded),
                label: Text(
                  _exporting ? '正在生成 CSV 备份...' : '一键导出全部会员与流水 CSV 备份',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _filterCtrl,
                      decoration: const InputDecoration(
                        hintText: '筛选姓名或手机号',
                        prefixIcon: Icon(Icons.filter_list_rounded),
                        isDense: true,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SegmentedButton<_MemberSort>(
                    segments: const [
                      ButtonSegment(
                        value: _MemberSort.recent,
                        label: Text('活跃'),
                      ),
                      ButtonSegment(
                        value: _MemberSort.balanceDesc,
                        label: Text('余额'),
                      ),
                    ],
                    selected: {_sort},
                    onSelectionChanged: (s) =>
                        setState(() => _sort = s.first),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: AppTheme.border),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: _loading && _members.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : _error != null && _members.isEmpty
                    ? ListView(
                        padding: const EdgeInsets.all(24),
                        children: [
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: _load,
                            child: const Text('重试'),
                          ),
                        ],
                      )
                    : visible.isEmpty
                        ? ListView(
                            padding: const EdgeInsets.all(32),
                            children: const [
                              Text(
                                '没有匹配的会员记录',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: AppTheme.inkMuted),
                              ),
                            ],
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                            itemCount: visible.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final m = visible[index];
                              return Card(
                                child: ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 8,
                                  ),
                                  onTap: () => _openDetail(m),
                                  title: Text(
                                    m.name,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '${PhoneMask.mask(m.phone)}${m.note.isNotEmpty ? ' · ${m.note}' : ''}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        MoneyFormat.formatCents(m.balanceCents),
                                        style: TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w800,
                                          color: m.balanceCents > 0
                                              ? AppTheme.primary
                                              : AppTheme.inkMuted,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures()
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      const Icon(Icons.chevron_right_rounded),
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

class MemberDetailPage extends StatefulWidget {
  const MemberDetailPage({
    super.key,
    required this.repository,
    required this.initialMember,
  });

  final LedgerRepository repository;
  final Member initialMember;

  @override
  State<MemberDetailPage> createState() => _MemberDetailPageState();
}

class _MemberDetailPageState extends State<MemberDetailPage> {
  late Member _member;
  bool _dirty = false;
  bool _loading = false;
  List<LedgerEntry> _entries = [];

  @override
  void initState() {
    super.initState();
    _member = widget.initialMember;
    _reload();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    try {
      final allMembers = await widget.repository.listAllMembers();
      final latest = allMembers.where((m) => m.id == _member.id).firstOrNull;
      final history = await widget.repository.listLedgerEntries(
        memberId: _member.id,
        limit: 100,
      );
      if (!mounted) return;
      setState(() {
        if (latest != null) _member = latest;
        _entries = history;
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _editProfile() async {
    final updated = await showModalBottomSheet<Member>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _EditMemberProfileSheet(
        repository: widget.repository,
        member: _member,
      ),
    );

    if (updated != null && mounted) {
      setState(() {
        _member = updated;
        _dirty = true;
      });
      await _reload();
    }
  }

  Future<void> _doTransaction(
    LedgerEntryType type, {
    int? presetAmountCents,
    String? presetNote,
  }) async {
    final receipt = await showTransactionFlow(
      context,
      repository: widget.repository,
      member: _member,
      entryType: type,
      presetAmountCents: presetAmountCents,
      presetNote: presetNote,
    );
    if (receipt != null && mounted) {
      _dirty = true;
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_dirty);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_member.name),
          leading: IconButton(
            onPressed: () => Navigator.of(context).pop(_dirty),
            icon: const Icon(Icons.arrow_back),
          ),
          actions: [
            TextButton.icon(
              onPressed: _editProfile,
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('改资料'),
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _member.name,
                                  style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '完整手机号：${_member.phone}',
                                  style: const TextStyle(
                                    color: AppTheme.inkMuted,
                                  ),
                                ),
                                if (_member.note.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    '备注：${_member.note}',
                                    style: const TextStyle(
                                      color: AppTheme.inkMuted,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              const Text(
                                '当前余额',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.inkMuted,
                                ),
                              ),
                              Text(
                                MoneyFormat.formatCents(_member.balanceCents),
                                style: const TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w900,
                                  color: AppTheme.primary,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: AppTheme.danger,
                              ),
                              onPressed: _member.balanceCents > 0
                                  ? () => _doTransaction(
                                        LedgerEntryType.consume,
                                      )
                                  : null,
                              child: const Text('消费扣款'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              onPressed: () =>
                                  _doTransaction(LedgerEntryType.recharge),
                              child: const Text('扫码充值'),
                            ),
                          ),
                        ],
                      ),
                      if (_member.balanceCents > 0) ...[
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.amber,
                            side: const BorderSide(color: AppTheme.amber),
                          ),
                          onPressed: () => _doTransaction(
                            LedgerEntryType.consume,
                            presetAmountCents: _member.balanceCents,
                            presetNote: '退卡清零',
                          ),
                          icon: const Icon(Icons.cleaning_services_outlined,
                              size: 18),
                          label: const Text('退卡清零（全额结清余额）'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                '个人历史流水（最近 ${_entries.length} 笔）',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.inkMuted,
                ),
              ),
              const SizedBox(height: 10),
              if (_loading && _entries.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_entries.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      '该会员暂无充值或消费记录',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.inkMuted),
                    ),
                  ),
                )
              else
                ..._entries.map((e) {
                  final dt = DateFormat('yyyy-MM-dd HH:mm')
                      .format(e.createdAt.toLocal());
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Card(
                      child: ListTile(
                        title: Row(
                          children: [
                            Text(
                              '${e.entryType.label} · ${e.paymentChannel.label}',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                decoration: e.isReversed
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                            if (e.isReversed) ...[
                              const SizedBox(width: 6),
                              const Text(
                                '(已冲正)',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.inkMuted,
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          '$dt · 余额 ${MoneyFormat.formatCents(e.balanceAfterCents)}${e.note.isNotEmpty ? ' · ${e.note}' : ''}',
                        ),
                        trailing: Text(
                          MoneyFormat.formatCents(e.amountCents, signed: true),
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: e.amountCents > 0
                                ? AppTheme.primary
                                : AppTheme.danger,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditMemberProfileSheet extends StatefulWidget {
  const _EditMemberProfileSheet({
    required this.repository,
    required this.member,
  });

  final LedgerRepository repository;
  final Member member;

  @override
  State<_EditMemberProfileSheet> createState() =>
      _EditMemberProfileSheetState();
}

class _EditMemberProfileSheetState extends State<_EditMemberProfileSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _noteCtrl;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.member.name);
    _phoneCtrl = TextEditingController(text: widget.member.phone);
    _noteCtrl = TextEditingController(text: widget.member.note);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final res = await widget.repository.updateMemberProfile(
        memberId: widget.member.id,
        name: _nameCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        note: _noteCtrl.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(res);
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
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '修改会员基础资料',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              const Text(
                '余额受账本保护，仅可通过充值、扣款或红字冲正变更。',
                style: TextStyle(fontSize: 12.5, color: AppTheme.inkMuted),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _nameCtrl,
                enabled: !_saving,
                decoration: const InputDecoration(labelText: '姓名 *'),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? '请输入姓名' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _phoneCtrl,
                enabled: !_saving,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: '手机号 *'),
                validator: (v) =>
                    PhoneMask.isValid(v ?? '') ? null : '请输入至少 4 位有效号码',
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _noteCtrl,
                enabled: !_saving,
                decoration: const InputDecoration(labelText: '备注'),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: const TextStyle(color: AppTheme.danger)),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _saving ? null : _submit,
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('保存修改'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
