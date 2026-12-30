import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_theme.dart';
import '../../core/money_format.dart';
import '../../core/phone_mask.dart';
import '../../data/ledger_repository.dart';
import '../../data/models/ledger_models.dart';
import 'transaction_sheets.dart';

class CashierTab extends StatefulWidget {
  const CashierTab({
    super.key,
    required this.repository,
    required this.isOwner,
    required this.staffMaxAmountCents,
    required this.refreshSignal,
    required this.onDataChanged,
    required this.onAccessRevoked,
  });

  final LedgerRepository repository;
  final bool isOwner;
  final int staffMaxAmountCents;
  final int refreshSignal;
  final VoidCallback onDataChanged;
  final VoidCallback onAccessRevoked;

  @override
  State<CashierTab> createState() => _CashierTabState();
}

class _CashierTabState extends State<CashierTab> {
  final _searchCtrl = TextEditingController();
  bool _numericKeyboard = true;
  bool _loading = false;
  String? _error;
  List<Member> _members = [];
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _loadMembers();
  }

  @override
  void didUpdateWidget(covariant CashierTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal ||
        oldWidget.repository != widget.repository) {
      _loadMembers();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadMembers() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.repository.searchMembers(_searchCtrl.text);
      if (!mounted) return;
      setState(() => _members = list);
    } on StaffRemovedException {
      if (!mounted) return;
      widget.onAccessRevoked();
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '加载失败：$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 220), _loadMembers);
  }

  Future<void> _handleCreateMember() async {
    final res = await showCreateMemberSheet(
      context,
      repository: widget.repository,
      initialQuery: _searchCtrl.text,
      onAccessRevoked: widget.onAccessRevoked,
    );
    if (res == null || !mounted) return;
    widget.onDataChanged();
    await _loadMembers();
    if (res.openRecharge && mounted) {
      await _handleTransaction(res.member, LedgerEntryType.recharge);
    }
  }

  Future<void> _handleTransaction(
    Member member,
    LedgerEntryType entryType,
  ) async {
    final receipt = await showTransactionFlow(
      context,
      repository: widget.repository,
      member: member,
      entryType: entryType,
      isOwner: widget.isOwner,
      staffMaxAmountCents: widget.staffMaxAmountCents,
      onAccessRevoked: widget.onAccessRevoked,
    );
    if (receipt != null && mounted) {
      widget.onDataChanged();
      await _loadMembers();
    }
  }

  Future<void> _openMemberHistory(Member member) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _MemberHistorySheet(
        repository: widget.repository,
        member: member,
        onAccessRevoked: widget.onAccessRevoked,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchCtrl.text.trim();
    return Column(
      children: [
        Container(
          color: AppTheme.surface,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: ValueKey(_numericKeyboard),
                      controller: _searchCtrl,
                      keyboardType: _numericKeyboard
                          ? TextInputType.phone
                          : TextInputType.text,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                      decoration: InputDecoration(
                        hintText: _numericKeyboard
                            ? '输入手机号或后4位查卡'
                            : '输入会员姓名搜索',
                        prefixIcon: const Icon(Icons.search, size: 24),
                        suffixIcon: query.isEmpty
                            ? null
                            : IconButton(
                                onPressed: () {
                                  _searchCtrl.clear();
                                  _loadMembers();
                                },
                                icon: const Icon(Icons.cancel_outlined),
                              ),
                      ),
                      onChanged: _onQueryChanged,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: _numericKeyboard ? '切换姓名键盘' : '切换数字键盘',
                    child: IconButton.filledTonal(
                      style: IconButton.styleFrom(
                        minimumSize: const Size(52, 52),
                      ),
                      onPressed: () {
                        setState(() => _numericKeyboard = !_numericKeyboard);
                      },
                      icon: Icon(
                        _numericKeyboard
                            ? Icons.abc_rounded
                            : Icons.dialpad_rounded,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(
                    query.isEmpty
                        ? (widget.isOwner
                            ? '最近活跃会员（共 ${_members.length} 位）'
                            : '请输手机号后4位或姓名精准查卡')
                        : '匹配「$query」的会员（${_members.length} 位）',
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppTheme.inkMuted,
                    ),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: _handleCreateMember,
                    icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                    label: const Text('新建会员'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: AppTheme.border),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _loadMembers,
            child: _buildBody(query),
          ),
        ),
      ],
    );
  }

  Widget _buildBody(String query) {
    if (_loading && _members.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _members.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 40),
          Text(_error!, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton(onPressed: _loadMembers, child: const Text('重试')),
        ],
      );
    }
    if (_members.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 48),
          const Icon(Icons.person_search_outlined,
              size: 56, color: AppTheme.inkMuted),
          const SizedBox(height: 12),
          Text(
            query.isEmpty
                ? (widget.isOwner
                    ? '暂无会员，点击下方立即建档'
                    : '为保护门店客源，员工端不展示全量名单\n请让顾客报手机号后 4 位或姓名进行精准检索')
                : (!widget.isOwner && query.length < 2
                    ? '请至少输入 2 位手机号尾号或姓名关键字'
                    : '未找到与「$query」匹配的会员'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              color: AppTheme.inkMuted,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _handleCreateMember,
            icon: const Icon(Icons.person_add_alt_1_rounded),
            label: Text(query.isEmpty ? '新建首位会员' : '用「$query」快速建档'),
          ),
        ],
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      itemCount: _members.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final member = _members[index];
        return _MemberCashierCard(
          member: member,
          onViewHistory: () => _openMemberHistory(member),
          onConsume: () => _handleTransaction(member, LedgerEntryType.consume),
          onRecharge: () =>
              _handleTransaction(member, LedgerEntryType.recharge),
        );
      },
    );
  }
}

class _MemberCashierCard extends StatelessWidget {
  const _MemberCashierCard({
    required this.member,
    required this.onViewHistory,
    required this.onConsume,
    required this.onRecharge,
  });

  final Member member;
  final VoidCallback onViewHistory;
  final VoidCallback onConsume;
  final VoidCallback onRecharge;

  @override
  Widget build(BuildContext context) {
    final hasBalance = member.balanceCents > 0;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: onViewHistory,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  member.name,
                                  style: const TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.ink,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.canvas,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: AppTheme.border),
                                ),
                                child: Text(
                                  '尾号 ${PhoneMask.last4(member.phone)}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.ink,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            PhoneMask.mask(member.phone),
                            style: const TextStyle(
                              fontSize: 14,
                              color: AppTheme.inkMuted,
                            ),
                          ),
                          if (member.note.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              member.note,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.inkMuted,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        const Text(
                          '卡内余额',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.inkMuted,
                          ),
                        ),
                        Text(
                          MoneyFormat.formatCents(member.balanceCents),
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            color: hasBalance
                                ? AppTheme.primary
                                : AppTheme.inkMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '消费记录',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: AppTheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 16,
                              color: AppTheme.primary,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.danger,
                    ),
                    onPressed: hasBalance ? onConsume : null,
                    icon: const Icon(Icons.remove_circle_outline, size: 20),
                    label: const Text('消费扣款'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.primary,
                      side: const BorderSide(
                        color: AppTheme.primary,
                        width: 1.4,
                      ),
                    ),
                    onPressed: onRecharge,
                    icon: const Icon(Icons.qr_code_2_rounded, size: 20),
                    label: const Text('扫码充值'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

enum _HistoryFilter { all, consumeOnly, rechargeOnly }

/// 顾客全部消费与充值明细抽屉（老板与员工点击收银卡片上的用户名/余额栏均可查看，按日期由近到远排列）
class _MemberHistorySheet extends StatefulWidget {
  const _MemberHistorySheet({
    required this.repository,
    required this.member,
    required this.onAccessRevoked,
  });

  final LedgerRepository repository;
  final Member member;
  final VoidCallback onAccessRevoked;

  @override
  State<_MemberHistorySheet> createState() => _MemberHistorySheetState();
}

class _MemberHistorySheetState extends State<_MemberHistorySheet> {
  _HistoryFilter _filter = _HistoryFilter.all;
  bool _loading = true;
  String? _error;
  List<LedgerEntry> _entries = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.repository.listLedgerEntries(
        memberId: widget.member.id,
        limit: 500,
      );
      // 兜底确保严格按时间从近到远（由上向下）排序
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      if (!mounted) return;
      setState(() => _entries = list);
    } on StaffRemovedException {
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onAccessRevoked();
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '加载记录失败：$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<LedgerEntry> _filteredEntries() {
    switch (_filter) {
      case _HistoryFilter.all:
        return _entries;
      case _HistoryFilter.consumeOnly:
        return _entries
            .where((e) => e.entryType == LedgerEntryType.consume)
            .toList();
      case _HistoryFilter.rechargeOnly:
        return _entries
            .where((e) => e.entryType == LedgerEntryType.recharge)
            .toList();
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _filteredEntries();
    final dtFmt = DateFormat('yyyy-MM-dd HH:mm');
    final maxH = MediaQuery.of(context).size.height * 0.82;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${widget.member.name} · 消费记录',
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${PhoneMask.mask(widget.member.phone)} · 当前余额 ${MoneyFormat.formatCents(widget.member.balanceCents)}',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTheme.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Row(
              children: [
                Expanded(
                  child: SegmentedButton<_HistoryFilter>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: _HistoryFilter.all,
                        label: Text('全部记录'),
                      ),
                      ButtonSegment(
                        value: _HistoryFilter.consumeOnly,
                        label: Text('仅看消费'),
                      ),
                      ButtonSegment(
                        value: _HistoryFilter.rechargeOnly,
                        label: Text('仅看充值'),
                      ),
                    ],
                    selected: {_filter},
                    onSelectionChanged: (s) =>
                        setState(() => _filter = s.first),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppTheme.border),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              child: _loading && _entries.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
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
                              padding: const EdgeInsets.all(36),
                              children: const [
                                Icon(Icons.receipt_long_outlined,
                                    size: 48, color: AppTheme.inkMuted),
                                SizedBox(height: 10),
                                Text(
                                  '暂无相关记录',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: AppTheme.inkMuted,
                                  ),
                                ),
                              ],
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                              itemCount: visible.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, idx) {
                                final e = visible[idx];
                                final (tagBg, tagFg) = switch (e.entryType) {
                                  LedgerEntryType.recharge => (
                                      AppTheme.primarySoft,
                                      AppTheme.primary
                                    ),
                                  LedgerEntryType.consume => (
                                      AppTheme.dangerSoft,
                                      AppTheme.danger
                                    ),
                                  LedgerEntryType.voidReversal => (
                                      AppTheme.amberSoft,
                                      AppTheme.amber
                                    ),
                                };
                                return Card(
                                  child: Padding(
                                    padding: const EdgeInsets.all(13),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 7,
                                                      vertical: 2,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: tagBg,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              5),
                                                    ),
                                                    child: Text(
                                                      e.entryType.label,
                                                      style: TextStyle(
                                                        fontSize: 11.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: tagFg,
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Text(
                                                    e.paymentChannel.label,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      color: AppTheme.inkMuted,
                                                    ),
                                                  ),
                                                  if (e.isReversed) ...[
                                                    const SizedBox(width: 6),
                                                    Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                        horizontal: 5,
                                                        vertical: 1,
                                                      ),
                                                      decoration: BoxDecoration(
                                                        color: AppTheme.border,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(4),
                                                      ),
                                                      child: const Text(
                                                        '已冲正',
                                                        style: TextStyle(
                                                          fontSize: 10.5,
                                                          color:
                                                              AppTheme.inkMuted,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                              const SizedBox(height: 6),
                                              Text(
                                                dtFmt.format(
                                                    e.createdAt.toLocal()),
                                                style: const TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w600,
                                                  fontFeatures: [
                                                    FontFeature.tabularFigures()
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                '操作后余额：${MoneyFormat.formatCents(e.balanceAfterCents)}${e.operatorName.isNotEmpty ? ' · 经手：${e.operatorName}' : ''}${e.note.isNotEmpty ? ' · ${e.note}' : ''}',
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  color: AppTheme.inkMuted,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Text(
                                          MoneyFormat.formatCents(
                                            e.amountCents,
                                            signed: true,
                                          ),
                                          style: TextStyle(
                                            fontSize: 19,
                                            fontWeight: FontWeight.w900,
                                            color: e.isReversed
                                                ? AppTheme.inkMuted
                                                : tagFg,
                                            decoration: e.isReversed
                                                ? TextDecoration.lineThrough
                                                : null,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures()
                                            ],
                                          ),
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
      ),
    );
  }
}
