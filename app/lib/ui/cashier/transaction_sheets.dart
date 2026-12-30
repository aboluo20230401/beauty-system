import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../config/app_config.dart';
import '../../core/app_theme.dart';
import '../../core/money_format.dart';
import '../../core/phone_mask.dart';
import '../../data/ledger_repository.dart';
import '../../data/models/ledger_models.dart';

/// 新建会员建档弹窗（支持建档后可选立即进入扫码充值）
Future<({Member member, bool openRecharge})?> showCreateMemberSheet(
  BuildContext context, {
  required LedgerRepository repository,
  String initialQuery = '',
  VoidCallback? onAccessRevoked,
}) {
  return showModalBottomSheet<({Member member, bool openRecharge})>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => _CreateMemberSheet(
      repository: repository,
      initialQuery: initialQuery,
      onAccessRevoked: onAccessRevoked,
    ),
  );
}

class _CreateMemberSheet extends StatefulWidget {
  const _CreateMemberSheet({
    required this.repository,
    required this.initialQuery,
    this.onAccessRevoked,
  });

  final LedgerRepository repository;
  final String initialQuery;
  final VoidCallback? onAccessRevoked;

  @override
  State<_CreateMemberSheet> createState() => _CreateMemberSheetState();
}

class _CreateMemberSheetState extends State<_CreateMemberSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  final _noteCtrl = TextEditingController();
  bool _goRecharge = true;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final isNumeric = RegExp(r'^\d+$').hasMatch(widget.initialQuery.trim());
    _nameCtrl = TextEditingController(
      text: isNumeric ? '' : widget.initialQuery.trim(),
    );
    _phoneCtrl = TextEditingController(
      text: isNumeric ? widget.initialQuery.trim() : '',
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final member = await widget.repository.createMember(
        name: _nameCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        note: _noteCtrl.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop((member: member, openRecharge: _goRecharge));
    } on StaffRemovedException {
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onAccessRevoked?.call();
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '建档失败：$e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, bottomInset + 24),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Text(
                    '新建会员档案',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: _submitting ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _nameCtrl,
                enabled: !_submitting,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '顾客姓名 / 称呼 *',
                  hintText: '例如：张女士、王先生',
                ),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? '请输入顾客姓名或称呼' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _phoneCtrl,
                enabled: !_submitting,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '手机号 *',
                  hintText: '用于完整手机号或报后4位快速查卡',
                ),
                validator: (v) =>
                    PhoneMask.isValid(v ?? '') ? null : '请输入至少 4 位有效号码',
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _noteCtrl,
                enabled: !_submitting,
                decoration: const InputDecoration(
                  labelText: '备注（选填）',
                  hintText: '例如：偏爱短发、常用发色等',
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                value: _goRecharge,
                onChanged: _submitting
                    ? null
                    : (v) => setState(() => _goRecharge = v),
                contentPadding: EdgeInsets.zero,
                title: const Text('建档后立即进入扫码充值'),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: const TextStyle(color: AppTheme.danger)),
              ],
              const SizedBox(height: 12),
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
                    : Text(_goRecharge ? '保存并去充值' : '保存会员档案'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 发起消费扣款或扫码充值（两步：输入金额 -> 大字二次确认抽屉[锁定 request_id] -> 全屏结果页）
Future<TransactionReceipt?> showTransactionFlow(
  BuildContext context, {
  required LedgerRepository repository,
  required Member member,
  required LedgerEntryType entryType,
  bool isOwner = true,
  int staffMaxAmountCents = 0,
  int? presetAmountCents,
  String? presetNote,
  VoidCallback? onAccessRevoked,
}) async {
  assert(entryType == LedgerEntryType.recharge ||
      entryType == LedgerEntryType.consume);

  final receipt = await showModalBottomSheet<TransactionReceipt>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => _TransactionInputSheet(
      repository: repository,
      member: member,
      entryType: entryType,
      isOwner: isOwner,
      staffMaxAmountCents: staffMaxAmountCents,
      presetAmountCents: presetAmountCents,
      presetNote: presetNote,
      onAccessRevoked: onAccessRevoked,
    ),
  );

  if (receipt != null && context.mounted) {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => TransactionReceiptScreen(receipt: receipt),
      ),
    );
  }
  return receipt;
}

class _TransactionInputSheet extends StatefulWidget {
  const _TransactionInputSheet({
    required this.repository,
    required this.member,
    required this.entryType,
    this.isOwner = true,
    this.staffMaxAmountCents = 0,
    this.presetAmountCents,
    this.presetNote,
    this.onAccessRevoked,
  });

  final LedgerRepository repository;
  final Member member;
  final LedgerEntryType entryType;
  final bool isOwner;
  final int staffMaxAmountCents;
  final int? presetAmountCents;
  final String? presetNote;
  final VoidCallback? onAccessRevoked;

  @override
  State<_TransactionInputSheet> createState() => _TransactionInputSheetState();
}

class _TransactionInputSheetState extends State<_TransactionInputSheet> {
  static const _uuid = Uuid();

  late final TextEditingController _amountCtrl;
  late final TextEditingController _noteCtrl;
  PaymentChannel _channel = PaymentChannel.wechatQr;

  /// 当进入“第二步大字确认”时生成并锁定唯一 request_id，弱网重试必须复用同一 ID
  bool _confirmStep = false;
  String? _lockedRequestId;
  int? _lockedAmountCents;
  bool _submitting = false;
  String? _error;

  bool get _isRecharge => widget.entryType == LedgerEntryType.recharge;

  @override
  void initState() {
    super.initState();
    _amountCtrl = TextEditingController(
      text: widget.presetAmountCents != null
          ? MoneyFormat.formatPlain(widget.presetAmountCents!)
          : '',
    );
    _noteCtrl = TextEditingController(text: widget.presetNote ?? '');
    if (!_isRecharge) {
      _channel = PaymentChannel.balance;
    }
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _goToConfirmStep() {
    final cents = MoneyFormat.parsePositiveYuanToCents(_amountCtrl.text);
    if (cents == null) {
      setState(() => _error = '请输入大于 0 的有效金额（最多两位小数）');
      return;
    }
    if (!_isRecharge && cents > widget.member.balanceCents) {
      setState(() => _error =
          '余额不足：当前余额 ${MoneyFormat.formatCents(widget.member.balanceCents)}，无法扣款 ${MoneyFormat.formatCents(cents)}');
      return;
    }
    if (!widget.isOwner &&
        widget.staffMaxAmountCents > 0 &&
        cents > widget.staffMaxAmountCents) {
      setState(() => _error =
          '单笔金额超出员工操作限额（上限 ${MoneyFormat.formatCents(widget.staffMaxAmountCents)}），请联系老板亲自操作');
      return;
    }
    setState(() {
      _error = null;
      _confirmStep = true;
      _lockedAmountCents = cents;
      _lockedRequestId = _uuid.v4();
    });
  }

  void _backToEdit() {
    if (_submitting) return;
    setState(() {
      _confirmStep = false;
      _lockedRequestId = null;
      _lockedAmountCents = null;
      _error = null;
    });
  }

  Future<void> _submitConfirmed() async {
    if (_submitting) return;
    final amountCents = _lockedAmountCents;
    final requestId = _lockedRequestId;
    if (amountCents == null || requestId == null) return;

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final receipt = await widget.repository.recordTransaction(
        requestId: requestId,
        member: widget.member,
        entryType: widget.entryType,
        amountCents: amountCents,
        paymentChannel: _isRecharge ? _channel : PaymentChannel.balance,
        note: _noteCtrl.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(receipt);
    } on StaffRemovedException {
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onAccessRevoked?.call();
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '提交失败，可直接点「确认」安全重试（幂等防重已保护）：$e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, bottomInset + 24),
      child: SingleChildScrollView(
        child: _confirmStep ? _buildConfirmView() : _buildInputView(),
      ),
    );
  }

  Widget _buildInputView() {
    final quickAmounts = _isRecharge
        ? AppConfig.quickRechargeYuan
        : AppConfig.quickConsumeYuan;
    final accentColor = _isRecharge ? AppTheme.primary : AppTheme.danger;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              _isRecharge ? '扫码收款入账（充值）' : '会员消费扣款',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppTheme.canvas,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.member.name,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '手机 ${PhoneMask.mask(widget.member.phone)}（尾号 ${PhoneMask.last4(widget.member.phone)}）',
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppTheme.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Text(
                    '当前余额',
                    style: TextStyle(fontSize: 12, color: AppTheme.inkMuted),
                  ),
                  Text(
                    MoneyFormat.formatCents(widget.member.balanceCents),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primary,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_isRecharge) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppTheme.primarySoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Row(
              children: [
                Icon(Icons.volume_up_outlined,
                    size: 18, color: AppTheme.primary),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '请先确认柜台个人收款码语音播报到账，再选择渠道按实收金额录入（纯实付无赠金）。',
                    style: TextStyle(fontSize: 12.5, color: AppTheme.primary),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            '收款渠道',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          SegmentedButton<PaymentChannel>(
            segments: PaymentChannel.rechargeChannels
                .map(
                  (c) => ButtonSegment<PaymentChannel>(
                    value: c,
                    label: Text(c.label),
                  ),
                )
                .toList(),
            selected: {_channel},
            onSelectionChanged: (set) => setState(() => _channel = set.first),
          ),
        ],
        const SizedBox(height: 14),
        Text(
          _isRecharge ? '实收充值金额（元）' : '本次消费金额（元）',
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _amountCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: const TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
          decoration: InputDecoration(
            prefixText: '¥ ',
            prefixStyle: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              color: accentColor,
            ),
            hintText: '0.00',
          ),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: quickAmounts.map((yuan) {
            return ActionChip(
              label: Text(
                '¥$yuan',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              onPressed: () {
                _amountCtrl.text = '$yuan';
                setState(() => _error = null);
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _noteCtrl,
          decoration: InputDecoration(
            labelText: '备注（选填）',
            hintText: _isRecharge ? '例如：老客续充' : '例如：精剪、烫染、护理',
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.dangerSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _error!,
              style: const TextStyle(
                color: AppTheme.danger,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: accentColor),
          onPressed: _goToConfirmStep,
          child: Text(_isRecharge ? '下一步：核对充值金额' : '下一步：核对扣款金额'),
        ),
      ],
    );
  }

  Widget _buildConfirmView() {
    final amountCents = _lockedAmountCents!;
    final afterCents = _isRecharge
        ? widget.member.balanceCents + amountCents
        : widget.member.balanceCents - amountCents;
    final accentColor = _isRecharge ? AppTheme.primary : AppTheme.danger;
    final isHighAmount = amountCents >= AppConfig.highAmountWarningCents;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              onPressed: _submitting ? null : _backToEdit,
              icon: const Icon(Icons.arrow_back),
            ),
            Text(
              _isRecharge ? '二次核对 · 确认充值' : '二次核对 · 确认扣款',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (isHighAmount) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.amberSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.amber),
            ),
            child: const Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: AppTheme.amber),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '大额提醒：单笔金额超过 ¥5,000，请务必再次核对是否多输了零！',
                    style: TextStyle(
                      color: AppTheme.amber,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: AppTheme.canvas,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: accentColor.withValues(alpha: 0.45), width: 1.5),
          ),
          child: Column(
            children: [
              Text(
                '${widget.member.name}  ·  尾号 ${PhoneMask.last4(widget.member.phone)}',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.ink,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                _isRecharge ? '本次实充金额' : '本次消费扣款',
                style: const TextStyle(fontSize: 14, color: AppTheme.inkMuted),
              ),
              const SizedBox(height: 4),
              Text(
                MoneyFormat.formatCents(
                  _isRecharge ? amountCents : -amountCents,
                  signed: true,
                ),
                style: TextStyle(
                  fontSize: 42,
                  fontWeight: FontWeight.w900,
                  color: accentColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const Divider(height: 28),
              _ConfirmRow(
                label: '原余额',
                value: MoneyFormat.formatCents(widget.member.balanceCents),
              ),
              const SizedBox(height: 8),
              _ConfirmRow(
                label: _isRecharge ? '充值后余额' : '扣款后剩余余额',
                value: MoneyFormat.formatCents(afterCents),
                emphasize: true,
              ),
              if (_isRecharge) ...[
                const SizedBox(height: 8),
                _ConfirmRow(label: '收款渠道', value: _channel.label),
              ],
              if (_noteCtrl.text.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                _ConfirmRow(label: '备注', value: _noteCtrl.text.trim()),
              ],
            ],
          ),
        ),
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
              style: const TextStyle(color: AppTheme.danger, fontSize: 13),
            ),
          ),
        ],
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _submitting ? null : _backToEdit,
                child: const Text('返回修改'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: accentColor),
                onPressed: _submitting ? null : _submitConfirmed,
                child: _submitting
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: Colors.white,
                        ),
                      )
                    : Text(_isRecharge ? '确认入账' : '确认扣款'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ConfirmRow extends StatelessWidget {
  const _ConfirmRow({
    required this.label,
    required this.value,
    this.emphasize = false,
  });

  final String label;
  final String value;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: emphasize ? 16 : 14,
            color: AppTheme.inkMuted,
            fontWeight: emphasize ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: emphasize ? 22 : 15,
            fontWeight: emphasize ? FontWeight.w800 : FontWeight.w600,
            color: AppTheme.ink,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// 交易成功全屏大字核对页：方便理发师/店员直接把手机亮给顾客看一眼确认扣款与剩余余额
class TransactionReceiptScreen extends StatelessWidget {
  const TransactionReceiptScreen({super.key, required this.receipt});

  final TransactionReceipt receipt;

  @override
  Widget build(BuildContext context) {
    final isRecharge = receipt.entryType == LedgerEntryType.recharge;
    final bgColor = isRecharge ? AppTheme.primary : const Color(0xFF1F2A2E);
    final dtStr =
        DateFormat('yyyy-MM-dd HH:mm:ss').format(receipt.createdAt.toLocal());

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, color: Colors.white, size: 28),
                ),
              ),
              const Spacer(),
              const Icon(
                Icons.check_circle_rounded,
                color: Colors.white,
                size: 72,
              ),
              const SizedBox(height: 16),
              Text(
                isRecharge ? '充值入账成功' : '消费扣款成功',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (receipt.duplicated) ...[
                const SizedBox(height: 8),
                const Text(
                  '已由幂等保护拦截重复提交，展示原记账结果',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
              const SizedBox(height: 28),
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Column(
                  children: [
                    Text(
                      '${receipt.memberName}（${PhoneMask.mask(receipt.memberPhone)}）',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.ink,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      isRecharge ? '本次充值' : '本次消费',
                      style: const TextStyle(
                        fontSize: 14,
                        color: AppTheme.inkMuted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      MoneyFormat.formatCents(
                        receipt.amountCents,
                        signed: true,
                      ),
                      style: TextStyle(
                        fontSize: 44,
                        fontWeight: FontWeight.w900,
                        color: isRecharge ? AppTheme.primary : AppTheme.danger,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const Divider(height: 32),
                    const Text(
                      '当前卡内剩余余额',
                      style: TextStyle(fontSize: 15, color: AppTheme.inkMuted),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      MoneyFormat.formatCents(receipt.balanceAfterCents),
                      style: const TextStyle(
                        fontSize: 40,
                        fontWeight: FontWeight.w900,
                        color: AppTheme.ink,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '时间：$dtStr · ${receipt.paymentChannel.label}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: AppTheme.ink,
                  minimumSize: const Size(double.infinity, 56),
                ),
                onPressed: () => Navigator.of(context).pop(),
                child: const Text(
                  '完成，返回收银台',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
