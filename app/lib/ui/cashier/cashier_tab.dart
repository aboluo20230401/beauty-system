import 'dart:async';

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
            style: const TextStyle(fontSize: 15, color: AppTheme.inkMuted, height: 1.5),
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
    required this.onConsume,
    required this.onRecharge,
  });

  final Member member;
  final VoidCallback onConsume;
  final VoidCallback onRecharge;

  @override
  Widget build(BuildContext context) {
    final hasBalance = member.balanceCents > 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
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
                      style: TextStyle(fontSize: 12, color: AppTheme.inkMuted),
                    ),
                    Text(
                      MoneyFormat.formatCents(member.balanceCents),
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        color: hasBalance ? AppTheme.primary : AppTheme.inkMuted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 14),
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
