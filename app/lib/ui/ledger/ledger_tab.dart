import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../core/app_theme.dart';
import '../../core/money_format.dart';
import '../../core/phone_mask.dart';
import '../../data/ledger_repository.dart';
import '../../data/models/ledger_models.dart';

class LedgerTab extends StatefulWidget {
  const LedgerTab({
    super.key,
    required this.repository,
    required this.isOwner,
    required this.refreshSignal,
    required this.onDataChanged,
    required this.onAccessRevoked,
  });

  final LedgerRepository repository;
  final bool isOwner;
  final int refreshSignal;
  final VoidCallback onDataChanged;
  final VoidCallback onAccessRevoked;

  @override
  State<LedgerTab> createState() => _LedgerTabState();
}

class _LedgerTabState extends State<LedgerTab> {
  DateTime _selectedDay = DateTime.now();
  bool _loading = false;
  String? _error;
  List<LedgerEntry> _entries = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant LedgerTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal ||
        oldWidget.repository != widget.repository) {
      _load();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.repository.listLedgerEntries(
        localDay: _selectedDay,
      );
      if (!mounted) return;
      setState(() => _entries = list);
    } on StaffRemovedException {
      if (!mounted) return;
      widget.onAccessRevoked();
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '加载账本失败：$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDay,
      firstDate: DateTime(2024),
      lastDate: now,
    );
    if (picked != null) {
      setState(() => _selectedDay = picked);
      await _load();
    }
  }

  void _shiftDay(int deltaDays) {
    final next = _selectedDay.add(Duration(days: deltaDays));
    final today = DateTime.now();
    final todayEnd = DateTime(today.year, today.month, today.day, 23, 59, 59);
    if (next.isAfter(todayEnd)) return;
    setState(() => _selectedDay = next);
    _load();
  }

  Future<void> _confirmReverse(LedgerEntry entry) async {
    final reversed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _ReverseEntrySheet(
        repository: widget.repository,
        entry: entry,
      ),
    );

    if (reversed == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已完成红字冲正，会员余额已自动还原')),
      );
      widget.onDataChanged();
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = DailySummary.fromEntries(_entries);
    final now = DateTime.now();
    final isToday = _selectedDay.year == now.year &&
        _selectedDay.month == now.month &&
        _selectedDay.day == now.day;
    final dayLabel = isToday
        ? '今天 (${DateFormat('MM-dd').format(_selectedDay)})'
        : DateFormat('yyyy-MM-dd').format(_selectedDay);

    return Column(
      children: [
        Container(
          color: AppTheme.surface,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: () => _shiftDay(-1),
                    icon: const Icon(Icons.chevron_left_rounded, size: 28),
                  ),
                  Expanded(
                    child: InkWell(
                      onTap: _pickDate,
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.calendar_today_outlined, size: 16),
                            const SizedBox(width: 8),
                            Text(
                              dayLabel,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: isToday ? null : () => _shiftDay(1),
                    icon: const Icon(Icons.chevron_right_rounded, size: 28),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _SummaryBox(
                      label: '有效充值',
                      value: MoneyFormat.formatCents(summary.rechargeTotalCents),
                      color: AppTheme.primary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _SummaryBox(
                      label: '有效消费',
                      value: MoneyFormat.formatCents(summary.consumeTotalCents),
                      color: AppTheme.danger,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _SummaryBox(
                      label: '流水笔数',
                      value: '${summary.entryCount} 笔',
                      color: AppTheme.ink,
                    ),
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
            child: _buildList(),
          ),
        ),
      ],
    );
  }

  Widget _buildList() {
    if (_loading && _entries.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _entries.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 40),
          Text(_error!, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton(onPressed: _load, child: const Text('重试')),
        ],
      );
    }
    if (_entries.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: const [
          SizedBox(height: 60),
          Icon(Icons.receipt_long_outlined, size: 52, color: AppTheme.inkMuted),
          SizedBox(height: 10),
          Text(
            '当日暂无流水记录',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 16, color: AppTheme.inkMuted),
          ),
        ],
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      itemCount: _entries.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final e = _entries[index];
        return _LedgerEntryCard(
          entry: e,
          onReverse:
              (widget.isOwner && e.canReverse) ? () => _confirmReverse(e) : null,
        );
      },
    );
  }
}

class _SummaryBox extends StatelessWidget {
  const _SummaryBox({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.canvas,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(fontSize: 12, color: AppTheme.inkMuted)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LedgerEntryCard extends StatelessWidget {
  const _LedgerEntryCard({
    required this.entry,
    required this.onReverse,
  });

  final LedgerEntry entry;
  final VoidCallback? onReverse;

  @override
  Widget build(BuildContext context) {
    final timeStr = DateFormat('HH:mm:ss').format(entry.createdAt.toLocal());
    final Color tagBg;
    final Color tagFg;
    switch (entry.entryType) {
      case LedgerEntryType.recharge:
        tagBg = AppTheme.primarySoft;
        tagFg = AppTheme.primary;
      case LedgerEntryType.consume:
        tagBg = AppTheme.dangerSoft;
        tagFg = AppTheme.danger;
      case LedgerEntryType.voidReversal:
        tagBg = AppTheme.amberSoft;
        tagFg = AppTheme.amber;
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: tagBg,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    entry.entryType.label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: tagFg,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  entry.paymentChannel.label,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppTheme.inkMuted,
                  ),
                ),
                if (entry.isReversed) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTheme.border,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: const Text(
                      '已冲正',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.inkMuted,
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                Text(
                  timeStr,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppTheme.inkMuted,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${entry.memberName}  ·  ${PhoneMask.mask(entry.memberPhone)}',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          decoration: entry.isReversed
                              ? TextDecoration.lineThrough
                              : null,
                          color: entry.isReversed
                              ? AppTheme.inkMuted
                              : AppTheme.ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '操作后余额：${MoneyFormat.formatCents(entry.balanceAfterCents)}${entry.operatorName.isNotEmpty ? ' · 经手：${entry.operatorName}' : ''}${entry.note.isNotEmpty ? ' · ${entry.note}' : ''}',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTheme.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  MoneyFormat.formatCents(entry.amountCents, signed: true),
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w900,
                    color: entry.isReversed ? AppTheme.inkMuted : tagFg,
                    decoration:
                        entry.isReversed ? TextDecoration.lineThrough : null,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            if (onReverse != null) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(96, 48),
                    foregroundColor: AppTheme.danger,
                    side: BorderSide(
                      color: AppTheme.danger.withValues(alpha: 0.45),
                    ),
                  ),
                  onPressed: onReverse,
                  icon: const Icon(Icons.undo_rounded, size: 18),
                  label: const Text('撤销冲正'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReverseEntrySheet extends StatefulWidget {
  const _ReverseEntrySheet({
    required this.repository,
    required this.entry,
  });

  final LedgerRepository repository;
  final LedgerEntry entry;

  @override
  State<_ReverseEntrySheet> createState() => _ReverseEntrySheetState();
}

class _ReverseEntrySheetState extends State<_ReverseEntrySheet> {
  static const _uuid = Uuid();
  late final TextEditingController _noteCtrl;
  late final String _lockedRequestId;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _noteCtrl = TextEditingController(text: '金额录入错误，红字冲正');
    _lockedRequestId = _uuid.v4();
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.repository.reverseLedgerEntry(
        requestId: _lockedRequestId,
        targetEntry: widget.entry,
        note: _noteCtrl.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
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
        _error = '冲正失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.of(context).viewInsets.bottom;
    final entry = widget.entry;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, inset + 24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '确认撤销（红字冲正）',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: AppTheme.danger,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '原流水将永久保留并标记「已冲正」，系统会追加一笔相反金额的红字流水并自动还原会员余额。',
              style: TextStyle(fontSize: 13.5, color: AppTheme.inkMuted),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.dangerSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${entry.memberName}（${PhoneMask.mask(entry.memberPhone)}）',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '原${entry.entryType.label}：${MoneyFormat.formatCents(entry.amountCents, signed: true)}  →  冲正：${MoneyFormat.formatCents(-entry.amountCents, signed: true)}',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.danger,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _noteCtrl,
              enabled: !_submitting,
              decoration: const InputDecoration(
                labelText: '冲正原因',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: const TextStyle(color: AppTheme.danger),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _submitting
                        ? null
                        : () => Navigator.of(context).pop(false),
                    child: const Text('取消'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.danger,
                    ),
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
                        : const Text('确认红字冲正'),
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
