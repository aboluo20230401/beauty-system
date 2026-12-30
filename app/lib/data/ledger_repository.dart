import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'models/ledger_models.dart';

abstract class LedgerRepository {
  bool get isDemoMode;
  StaffSession? get currentSession;

  Future<StaffSession> signIn({
    required String email,
    required String password,
  });

  Future<void> signOut();

  Future<List<Member>> searchMembers(String query);

  Future<List<Member>> listAllMembers();

  Future<Member> createMember({
    required String name,
    required String phone,
    String note = '',
  });

  Future<Member> updateMemberProfile({
    required String memberId,
    required String name,
    required String phone,
    String note = '',
  });

  Future<TransactionReceipt> recordTransaction({
    required String requestId,
    required Member member,
    required LedgerEntryType entryType,
    required int amountCents,
    required PaymentChannel paymentChannel,
    String note = '',
  });

  Future<TransactionReceipt> reverseLedgerEntry({
    required String requestId,
    required LedgerEntry targetEntry,
    String note = '手动错账冲正',
  });

  Future<List<LedgerEntry>> listLedgerEntries({
    DateTime? localDay,
    String? memberId,
    int limit = 200,
  });

  Future<List<LedgerEntry>> listAllLedgerEntries();
}

/// 正式 Supabase 实现：全部资金写操作经由 PostgreSQL SECURITY DEFINER RPC 事务执行。
class SupabaseLedgerRepository implements LedgerRepository {
  SupabaseLedgerRepository(this._client);

  final SupabaseClient _client;

  @override
  bool get isDemoMode => false;

  @override
  StaffSession? get currentSession {
    final user = _client.auth.currentUser;
    if (user == null) return null;
    return StaffSession(
      userId: user.id,
      email: user.email ?? '',
      isDemo: false,
    );
  }

  String _friendlyError(Object err) {
    if (err is LedgerException) return err.message;
    if (err is AuthException) {
      final lower = err.message.toLowerCase();
      if (lower.contains('invalid login credentials')) {
        return '邮箱或密码不正确，请核对后重试';
      }
      return err.message;
    }
    if (err is PostgrestException) {
      if (err.code == '23505') {
        if (err.message.contains('phone')) {
          return '该手机号已建档，请直接搜索该会员';
        }
        return '存在重复记录，请刷新后重试';
      }
      return err.message;
    }
    return '网络或服务异常，请稍后重试（$err）';
  }

  @override
  Future<StaffSession> signIn({
    required String email,
    required String password,
  }) async {
    try {
      final res = await _client.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      final user = res.user;
      if (user == null) {
        throw const LedgerException('登录未返回账号信息，请重试');
      }
      return StaffSession(
        userId: user.id,
        email: user.email ?? email.trim(),
        isDemo: false,
      );
    } catch (e) {
      throw LedgerException(_friendlyError(e));
    }
  }

  @override
  Future<void> signOut() async {
    await _client.auth.signOut();
  }

  @override
  Future<List<Member>> searchMembers(String query) async {
    try {
      final data = await _client.rpc(
        'search_members',
        params: {'p_query': query.trim()},
      );
      final rows = (data as List<dynamic>).cast<Map<String, dynamic>>();
      return rows.map(Member.fromMap).toList();
    } catch (e) {
      throw LedgerException(_friendlyError(e));
    }
  }

  @override
  Future<List<Member>> listAllMembers() async {
    try {
      final rows = await _client
          .from('members')
          .select()
          .order('updated_at', ascending: false);
      return (rows as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .map(Member.fromMap)
          .toList();
    } catch (e) {
      throw LedgerException(_friendlyError(e));
    }
  }

  @override
  Future<Member> createMember({
    required String name,
    required String phone,
    String note = '',
  }) async {
    try {
      final row = await _client
          .from('members')
          .insert({
            'name': name.trim(),
            'phone': phone.trim(),
            'balance_cents': 0,
            'note': note.trim(),
          })
          .select()
          .single();
      return Member.fromMap(row);
    } catch (e) {
      throw LedgerException(_friendlyError(e));
    }
  }

  @override
  Future<Member> updateMemberProfile({
    required String memberId,
    required String name,
    required String phone,
    String note = '',
  }) async {
    try {
      final data = await _client.rpc(
        'update_member_profile',
        params: {
          'p_member_id': memberId,
          'p_name': name.trim(),
          'p_phone': phone.trim(),
          'p_note': note.trim(),
        },
      );
      return Member.fromMap(Map<String, dynamic>.from(data as Map));
    } catch (e) {
      throw LedgerException(_friendlyError(e));
    }
  }

  @override
  Future<TransactionReceipt> recordTransaction({
    required String requestId,
    required Member member,
    required LedgerEntryType entryType,
    required int amountCents,
    required PaymentChannel paymentChannel,
    String note = '',
  }) async {
    try {
      final data = await _client.rpc(
        'record_transaction',
        params: {
          'p_request_id': requestId,
          'p_member_id': member.id,
          'p_entry_type': entryType.dbValue,
          'p_amount_cents': amountCents,
          'p_payment_channel': paymentChannel.dbValue,
          'p_note': note.trim(),
        },
      );
      final map = Map<String, dynamic>.from(data as Map);
      return TransactionReceipt(
        duplicated: (map['duplicated'] as bool?) ?? false,
        entryId: map['entry_id'] as String,
        memberId: map['member_id'] as String,
        memberName: (map['member_name'] as String?) ?? member.name,
        memberPhone: member.phone,
        entryType: entryType,
        paymentChannel: paymentChannel,
        amountCents: (map['amount_cents'] as num).toInt(),
        balanceAfterCents: (map['balance_after_cents'] as num).toInt(),
        createdAt: DateTime.parse(map['created_at'] as String),
        note: note.trim(),
      );
    } catch (e) {
      throw LedgerException(_friendlyError(e));
    }
  }

  @override
  Future<TransactionReceipt> reverseLedgerEntry({
    required String requestId,
    required LedgerEntry targetEntry,
    String note = '手动错账冲正',
  }) async {
    try {
      final data = await _client.rpc(
        'reverse_ledger_entry',
        params: {
          'p_request_id': requestId,
          'p_target_entry_id': targetEntry.id,
          'p_note': note.trim().isEmpty ? '手动错账冲正' : note.trim(),
        },
      );
      final map = Map<String, dynamic>.from(data as Map);
      return TransactionReceipt(
        duplicated: (map['duplicated'] as bool?) ?? false,
        entryId: map['entry_id'] as String,
        memberId: targetEntry.memberId,
        memberName: targetEntry.memberName,
        memberPhone: targetEntry.memberPhone,
        entryType: LedgerEntryType.voidReversal,
        paymentChannel: PaymentChannel.reversal,
        amountCents:
            (map['amount_cents'] as num?)?.toInt() ?? -targetEntry.amountCents,
        balanceAfterCents: (map['balance_after_cents'] as num).toInt(),
        createdAt: map['created_at'] != null
            ? DateTime.parse(map['created_at'] as String)
            : DateTime.now().toUtc(),
        note: note.trim(),
      );
    } catch (e) {
      throw LedgerException(_friendlyError(e));
    }
  }

  Future<Set<String>> _fetchReversedIds(List<String> entryIds) async {
    if (entryIds.isEmpty) return const {};
    final rows = await _client
        .from('ledger_entries')
        .select('reversed_entry_id')
        .inFilter('reversed_entry_id', entryIds);
    return (rows as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .map((r) => r['reversed_entry_id'] as String?)
        .whereType<String>()
        .toSet();
  }

  @override
  Future<List<LedgerEntry>> listLedgerEntries({
    DateTime? localDay,
    String? memberId,
    int limit = 200,
  }) async {
    try {
      var query = _client.from('ledger_entries').select('*, members(name, phone)');
      if (memberId != null && memberId.isNotEmpty) {
        query = query.eq('member_id', memberId);
      }
      if (localDay != null) {
        final start = DateTime(localDay.year, localDay.month, localDay.day);
        final end = start.add(const Duration(days: 1));
        query = query
            .gte('created_at', start.toUtc().toIso8601String())
            .lt('created_at', end.toUtc().toIso8601String());
      }
      final rows = await query
          .order('created_at', ascending: false)
          .limit(limit);
      final maps = (rows as List<dynamic>).cast<Map<String, dynamic>>();
      final candidateIds = maps
          .where((m) => m['entry_type'] != LedgerEntryType.voidReversal.dbValue)
          .map((m) => m['id'] as String)
          .toList();
      final reversedIds = await _fetchReversedIds(candidateIds);
      return maps
          .map((m) => LedgerEntry.fromMap(
                m,
                isReversed: reversedIds.contains(m['id'] as String),
              ))
          .toList();
    } catch (e) {
      throw LedgerException(_friendlyError(e));
    }
  }

  @override
  Future<List<LedgerEntry>> listAllLedgerEntries() async {
    try {
      final rows = await _client
          .from('ledger_entries')
          .select('*, members(name, phone)')
          .order('created_at', ascending: false);
      final maps = (rows as List<dynamic>).cast<Map<String, dynamic>>();
      final reversedIds = maps
          .map((m) => m['reversed_entry_id'] as String?)
          .whereType<String>()
          .toSet();
      return maps
          .map((m) => LedgerEntry.fromMap(
                m,
                isReversed: reversedIds.contains(m['id'] as String),
              ))
          .toList();
    } catch (e) {
      throw LedgerException(_friendlyError(e));
    }
  }
}

/// 内存账本实现：与 PostgreSQL RPC 业务铁律保持 100% 语义一致，
/// 同时支撑自动化测试与配置 Supabase 前的「离线体验模式」。
class InMemoryLedgerRepository implements LedgerRepository {
  InMemoryLedgerRepository({bool seedDemoData = true}) {
    if (seedDemoData) {
      _seed();
    }
  }

  final _uuid = const Uuid();
  StaffSession? _session;
  final Map<String, Member> _members = {};
  final List<LedgerEntry> _entries = [];

  @override
  bool get isDemoMode => true;

  @override
  StaffSession? get currentSession => _session;

  void _seed() {
    final now = DateTime.now();
    final m1 = Member(
      id: 'demo-m-1',
      name: '张女士',
      phone: '13800138826',
      balanceCents: 36200,
      note: '偏爱短发造型，固定周六到店',
      createdAt: now.subtract(const Duration(days: 15)),
      updatedAt: now.subtract(const Duration(hours: 2)),
    );
    final m2 = Member(
      id: 'demo-m-2',
      name: '李先生',
      phone: '13912348826',
      balanceCents: 12000,
      note: '与张女士同尾号8826，便于测试尾号二次核对',
      createdAt: now.subtract(const Duration(days: 8)),
      updatedAt: now.subtract(const Duration(hours: 3)),
    );
    final m3 = Member(
      id: 'demo-m-3',
      name: '王明',
      phone: '15066669012',
      balanceCents: 50000,
      note: '',
      createdAt: now.subtract(const Duration(days: 2)),
      updatedAt: now.subtract(const Duration(hours: 5)),
    );
    for (final m in [m1, m2, m3]) {
      _members[m.id] = m;
    }

    _entries.addAll([
      LedgerEntry(
        id: 'demo-e-1',
        requestId: 'seed-req-1',
        memberId: m1.id,
        memberName: m1.name,
        memberPhone: m1.phone,
        entryType: LedgerEntryType.recharge,
        amountCents: 40000,
        balanceAfterCents: 40000,
        paymentChannel: PaymentChannel.wechatQr,
        operatorId: 'demo-staff',
        note: '微信码充值',
        createdAt: now.subtract(const Duration(hours: 4)),
      ),
      LedgerEntry(
        id: 'demo-e-2',
        requestId: 'seed-req-2',
        memberId: m1.id,
        memberName: m1.name,
        memberPhone: m1.phone,
        entryType: LedgerEntryType.consume,
        amountCents: -3800,
        balanceAfterCents: 36200,
        paymentChannel: PaymentChannel.balance,
        operatorId: 'demo-staff',
        note: '精剪洗吹',
        createdAt: now.subtract(const Duration(hours: 2)),
      ),
      LedgerEntry(
        id: 'demo-e-3',
        requestId: 'seed-req-3',
        memberId: m3.id,
        memberName: m3.name,
        memberPhone: m3.phone,
        entryType: LedgerEntryType.recharge,
        amountCents: 50000,
        balanceAfterCents: 50000,
        paymentChannel: PaymentChannel.alipayQr,
        operatorId: 'demo-staff',
        note: '支付宝码充值',
        createdAt: now.subtract(const Duration(hours: 1)),
      ),
    ]);
  }

  void _requireAuth() {
    if (_session == null) {
      throw const LedgerException('未授权操作：请先登录店员账号');
    }
  }

  @override
  Future<StaffSession> signIn({
    required String email,
    required String password,
  }) async {
    _session = StaffSession(
      userId: 'demo-staff',
      email: email.trim().isEmpty ? 'demo@shop.local' : email.trim(),
      isDemo: true,
    );
    return _session!;
  }

  @override
  Future<void> signOut() async {
    _session = null;
  }

  @override
  Future<List<Member>> searchMembers(String query) async {
    _requireAuth();
    final q = query.trim().toLowerCase();
    final all = _members.values.toList();
    if (q.isEmpty) {
      all.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return all.take(50).toList();
    }
    final filtered = all.where((m) {
      final phone = m.phone.toLowerCase();
      final last4 = phone.length >= 4 ? phone.substring(phone.length - 4) : phone;
      return phone == q ||
          last4 == q ||
          phone.contains(q) ||
          m.name.toLowerCase().contains(q);
    }).toList();

    int rank(Member m) {
      final phone = m.phone.toLowerCase();
      final last4 = phone.length >= 4 ? phone.substring(phone.length - 4) : phone;
      if (phone == q) return 0;
      if (last4 == q) return 1;
      return 2;
    }

    filtered.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return filtered.take(50).toList();
  }

  @override
  Future<List<Member>> listAllMembers() async {
    _requireAuth();
    final all = _members.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return all;
  }

  @override
  Future<Member> createMember({
    required String name,
    required String phone,
    String note = '',
  }) async {
    _requireAuth();
    final trimmedName = name.trim();
    final trimmedPhone = phone.trim();
    if (trimmedName.isEmpty) {
      throw const LedgerException('请输入会员姓名');
    }
    if (trimmedPhone.length < 4) {
      throw const LedgerException('手机号至少 4 位');
    }
    if (_members.values.any((m) => m.phone == trimmedPhone)) {
      throw const LedgerException('该手机号已建档，请直接搜索该会员');
    }
    final now = DateTime.now();
    final member = Member(
      id: _uuid.v4(),
      name: trimmedName,
      phone: trimmedPhone,
      balanceCents: 0,
      note: note.trim(),
      createdAt: now,
      updatedAt: now,
    );
    _members[member.id] = member;
    return member;
  }

  @override
  Future<Member> updateMemberProfile({
    required String memberId,
    required String name,
    required String phone,
    String note = '',
  }) async {
    _requireAuth();
    final existing = _members[memberId];
    if (existing == null) {
      throw const LedgerException('未找到指定会员');
    }
    final trimmedName = name.trim();
    final trimmedPhone = phone.trim();
    if (trimmedName.isEmpty) {
      throw const LedgerException('请输入会员姓名');
    }
    if (trimmedPhone.length < 4) {
      throw const LedgerException('手机号至少 4 位');
    }
    if (_members.values.any((m) => m.id != memberId && m.phone == trimmedPhone)) {
      throw const LedgerException('该手机号已被其他会员占用');
    }
    final updated = existing.copyWith(
      name: trimmedName,
      phone: trimmedPhone,
      note: note.trim(),
      updatedAt: DateTime.now(),
    );
    _members[memberId] = updated;
    return updated;
  }

  @override
  Future<TransactionReceipt> recordTransaction({
    required String requestId,
    required Member member,
    required LedgerEntryType entryType,
    required int amountCents,
    required PaymentChannel paymentChannel,
    String note = '',
  }) async {
    _requireAuth();
    if (requestId.trim().isEmpty) {
      throw const LedgerException('缺少幂等请求标识 request_id');
    }
    if (amountCents <= 0) {
      throw const LedgerException('操作金额必须大于 0 分');
    }
    if (entryType == LedgerEntryType.voidReversal) {
      throw const LedgerException('冲正请调用红字冲正接口');
    }
    if (entryType == LedgerEntryType.recharge &&
        !PaymentChannel.rechargeChannels.contains(paymentChannel)) {
      throw LedgerException('充值渠道无效: ${paymentChannel.dbValue}');
    }
    if (entryType == LedgerEntryType.consume &&
        paymentChannel != PaymentChannel.balance) {
      throw const LedgerException('消费扣款渠道必须为 balance');
    }

    // 幂等检查
    for (final existing in _entries) {
      if (existing.requestId == requestId) {
        final curMember = _members[existing.memberId] ?? member;
        return TransactionReceipt(
          duplicated: true,
          entryId: existing.id,
          memberId: existing.memberId,
          memberName: curMember.name,
          memberPhone: curMember.phone,
          entryType: existing.entryType,
          paymentChannel: existing.paymentChannel,
          amountCents: existing.amountCents,
          balanceAfterCents: existing.balanceAfterCents,
          createdAt: existing.createdAt,
          note: existing.note,
        );
      }
    }

    final current = _members[member.id];
    if (current == null) {
      throw const LedgerException('未找到指定会员');
    }

    final signedAmount =
        entryType == LedgerEntryType.recharge ? amountCents : -amountCents;
    if (entryType == LedgerEntryType.consume &&
        current.balanceCents < amountCents) {
      throw LedgerException(
        '会员余额不足：当前余额 ${current.balanceCents} 分，需扣款 $amountCents 分',
      );
    }

    final newBalance = current.balanceCents + signedAmount;
    final now = DateTime.now();
    _members[current.id] = current.copyWith(
      balanceCents: newBalance,
      updatedAt: now,
    );

    final entry = LedgerEntry(
      id: _uuid.v4(),
      requestId: requestId,
      memberId: current.id,
      memberName: current.name,
      memberPhone: current.phone,
      entryType: entryType,
      amountCents: signedAmount,
      balanceAfterCents: newBalance,
      paymentChannel: paymentChannel,
      operatorId: _session!.userId,
      note: note.trim(),
      createdAt: now,
    );
    _entries.add(entry);

    return TransactionReceipt(
      duplicated: false,
      entryId: entry.id,
      memberId: current.id,
      memberName: current.name,
      memberPhone: current.phone,
      entryType: entryType,
      paymentChannel: paymentChannel,
      amountCents: signedAmount,
      balanceAfterCents: newBalance,
      createdAt: now,
      note: entry.note,
    );
  }

  @override
  Future<TransactionReceipt> reverseLedgerEntry({
    required String requestId,
    required LedgerEntry targetEntry,
    String note = '手动错账冲正',
  }) async {
    _requireAuth();
    if (requestId.trim().isEmpty) {
      throw const LedgerException('缺少幂等请求标识 request_id');
    }

    for (final existing in _entries) {
      if (existing.requestId == requestId) {
        return TransactionReceipt(
          duplicated: true,
          entryId: existing.id,
          memberId: existing.memberId,
          memberName: existing.memberName,
          memberPhone: existing.memberPhone,
          entryType: existing.entryType,
          paymentChannel: existing.paymentChannel,
          amountCents: existing.amountCents,
          balanceAfterCents: existing.balanceAfterCents,
          createdAt: existing.createdAt,
          note: existing.note,
        );
      }
    }

    final targetIndex = _entries.indexWhere((e) => e.id == targetEntry.id);
    if (targetIndex < 0) {
      throw const LedgerException('目标流水不存在');
    }
    final target = _entries[targetIndex];
    if (target.entryType == LedgerEntryType.voidReversal) {
      throw const LedgerException('冲正流水本身不能再次被冲正');
    }
    if (_entries.any((e) => e.reversedEntryId == target.id)) {
      throw const LedgerException('该笔流水已被撤销，请勿重复冲正');
    }

    final member = _members[target.memberId];
    if (member == null) {
      throw const LedgerException('未找到指定会员');
    }
    final reverseAmount = -target.amountCents;
    final newBalance = member.balanceCents + reverseAmount;
    if (newBalance < 0) {
      throw LedgerException(
        '冲正后会员余额将变为负数（$newBalance 分），说明部分充值已被消费，请先处理后续消费流水',
      );
    }

    final now = DateTime.now();
    _members[member.id] = member.copyWith(
      balanceCents: newBalance,
      updatedAt: now,
    );

    final effectiveNote = note.trim().isEmpty ? '红字冲正' : note.trim();
    final reversal = LedgerEntry(
      id: _uuid.v4(),
      requestId: requestId,
      memberId: member.id,
      memberName: member.name,
      memberPhone: member.phone,
      entryType: LedgerEntryType.voidReversal,
      amountCents: reverseAmount,
      balanceAfterCents: newBalance,
      paymentChannel: PaymentChannel.reversal,
      reversedEntryId: target.id,
      operatorId: _session!.userId,
      note: effectiveNote,
      createdAt: now,
    );
    _entries.add(reversal);

    return TransactionReceipt(
      duplicated: false,
      entryId: reversal.id,
      memberId: member.id,
      memberName: member.name,
      memberPhone: member.phone,
      entryType: LedgerEntryType.voidReversal,
      paymentChannel: PaymentChannel.reversal,
      amountCents: reverseAmount,
      balanceAfterCents: newBalance,
      createdAt: now,
      note: effectiveNote,
    );
  }

  List<LedgerEntry> _hydrateReversed(Iterable<LedgerEntry> raw) {
    final reversedIds = _entries
        .map((e) => e.reversedEntryId)
        .whereType<String>()
        .toSet();
    return raw.map((e) {
      final latestMember = _members[e.memberId];
      return LedgerEntry(
        id: e.id,
        requestId: e.requestId,
        memberId: e.memberId,
        memberName: latestMember?.name ?? e.memberName,
        memberPhone: latestMember?.phone ?? e.memberPhone,
        entryType: e.entryType,
        amountCents: e.amountCents,
        balanceAfterCents: e.balanceAfterCents,
        paymentChannel: e.paymentChannel,
        reversedEntryId: e.reversedEntryId,
        operatorId: e.operatorId,
        note: e.note,
        createdAt: e.createdAt,
        isReversed: reversedIds.contains(e.id),
      );
    }).toList();
  }

  @override
  Future<List<LedgerEntry>> listLedgerEntries({
    DateTime? localDay,
    String? memberId,
    int limit = 200,
  }) async {
    _requireAuth();
    Iterable<LedgerEntry> result = _entries;
    if (memberId != null && memberId.isNotEmpty) {
      result = result.where((e) => e.memberId == memberId);
    }
    if (localDay != null) {
      final start = DateTime(localDay.year, localDay.month, localDay.day);
      final end = start.add(const Duration(days: 1));
      result = result.where((e) {
        final local = e.createdAt.toLocal();
        return !local.isBefore(start) && local.isBefore(end);
      });
    }
    final list = _hydrateReversed(result)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list.take(limit).toList();
  }

  @override
  Future<List<LedgerEntry>> listAllLedgerEntries() async {
    _requireAuth();
    final list = _hydrateReversed(_entries)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }
}
