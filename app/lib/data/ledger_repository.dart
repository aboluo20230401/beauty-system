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

  Future<StaffSession> signUp({
    required String email,
    required String password,
    String shopName = '我的美业门店',
  });

  Future<void> signOut();

  Future<ShopProfile> getOrCreateShopProfile({
    String defaultName = '我的美业门店',
  });

  Future<ShopProfile> updateShopName(String shopName);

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

/// 正式 Supabase 实现（多老板强隔离 + 独立 beauty_* 表与 RPC）：
/// 每位老板以自己的邮箱登录，数据在数据库层通过 owner_id = auth.uid() 完全隔离。
class SupabaseLedgerRepository implements LedgerRepository {
  SupabaseLedgerRepository(this._client);

  static const _membersTable = 'beauty_members';
  static const _ledgerTable = 'beauty_ledger_entries';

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
      if (lower.contains('already registered') ||
          lower.contains('user already exists')) {
        return '该邮箱已注册，请切换到「老板登录」直接登录';
      }
      if (lower.contains('email not confirmed')) {
        return '邮箱尚未完成验证，请在收件箱点击验证链接或联系管理员';
      }
      if (lower.contains('password should be at least')) {
        return '密码长度不足，请至少输入 6 位密码';
      }
      return err.message;
    }
    if (err is PostgrestException) {
      if (err.code == '23505') {
        if (err.message.contains('phone')) {
          return '本门店该手机号已建档，请直接搜索该会员';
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
  Future<StaffSession> signUp({
    required String email,
    required String password,
    String shopName = '我的美业门店',
  }) async {
    try {
      final res = await _client.auth.signUp(
        email: email.trim(),
        password: password,
      );
      final user = res.user;
      if (user == null) {
        throw const LedgerException('注册未返回账号信息，请重试');
      }
      if (res.session == null) {
        throw const LedgerException('账号已注册，请先前往邮箱确认验证链接后再登录');
      }
      final trimmedShop = shopName.trim();
      await getOrCreateShopProfile(
        defaultName: trimmedShop.isEmpty ? '我的美业门店' : trimmedShop,
      );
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
  Future<ShopProfile> getOrCreateShopProfile({
    String defaultName = '我的美业门店',
  }) async {
    try {
      final data = await _client.rpc(
        'beauty_get_or_create_shop_profile',
        params: {'p_default_name': defaultName.trim()},
      );
      return ShopProfile.fromMap(Map<String, dynamic>.from(data as Map));
    } catch (e) {
      throw LedgerException(_friendlyError(e));
    }
  }

  @override
  Future<ShopProfile> updateShopName(String shopName) async {
    try {
      final data = await _client.rpc(
        'beauty_update_shop_name',
        params: {'p_shop_name': shopName.trim()},
      );
      return ShopProfile.fromMap(Map<String, dynamic>.from(data as Map));
    } catch (e) {
      throw LedgerException(_friendlyError(e));
    }
  }

  @override
  Future<List<Member>> searchMembers(String query) async {
    try {
      final data = await _client.rpc(
        'beauty_search_members',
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
          .from(_membersTable)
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
      final uid = _client.auth.currentUser?.id;
      if (uid == null) {
        throw const LedgerException('未授权操作：请先登录账号');
      }
      final row = await _client
          .from(_membersTable)
          .insert({
            'owner_id': uid,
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
        'beauty_update_member_profile',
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
        'beauty_record_transaction',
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
        'beauty_reverse_ledger_entry',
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
        .from(_ledgerTable)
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
      var query = _client
          .from(_ledgerTable)
          .select('*, $_membersTable(name, phone)');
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
          .from(_ledgerTable)
          .select('*, $_membersTable(name, phone)')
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

class _OwnerBucket {
  _OwnerBucket({required this.profile});

  ShopProfile profile;
  final Map<String, Member> members = {};
  final List<LedgerEntry> entries = [];
}

/// 内存账本实现：与 PostgreSQL 多老板 RLS + RPC 业务铁律保持 100% 语义一致，
/// 同时支撑自动化测试（含多老板跨店隔离回归测试）与离线体验模式。
class InMemoryLedgerRepository implements LedgerRepository {
  InMemoryLedgerRepository({bool seedDemoData = true}) {
    if (seedDemoData) {
      _seedDemoOwner();
    }
  }

  final _uuid = const Uuid();
  StaffSession? _session;
  final Map<String, ({String userId, String password})> _usersByEmail = {};
  final Map<String, _OwnerBucket> _bucketsByOwner = {};

  @override
  bool get isDemoMode => true;

  @override
  StaffSession? get currentSession => _session;

  _OwnerBucket _bucketFor(String ownerId, {String defaultName = '我的美业门店'}) {
    return _bucketsByOwner.putIfAbsent(ownerId, () {
      final now = DateTime.now();
      return _OwnerBucket(
        profile: ShopProfile(
          ownerId: ownerId,
          shopName: defaultName,
          createdAt: now,
          updatedAt: now,
        ),
      );
    });
  }

  _OwnerBucket _requireBucket() {
    final s = _session;
    if (s == null) {
      throw const LedgerException('未授权操作：请先登录账号');
    }
    return _bucketFor(s.userId);
  }

  void _seedDemoOwner() {
    const ownerId = 'demo-staff';
    _usersByEmail['demo@shop.local'] = (userId: ownerId, password: 'demo-password');
    final bucket = _bucketFor(ownerId, defaultName: '演示美发门店');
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
      bucket.members[m.id] = m;
    }

    bucket.entries.addAll([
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
        operatorId: ownerId,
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
        operatorId: ownerId,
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
        operatorId: ownerId,
        note: '支付宝码充值',
        createdAt: now.subtract(const Duration(hours: 1)),
      ),
    ]);
  }

  @override
  Future<StaffSession> signIn({
    required String email,
    required String password,
  }) async {
    final normalized = email.trim().toLowerCase();
    final effectiveEmail =
        normalized.isEmpty ? 'demo@shop.local' : normalized;
    final existing = _usersByEmail[effectiveEmail];
    if (existing != null) {
      if (existing.password != password) {
        throw const LedgerException('邮箱或密码不正确，请核对后重试');
      }
      _session = StaffSession(
        userId: existing.userId,
        email: effectiveEmail,
        isDemo: true,
      );
      return _session!;
    }
    // 兼容无预先注册的测试场景自动建桶
    final uid = _uuid.v4();
    _usersByEmail[effectiveEmail] = (userId: uid, password: password);
    _bucketFor(uid);
    _session = StaffSession(userId: uid, email: effectiveEmail, isDemo: true);
    return _session!;
  }

  @override
  Future<StaffSession> signUp({
    required String email,
    required String password,
    String shopName = '我的美业门店',
  }) async {
    final normalized = email.trim().toLowerCase();
    if (_usersByEmail.containsKey(normalized)) {
      throw const LedgerException('该邮箱已注册，请切换到「老板登录」直接登录');
    }
    final uid = _uuid.v4();
    _usersByEmail[normalized] = (userId: uid, password: password);
    final trimmedShop = shopName.trim();
    _bucketFor(uid, defaultName: trimmedShop.isEmpty ? '我的美业门店' : trimmedShop);
    _session = StaffSession(userId: uid, email: normalized, isDemo: true);
    return _session!;
  }

  @override
  Future<void> signOut() async {
    _session = null;
  }

  @override
  Future<ShopProfile> getOrCreateShopProfile({
    String defaultName = '我的美业门店',
  }) async {
    final s = _session;
    if (s == null) {
      throw const LedgerException('未授权访问：请先登录账号');
    }
    return _bucketFor(s.userId, defaultName: defaultName).profile;
  }

  @override
  Future<ShopProfile> updateShopName(String shopName) async {
    final bucket = _requireBucket();
    final trimmed = shopName.trim();
    if (trimmed.isEmpty) {
      throw const LedgerException('门店名称不能为空');
    }
    bucket.profile = ShopProfile(
      ownerId: bucket.profile.ownerId,
      shopName: trimmed,
      createdAt: bucket.profile.createdAt,
      updatedAt: DateTime.now(),
    );
    return bucket.profile;
  }

  @override
  Future<List<Member>> searchMembers(String query) async {
    final bucket = _requireBucket();
    final q = query.trim().toLowerCase();
    final all = bucket.members.values.toList();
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
    final bucket = _requireBucket();
    final all = bucket.members.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return all;
  }

  @override
  Future<Member> createMember({
    required String name,
    required String phone,
    String note = '',
  }) async {
    final bucket = _requireBucket();
    final trimmedName = name.trim();
    final trimmedPhone = phone.trim();
    if (trimmedName.isEmpty) {
      throw const LedgerException('请输入会员姓名');
    }
    if (trimmedPhone.length < 4) {
      throw const LedgerException('手机号至少 4 位');
    }
    if (bucket.members.values.any((m) => m.phone == trimmedPhone)) {
      throw const LedgerException('本门店该手机号已建档，请直接搜索该会员');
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
    bucket.members[member.id] = member;
    return member;
  }

  @override
  Future<Member> updateMemberProfile({
    required String memberId,
    required String name,
    required String phone,
    String note = '',
  }) async {
    final bucket = _requireBucket();
    final existing = bucket.members[memberId];
    if (existing == null) {
      throw const LedgerException('未找到指定会员或无权操作');
    }
    final trimmedName = name.trim();
    final trimmedPhone = phone.trim();
    if (trimmedName.isEmpty) {
      throw const LedgerException('请输入会员姓名');
    }
    if (trimmedPhone.length < 4) {
      throw const LedgerException('手机号至少 4 位');
    }
    if (bucket.members.values
        .any((m) => m.id != memberId && m.phone == trimmedPhone)) {
      throw const LedgerException('该手机号已被本门店其他会员占用');
    }
    final updated = existing.copyWith(
      name: trimmedName,
      phone: trimmedPhone,
      note: note.trim(),
      updatedAt: DateTime.now(),
    );
    bucket.members[memberId] = updated;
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
    final bucket = _requireBucket();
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

    for (final existing in bucket.entries) {
      if (existing.requestId == requestId) {
        final curMember = bucket.members[existing.memberId] ?? member;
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

    final current = bucket.members[member.id];
    if (current == null) {
      throw const LedgerException('未找到指定会员或无权操作');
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
    bucket.members[current.id] = current.copyWith(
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
    bucket.entries.add(entry);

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
    final bucket = _requireBucket();
    if (requestId.trim().isEmpty) {
      throw const LedgerException('缺少幂等请求标识 request_id');
    }

    for (final existing in bucket.entries) {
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

    final targetIndex =
        bucket.entries.indexWhere((e) => e.id == targetEntry.id);
    if (targetIndex < 0) {
      throw const LedgerException('目标流水不存在或无权操作');
    }
    final target = bucket.entries[targetIndex];
    if (target.entryType == LedgerEntryType.voidReversal) {
      throw const LedgerException('冲正流水本身不能再次被冲正');
    }
    if (bucket.entries.any((e) => e.reversedEntryId == target.id)) {
      throw const LedgerException('该笔流水已被撤销，请勿重复冲正');
    }

    final member = bucket.members[target.memberId];
    if (member == null) {
      throw const LedgerException('未找到指定会员或无权操作');
    }
    final reverseAmount = -target.amountCents;
    final newBalance = member.balanceCents + reverseAmount;
    if (newBalance < 0) {
      throw LedgerException(
        '冲正后会员余额将变为负数（$newBalance 分），说明部分充值已被消费，请先处理后续消费流水',
      );
    }

    final now = DateTime.now();
    bucket.members[member.id] = member.copyWith(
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
    bucket.entries.add(reversal);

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

  List<LedgerEntry> _hydrateReversed(
    _OwnerBucket bucket,
    Iterable<LedgerEntry> raw,
  ) {
    final reversedIds = bucket.entries
        .map((e) => e.reversedEntryId)
        .whereType<String>()
        .toSet();
    return raw.map((e) {
      final latestMember = bucket.members[e.memberId];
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
    final bucket = _requireBucket();
    Iterable<LedgerEntry> result = bucket.entries;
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
    final list = _hydrateReversed(bucket, result)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list.take(limit).toList();
  }

  @override
  Future<List<LedgerEntry>> listAllLedgerEntries() async {
    final bucket = _requireBucket();
    final list = _hydrateReversed(bucket, bucket.entries)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }
}
