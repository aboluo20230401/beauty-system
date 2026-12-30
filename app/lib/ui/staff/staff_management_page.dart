import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../config/app_config.dart';
import '../../core/app_theme.dart';
import '../../core/money_format.dart';
import '../../data/ledger_repository.dart';
import '../../data/models/ledger_models.dart';

class StaffManagementPage extends StatefulWidget {
  const StaffManagementPage({
    super.key,
    required this.repository,
    required this.initialContext,
  });

  final LedgerRepository repository;
  final WorkspaceContext initialContext;

  @override
  State<StaffManagementPage> createState() => _StaffManagementPageState();
}

class _StaffManagementPageState extends State<StaffManagementPage> {
  late WorkspaceContext _ctx;
  List<StaffMember> _staff = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ctx = widget.initialContext;
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        widget.repository.getWorkspaceStatus(),
        widget.repository.listStaff(),
      ]);
      if (!mounted) return;
      setState(() {
        _ctx = results[0] as WorkspaceContext;
        _staff = results[1] as List<StaffMember>;
      });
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

  Future<void> _copyJoinCode() async {
    await Clipboard.setData(ClipboardData(text: _ctx.joinCode));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制 6 位门店邀请码：${_ctx.joinCode}')),
    );
  }

  Future<void> _rotateJoinCode() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('刷新门店邀请码'),
        content: const Text('刷新后旧邀请码立即作废，已加入的在职员工不受影响，离职员工或陌生人无法再凭旧码申请。确认刷新吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认刷新'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      final profile = await widget.repository.rotateJoinCode();
      if (!mounted) return;
      setState(() {
        _ctx = _ctx.copyWith(joinCode: profile.joinCode);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('新邀请码已生成：${profile.joinCode}')),
      );
    } on LedgerException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editLimit() async {
    final newLimit = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _StaffLimitSheet(
        repository: widget.repository,
        shopName: _ctx.shopName,
        currentLimitCents: _ctx.staffMaxAmountCents,
      ),
    );
    if (newLimit != null && mounted) {
      setState(() {
        _ctx = _ctx.copyWith(staffMaxAmountCents: newLimit);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            newLimit == 0
                ? '已关闭员工单笔金额上限'
                : '员工单笔操作上限已设为 ${MoneyFormat.formatCents(newLimit)}',
          ),
        ),
      );
    }
  }

  Future<void> _approve(StaffMember member) async {
    setState(() => _busy = true);
    try {
      await widget.repository.approveStaff(member.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已通过「${member.displayName}」的入店申请')),
      );
      await _reload();
    } on LedgerException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetStaffPassword(StaffMember member) async {
    final tempPwd = AppConfig.generateTempPassword();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('重置「${member.displayName}」的登录密码'),
        content: Text(
          '将为员工（${AppConfig.formatAccountDisplay(member.email, phone: member.phone)}）生成 8 位一次性临时密码：\n\n$tempPwd\n\n员工用此临时密码登录后，系统会强制要求其修改为自己的新密码。确认立即重置吗？',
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
    if (confirm != true) return;
    setState(() => _busy = true);
    try {
      await widget.repository.ownerResetStaffPassword(
        staffId: member.id,
        tempPassword: tempPwd,
      );
      if (!mounted) return;
      await Clipboard.setData(ClipboardData(text: tempPwd));
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('员工密码已重置并复制'),
          content: SelectableText(
            '员工：${member.displayName}\n登录账号：${AppConfig.formatAccountDisplay(member.email, phone: member.phone)}\n临时密码：$tempPwd\n\n已自动复制到剪贴板，发给员工登录后系统将提示其修改为新密码。',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    } on LedgerException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(StaffMember member) async {
    final isPending = member.status == StaffMemberStatus.pending;
    bool rotateCodeToo = !isPending;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text(isPending ? '拒绝该加入申请？' : '确认离职移除「${member.displayName}」？'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isPending
                    ? '拒绝后该账号无法访问本店任何数据。'
                    : '移除后 1 秒内生效：\n• 该员工手机端立即无法查卡、扣款或充值，将被自动踢出登录；\n• 历史流水中的操作记录永久保留，不影响对账。',
                style: const TextStyle(height: 1.5),
              ),
              if (!isPending) ...[
                const SizedBox(height: 12),
                CheckboxListTile(
                  value: rotateCodeToo,
                  contentPadding: EdgeInsets.zero,
                  onChanged: (v) =>
                      setDlgState(() => rotateCodeToo = v ?? true),
                  title: const Text(
                    '顺手刷新 6 位邀请码（防换小号重入）',
                    style: TextStyle(fontSize: 13.5),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(isPending ? '确认拒绝' : '确认移除'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await widget.repository.removeStaff(member.id);
      if (rotateCodeToo) {
        await widget.repository.rotateJoinCode();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            rotateCodeToo
                ? '已立即移除「${member.displayName}」并刷新了门店邀请码'
                : '已立即移除「${member.displayName}」的门店权限',
          ),
        ),
      );
      await _reload();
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
    final pendingList =
        _staff.where((s) => s.status == StaffMemberStatus.pending).toList();
    final activeList =
        _staff.where((s) => s.status == StaffMemberStatus.active).toList();
    final removedList =
        _staff.where((s) => s.status == StaffMemberStatus.removed).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('员工管理与防作恶设置'),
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
                    const Row(
                      children: [
                        Icon(Icons.vpn_key_rounded, color: AppTheme.primary),
                        SizedBox(width: 8),
                        Text(
                          '本店 6 位员工邀请码',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      '让员工在登录页点「员工加入」输入此码与真实姓名/手机号，提交后需你在此页点「通过」才会生效。',
                      style: TextStyle(fontSize: 13, color: AppTheme.inkMuted),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      decoration: BoxDecoration(
                        color: AppTheme.primarySoft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        _ctx.joinCode.isEmpty ? '------' : _ctx.joinCode,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 8,
                          color: AppTheme.primary,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _busy ? null : _copyJoinCode,
                            icon: const Icon(Icons.copy_rounded, size: 18),
                            label: const Text('复制邀请码'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _busy ? null : _rotateJoinCode,
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('刷新作废旧码'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                leading: const Icon(Icons.shield_outlined,
                    color: AppTheme.amber, size: 28),
                title: const Text(
                  '员工单笔金额上限护栏',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  _ctx.staffMaxAmountCents == 0
                      ? '当前：不限制（建议设置上限防止误输或恶意大额充值）'
                      : '当前上限：${MoneyFormat.formatCents(_ctx.staffMaxAmountCents)} / 笔（超出需老板操作）',
                ),
                trailing: TextButton(
                  onPressed: _busy ? null : _editLimit,
                  child: const Text('修改'),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.canvas,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.border),
              ),
              child: const Text(
                '员工忘记密码时，你可以直接点下方「重置密码」生成临时密码交给他；离职点「离职移除」后 1 秒内权限物理失效。',
                style: TextStyle(
                  fontSize: 12.5,
                  color: AppTheme.inkMuted,
                  height: 1.5,
                ),
              ),
            ),
            const SizedBox(height: 18),
            if (_loading && _staff.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(_error!,
                    style: const TextStyle(color: AppTheme.danger)),
              )
            else ...[
              if (pendingList.isNotEmpty) ...[
                _SectionHeader(
                  title: '待审核申请（${pendingList.length}）',
                  color: AppTheme.amber,
                ),
                const SizedBox(height: 8),
                ...pendingList.map((m) => _StaffCard(
                      member: m,
                      busy: _busy,
                      onApprove: () => _approve(m),
                      onRemove: () => _remove(m),
                    )),
                const SizedBox(height: 14),
              ],
              _SectionHeader(
                title: '在职员工（${activeList.length}）',
                color: AppTheme.primary,
              ),
              const SizedBox(height: 8),
              if (activeList.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: Text(
                      '暂无在职员工，把上方 6 位邀请码发给店员即可申请加入。',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.inkMuted),
                    ),
                  ),
                )
              else
                ...activeList.map((m) => _StaffCard(
                      member: m,
                      busy: _busy,
                      onResetPassword: () => _resetStaffPassword(m),
                      onRemove: () => _remove(m),
                    )),
              if (removedList.isNotEmpty) ...[
                const SizedBox(height: 16),
                _SectionHeader(
                  title: '已离职 / 已移除（${removedList.length}）',
                  color: AppTheme.inkMuted,
                ),
                const SizedBox(height: 8),
                ...removedList.map((m) => _StaffCard(member: m, busy: _busy)),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.color});

  final String title;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w800,
        color: color,
      ),
    );
  }
}

class _StaffCard extends StatelessWidget {
  const _StaffCard({
    required this.member,
    required this.busy,
    this.onApprove,
    this.onResetPassword,
    this.onRemove,
  });

  final StaffMember member;
  final bool busy;
  final VoidCallback? onApprove;
  final VoidCallback? onResetPassword;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final dtFmt = DateFormat('yyyy-MM-dd HH:mm');
    final (bg, fg) = switch (member.status) {
      StaffMemberStatus.pending => (AppTheme.amberSoft, AppTheme.amber),
      StaffMemberStatus.active => (AppTheme.primarySoft, AppTheme.primary),
      StaffMemberStatus.removed => (AppTheme.border, AppTheme.inkMuted),
    };

    final timeDesc = switch (member.status) {
      StaffMemberStatus.pending =>
        '申请时间：${dtFmt.format(member.createdAt.toLocal())}',
      StaffMemberStatus.active =>
        '在职生效：${dtFmt.format((member.approvedAt ?? member.createdAt).toLocal())}',
      StaffMemberStatus.removed =>
        '移除时间：${dtFmt.format((member.removedAt ?? member.createdAt).toLocal())}',
    };

    final accountStr =
        AppConfig.formatAccountDisplay(member.email, phone: member.phone);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              member.displayName,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: bg,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                member.status.label,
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
                          '登录账号：$accountStr',
                          style: const TextStyle(
                            fontSize: 13.5,
                            color: AppTheme.inkMuted,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          timeDesc,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (onApprove != null ||
                  onResetPassword != null ||
                  onRemove != null) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (onApprove != null) ...[
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: busy ? null : onApprove,
                          icon: const Icon(Icons.check_rounded, size: 18),
                          label: const Text('通过审核'),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    if (onResetPassword != null) ...[
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: busy ? null : onResetPassword,
                          icon: const Icon(Icons.lock_reset_outlined, size: 18),
                          label: const Text('重置密码'),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    if (onRemove != null)
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.danger,
                            side: BorderSide(
                              color: AppTheme.danger.withValues(alpha: 0.5),
                            ),
                          ),
                          onPressed: busy ? null : onRemove,
                          icon: const Icon(Icons.person_remove_outlined,
                              size: 18),
                          label: Text(
                            member.status == StaffMemberStatus.pending
                                ? '拒绝申请'
                                : '离职移除',
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _StaffLimitSheet extends StatefulWidget {
  const _StaffLimitSheet({
    required this.repository,
    required this.shopName,
    required this.currentLimitCents,
  });

  final LedgerRepository repository;
  final String shopName;
  final int currentLimitCents;

  @override
  State<_StaffLimitSheet> createState() => _StaffLimitSheetState();
}

class _StaffLimitSheetState extends State<_StaffLimitSheet> {
  late final TextEditingController _ctrl;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(
      text: widget.currentLimitCents == 0
          ? '0'
          : (widget.currentLimitCents ~/ 100).toString(),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final raw = _ctrl.text.trim();
    final int cents;
    if (raw == '0' || raw == '0.00') {
      cents = 0;
    } else {
      final parsed = MoneyFormat.parsePositiveYuanToCents(raw);
      if (parsed == null) {
        setState(() => _error = '请输入 0（不限）或有效正数金额');
        return;
      }
      cents = parsed;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final updated = await widget.repository.updateShopSettings(
        shopName: widget.shopName,
        staffMaxAmountCents: cents,
      );
      if (!mounted) return;
      Navigator.of(context).pop(updated.staffMaxAmountCents);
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
            const Text(
              '设置员工单笔金额上限',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            const Text(
              '超过该金额的单笔充值或扣款将被数据库直接拦截，必须由老板账号亲自操作（填 0 表示不限制）。',
              style: TextStyle(fontSize: 13, color: AppTheme.inkMuted),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _ctrl,
              enabled: !_saving,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: '单笔限额（元）',
                prefixText: '¥ ',
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: [500, 1000, 2000, 5000, 0].map((v) {
                return ActionChip(
                  label: Text(v == 0 ? '不限制' : '¥$v'),
                  onPressed: () => _ctrl.text = '$v',
                );
              }).toList(),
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
                  : const Text('保存限额设置'),
            ),
          ],
        ),
      ),
    );
  }
}
