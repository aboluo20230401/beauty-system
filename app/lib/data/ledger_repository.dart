import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../core/phone_mask.dart';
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

  Future<StaffSession> signUpAsStaff({
    required String email,
    required String password,
    required String joinCode,
    required String displayName,
  });

  Future<void> requestJoinShop({
    required String joinCode,
    required String displayName,
  });

  Future<void> signOut();

  Future<WorkspaceContext> getWorkspaceStatus();

  Future<ShopProfile> getOrCreateShopProfile({
    String defaultName = '我的美业门店',
  });

  Future<ShopProfile> updateShopName(String shopName);

  Future<ShopProfile> updateShopSettings({
    required String shopName,
    required int staffMaxAmountCents,
  });

  Future<ShopProfile> rotateJoinCode();

  Future<List<StaffMember>> listStaff();

  Future<StaffMember> approveStaff(String staffId);

  Future<StaffMember> removeStaff(String staffId);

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

/// 正式 Supabase 实现（多老板强隔离 + 员工审批/秒级移除 + 数据库级防作恶护栏）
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

  Never _rethrowFriendly(Object err) {
    if (err is StaffRemovedException) throw err;
    if (err is LedgerException) throw err;
    if (err is AuthException) {
      final lower = err.message.toLowerCase();
      if (lower.contains('invalid login credentials')) {
        throw const LedgerException('邮箱或密码不正确，请核对后重试');
      }
      if (lower.contains('already registered') ||
          lower.contains('user already exists')) {
        throw const LedgerException('该邮箱已注册，请切换到「账号登录」直接登录');
      }
      if (lower.contains('email not confirmed')) {
        throw const LedgerException('邮箱尚未完成验证，请在收件箱点击验证链接');
      }
      if (lower.contains('password should be at least')) {
        throw const LedgerException('密码长度不足，请至少输入 6 位密码');
      }
      throw LedgerException(err.message);
    }
    if (err is PostgrestException) {
      if (err.message.contains('STAFF_REMOVED')) {
        throw const StaffRemovedException();
      }
      if (err.code == '23505') {
        if (err.message.contains('phone')) {
          throw const LedgerException('本门店该手机号已建档，请直接搜索该会员');
        }
        throw const LedgerException('存在重复记录，请刷新后重试');
      }
      throw LedgerException(err.message);
    }
    throw LedgerException('网络或服务异常，请稍后重试（$err）');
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
      _rethrowFriendly(e);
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
      _rethrowFriendly(e);
    }
  }

  @override
  Future<StaffSession> signUpAsStaff({
    required String email,
    required String password,
    required String joinCode,
    required String displayName,
  }) async {
    try {
      AuthResponse res;
      try {
        res = await _client.auth.signUp(
          email: email.trim(),
          password: password,
        );
      } on AuthException catch (e) {
        final lower = e.message.toLowerCase();
        if (lower.contains('already registered') ||
            lower.contains('user already exists')) {
          res = await _client.auth.signInWithPassword(
            email: email.trim(),
            password: password,
          );
        } else {
          rethrow;
        }
      }
      final user = res.user;
      if (user == null || res.session == null) {
        throw const LedgerException('员工账号未完成登录态建立，请稍后重试');
      }
      try {
        await requestJoinShop(joinCode: joinCode, displayName: displayName);
      } catch (e) {
        await _client.auth.signOut();
        rethrow;
      }
      return StaffSession(
        userId: user.id,
        email: user.email ?? email.trim(),
        isDemo: false,
      );
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<void> requestJoinShop({
    required String joinCode,
    required String displayName,
  }) async {
    try {
      await _client.rpc(
        'beauty_request_join_shop',
        params: {
          'p_join_code': joinCode.trim().toUpperCase(),
          'p_display_name': displayName.trim(),
        },
      );
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<void> signOut() async {
    await _client.auth.signOut();
  }

  @override
  Future<WorkspaceContext> getWorkspaceStatus() async {
    try {
      final data = await _client.rpc('beauty_get_workspace_status');
      return WorkspaceContext.fromMap(Map<String, dynamic>.from(data as Map));
    } catch (e) {
      _rethrowFriendly(e);
    }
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
      _rethrowFriendly(e);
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
      _rethrowFriendly(e);
    }
  }

  @override
  Future<ShopProfile> updateShopSettings({
    required String shopName,
    required int staffMaxAmountCents,
  }) async {
    try {
      final data = await _client.rpc(
        'beauty_update_shop_settings',
        params: {
          'p_shop_name': shopName.trim(),
          'p_staff_max_amount_cents': staffMaxAmountCents,
        },
      );
      return ShopProfile.fromMap(Map<String, dynamic>.from(data as Map));
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<ShopProfile> rotateJoinCode() async {
    try {
      final data = await _client.rpc('beauty_rotate_join_code');
      return ShopProfile.fromMap(Map<String, dynamic>.from(data as Map));
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<List<StaffMember>> listStaff() async {
    try {
      final data = await _client.rpc('beauty_list_staff');
      final rows = (data as List<dynamic>).cast<Map<String, dynamic>>();
      return rows.map(StaffMember.fromMap).toList();
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<StaffMember> approveStaff(String staffId) async {
    try {
      final data = await _client.rpc(
        'beauty_approve_staff',
        params: {'p_staff_id': staffId},
      );
      return StaffMember.fromMap(Map<String, dynamic>.from(data as Map));
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<StaffMember> removeStaff(String staffId) async {
    try {
      final data = await _client.rpc(
        'beauty_remove_staff',
        params: {'p_staff_id': staffId},
      );
      return StaffMember.fromMap(Map<String, dynamic>.from(data as Map));
    } catch (e) {
      _rethrowFriendly(e);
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
      _rethrowFriendly(e);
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
      _rethrowFriendly(e);
    }
  }

  @override
  Future<Member> createMember({
    required String name,
    required String phone,
    String note = '',
  }) async {
    try {
      final data = await _client.rpc(
        'beauty_create_member',
        params: {
          'p_name': name.trim(),
          'p_phone': phone.trim(),
          'p_note': note.trim(),
        },
      );
      final rows = (data as List<dynamic>).cast<Map<String, dynamic>>();
      if (rows.isEmpty) {
        throw const LedgerException('建档未返回会员信息，请重试');
      }
      return Member.fromMap(rows.first);
    } catch (e) {
      _rethrowFriendly(e);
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
      _rethrowFriendly(e);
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
        operatorName: (map['operator_name'] as String?) ?? '',
      );
    } catch (e) {
      _rethrowFriendly(e);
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
      _rethrowFriendly(e);
    }
  }

  @override
  Future<List<LedgerEntry>> listLedgerEntries({
    DateTime? localDay,
    String? memberId,
    int limit = 200,
  }) async {
    try {
      DateTime? start;
      DateTime? end;
      if (localDay != null) {
        start = DateTime(localDay.year, localDay.month, localDay.day).toUtc();
        end = start.add(const Duration(days: 1));
      }
      final data = await _client.rpc(
        'beauty_list_ledger_entries',
        params: {
          'p_start': start?.toIso8601String(),
          'p_end': end?.toIso8601String(),
          'p_member_id': (memberId != null && memberId.isNotEmpty)
              ? memberId
              : null,
          'p_limit': limit,
        },
      );
      final rows = (data as List<dynamic>).cast<Map<String, dynamic>>();
      return rows.map(LedgerEntry.fromMap).toList();
    } catch (e) {
      _rethrowFriendly(e);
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
                isReversedOverride: reversedIds.contains(m['id'] as String),
              ))
          .toList();
    } catch (e) {
      _rethrowFriendly(e);
    }
  }
}

class _OwnerBucket {
  _OwnerBucket({required this.profile});

  ShopProfile profile;
  final Map<String, Member> members = {};
  final List<LedgerEntry> entries = [];
  final List<StaffMember> staff = [];
}

/// 内存账本实现：100% 对齐 PostgreSQL 多老板隔离 + 员工邀请审批 + 秒级移除 + 防作恶护栏语义
class InMemoryLedgerRepository implements LedgerRepository {
  InMemoryLedgerRepository({bool seedDemoData = true}) {
    if (seedDemoData) {
      _seedDemoOwner();
    }
  }

  final _uuid = const Uuid();
  final _rng = Random();
  StaffSession? _session;
  final Map<String, ({String userId, String password})> _usersByEmail = {};
  final Map<String, _OwnerBucket> _bucketsByOwner = {};

  @override
  bool get isDemoMode => true;

  @override
  StaffSession? get currentSession => _session;

  String _generateJoinCode() {
    const chars = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
    while (true) {
      final code =
          List.generate(6, (_) => chars[_rng.nextInt(chars.length)]).join();
      final exists =
          _bucketsByOwner.values.any((b) => b.profile.joinCode == code);
      if (!exists) return code;
    }
  }

  _OwnerBucket _createOwnerBucket(
    String ownerId, {
    String defaultName = '我的美业门店',
    String? fixedJoinCode,
  }) {
    return _bucketsByOwner.putIfAbsent(ownerId, () {
      final now = DateTime.now();
      return _OwnerBucket(
        profile: ShopProfile(
          ownerId: ownerId,
          shopName: defaultName,
          joinCode: fixedJoinCode ?? _generateJoinCode(),
          staffMaxAmountCents: 200000,
          createdAt: now,
          updatedAt: now,
        ),
      );
    });
  }

  ({
    _OwnerBucket bucket,
    bool isOwner,
    String displayName,
  }) _resolveActive() {
    final s = _session;
    if (s == null) {
      throw const LedgerException('未授权操作：请先登录账号');
    }
    final ownBucket = _bucketsByOwner[s.userId];
    if (ownBucket != null) {
      return (bucket: ownBucket, isOwner: true, displayName: '老板');
    }
    for (final b in _bucketsByOwner.values) {
      for (final st in b.staff) {
        if (st.userId == s.userId && st.status == StaffMemberStatus.active) {
          return (bucket: b, isOwner: false, displayName: st.displayName);
        }
      }
    }
    throw const StaffRemovedException();
  }

  _OwnerBucket _requireOwnerBucket() {
    final ctx = _resolveActive();
    if (!ctx.isOwner) {
      throw const LedgerException('权限不足：仅门店老板可执行此操作');
    }
    return ctx.bucket;
  }

  void _seedDemoOwner() {
    const ownerId = 'demo-staff';
    _usersByEmail['demo@shop.local'] =
        (userId: ownerId, password: 'demo-password');
    final bucket = _createOwnerBucket(
      ownerId,
      defaultName: '美业通演示店',
      fixedJoinCode: 'MYT888',
    );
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
        operatorName: '老板',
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
        operatorName: '老板',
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
        operatorName: '老板',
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
    final uid = _uuid.v4();
    _usersByEmail[effectiveEmail] = (userId: uid, password: password);
    _createOwnerBucket(uid);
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
      throw const LedgerException('该邮箱已注册，请切换到「账号登录」直接登录');
    }
    final uid = _uuid.v4();
    _usersByEmail[normalized] = (userId: uid, password: password);
    final trimmedShop = shopName.trim();
    _createOwnerBucket(
      uid,
      defaultName: trimmedShop.isEmpty ? '我的美业门店' : trimmedShop,
    );
    _session = StaffSession(userId: uid, email: normalized, isDemo: true);
    return _session!;
  }

  @override
  Future<StaffSession> signUpAsStaff({
    required String email,
    required String password,
    required String joinCode,
    required String displayName,
  }) async {
    final normalized = email.trim().toLowerCase();
    final existing = _usersByEmail[normalized];
    late String uid;
    if (existing != null) {
      if (existing.password != password) {
        throw const LedgerException('该邮箱已存在但密码不正确');
      }
      uid = existing.userId;
    } else {
      uid = _uuid.v4();
      _usersByEmail[normalized] = (userId: uid, password: password);
    }
    _session = StaffSession(userId: uid, email: normalized, isDemo: true);
    try {
      await requestJoinShop(joinCode: joinCode, displayName: displayName);
    } catch (_) {
      _session = null;
      rethrow;
    }
    return _session!;
  }

  @override
  Future<void> requestJoinShop({
    required String joinCode,
    required String displayName,
  }) async {
    final s = _session;
    if (s == null) throw const LedgerException('未授权操作：请先登录账号');
    final code = joinCode.trim().toUpperCase();
    final name = displayName.trim();
    if (code.length != 6) throw const LedgerException('请输入 6 位门店邀请码');
    if (name.isEmpty) throw const LedgerException('请输入员工姓名');
    if (_bucketsByOwner.containsKey(s.userId)) {
      throw const LedgerException('当前邮箱已是门店老板账号，请使用其他邮箱作为员工账号加入');
    }
    final target = _bucketsByOwner.values
        .where((b) => b.profile.joinCode == code)
        .firstOrNull;
    if (target == null) {
      throw const LedgerException('邀请码无效或已刷新，请向老板索取最新 6 位邀请码');
    }
    final existingIdx = target.staff.indexWhere((st) => st.userId == s.userId);
    if (existingIdx >= 0) {
      final ex = target.staff[existingIdx];
      if (ex.status == StaffMemberStatus.removed) {
        throw LedgerException('您已被「${target.profile.shopName}」移除，无法重新加入');
      }
      return;
    }
    target.staff.add(
      StaffMember(
        id: _uuid.v4(),
        userId: s.userId,
        email: s.email,
        displayName: name,
        status: StaffMemberStatus.pending,
        createdAt: DateTime.now(),
      ),
    );
  }

  @override
  Future<void> signOut() async {
    _session = null;
  }

  @override
  Future<WorkspaceContext> getWorkspaceStatus() async {
    final s = _session;
    if (s == null) throw const LedgerException('未授权访问：请先登录账号');
    final own = _bucketsByOwner[s.userId];
    if (own != null) {
      final pending = own.staff
          .where((e) => e.status == StaffMemberStatus.pending)
          .length;
      return WorkspaceContext(
        status: WorkspaceStatus.owner,
        shopOwnerId: own.profile.ownerId,
        shopName: own.profile.shopName,
        displayName: '老板',
        joinCode: own.profile.joinCode,
        staffMaxAmountCents: own.profile.staffMaxAmountCents,
        pendingStaffCount: pending,
      );
    }
    for (final b in _bucketsByOwner.values) {
      final active = b.staff
          .where((e) =>
              e.userId == s.userId && e.status == StaffMemberStatus.active)
          .firstOrNull;
      if (active != null) {
        return WorkspaceContext(
          status: WorkspaceStatus.staffActive,
          shopOwnerId: b.profile.ownerId,
          shopName: b.profile.shopName,
          displayName: active.displayName,
          joinCode: '',
          staffMaxAmountCents: b.profile.staffMaxAmountCents,
          pendingStaffCount: 0,
        );
      }
    }
    for (final b in _bucketsByOwner.values) {
      final pending = b.staff
          .where((e) =>
              e.userId == s.userId && e.status == StaffMemberStatus.pending)
          .firstOrNull;
      if (pending != null) {
        return WorkspaceContext(
          status: WorkspaceStatus.staffPending,
          shopOwnerId: b.profile.ownerId,
          shopName: b.profile.shopName,
          displayName: pending.displayName,
          joinCode: '',
          staffMaxAmountCents: b.profile.staffMaxAmountCents,
          pendingStaffCount: 0,
        );
      }
    }
    for (final b in _bucketsByOwner.values) {
      final removed = b.staff
          .where((e) =>
              e.userId == s.userId && e.status == StaffMemberStatus.removed)
          .firstOrNull;
      if (removed != null) {
        return WorkspaceContext(
          status: WorkspaceStatus.staffRemoved,
          shopOwnerId: b.profile.ownerId,
          shopName: b.profile.shopName,
          displayName: removed.displayName,
          joinCode: '',
          staffMaxAmountCents: 0,
          pendingStaffCount: 0,
        );
      }
    }
    return const WorkspaceContext(
      status: WorkspaceStatus.unassigned,
      shopOwnerId: '',
      shopName: '',
      displayName: '',
      joinCode: '',
      staffMaxAmountCents: 0,
      pendingStaffCount: 0,
    );
  }

  @override
  Future<ShopProfile> getOrCreateShopProfile({
    String defaultName = '我的美业门店',
  }) async {
    final s = _session;
    if (s == null) throw const LedgerException('未授权访问：请先登录账号');
    return _createOwnerBucket(s.userId, defaultName: defaultName).profile;
  }

  @override
  Future<ShopProfile> updateShopName(String shopName) async {
    final bucket = _requireOwnerBucket();
    return updateShopSettings(
      shopName: shopName,
      staffMaxAmountCents: bucket.profile.staffMaxAmountCents,
    );
  }

  @override
  Future<ShopProfile> updateShopSettings({
    required String shopName,
    required int staffMaxAmountCents,
  }) async {
    final bucket = _requireOwnerBucket();
    final trimmed = shopName.trim();
    if (trimmed.isEmpty) throw const LedgerException('门店名称不能为空');
    if (staffMaxAmountCents < 0) throw const LedgerException('单笔限额不能为负数');
    bucket.profile = ShopProfile(
      ownerId: bucket.profile.ownerId,
      shopName: trimmed,
      joinCode: bucket.profile.joinCode,
      staffMaxAmountCents: staffMaxAmountCents,
      createdAt: bucket.profile.createdAt,
      updatedAt: DateTime.now(),
    );
    return bucket.profile;
  }

  @override
  Future<ShopProfile> rotateJoinCode() async {
    final bucket = _requireOwnerBucket();
    bucket.profile = ShopProfile(
      ownerId: bucket.profile.ownerId,
      shopName: bucket.profile.shopName,
      joinCode: _generateJoinCode(),
      staffMaxAmountCents: bucket.profile.staffMaxAmountCents,
      createdAt: bucket.profile.createdAt,
      updatedAt: DateTime.now(),
    );
    return bucket.profile;
  }

  @override
  Future<List<StaffMember>> listStaff() async {
    final bucket = _requireOwnerBucket();
    final copy = List<StaffMember>.from(bucket.staff);
    int order(StaffMemberStatus s) => switch (s) {
          StaffMemberStatus.pending => 0,
          StaffMemberStatus.active => 1,
          StaffMemberStatus.removed => 2,
        };
    copy.sort((a, b) {
      final c = order(a.status).compareTo(order(b.status));
      return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
    });
    return copy;
  }

  @override
  Future<StaffMember> approveStaff(String staffId) async {
    final bucket = _requireOwnerBucket();
    final idx = bucket.staff.indexWhere(
        (s) => s.id == staffId && s.status == StaffMemberStatus.pending);
    if (idx < 0) throw const LedgerException('未找到待审核的员工申请');
    final updated = bucket.staff[idx].copyWith(
      status: StaffMemberStatus.active,
      approvedAt: DateTime.now(),
    );
    bucket.staff[idx] = updated;
    return updated;
  }

  @override
  Future<StaffMember> removeStaff(String staffId) async {
    final bucket = _requireOwnerBucket();
    final idx = bucket.staff.indexWhere((s) =>
        s.id == staffId &&
        (s.status == StaffMemberStatus.active ||
            s.status == StaffMemberStatus.pending));
    if (idx < 0) throw const LedgerException('未找到可移除的员工记录');
    final updated = bucket.staff[idx].copyWith(
      status: StaffMemberStatus.removed,
      removedAt: DateTime.now(),
    );
    bucket.staff[idx] = updated;
    return updated;
  }

  @override
  Future<List<Member>> searchMembers(String query) async {
    final ctx = _resolveActive();
    final bucket = ctx.bucket;
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      if (!ctx.isOwner) return const [];
      final all = bucket.members.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return all.take(50).toList();
    }
    if (!ctx.isOwner && q.length < 2) return const [];

    final filtered = bucket.members.values.where((m) {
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
      return r != 0 ? r : b.updatedAt.compareTo(a.updatedAt);
    });
    final limited = filtered.take(ctx.isOwner ? 50 : 10);
    return limited
        .map((m) => ctx.isOwner ? m : m.copyWith(phone: PhoneMask.mask(m.phone)))
        .toList();
  }

  @override
  Future<List<Member>> listAllMembers() async {
    final bucket = _requireOwnerBucket();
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
    final ctx = _resolveActive();
    final bucket = ctx.bucket;
    final trimmedName = name.trim();
    final trimmedPhone = phone.trim();
    if (trimmedName.isEmpty) throw const LedgerException('请输入会员姓名');
    if (trimmedPhone.length < 4) throw const LedgerException('手机号至少 4 位');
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
    return ctx.isOwner
        ? member
        : member.copyWith(phone: PhoneMask.mask(member.phone));
  }

  @override
  Future<Member> updateMemberProfile({
    required String memberId,
    required String name,
    required String phone,
    String note = '',
  }) async {
    final bucket = _requireOwnerBucket();
    final existing = bucket.members[memberId];
    if (existing == null) throw const LedgerException('未找到指定会员或无权操作');
    final trimmedName = name.trim();
    final trimmedPhone = phone.trim();
    if (trimmedName.isEmpty) throw const LedgerException('请输入会员姓名');
    if (trimmedPhone.length < 4) throw const LedgerException('手机号至少 4 位');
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
    final ctx = _resolveActive();
    final bucket = ctx.bucket;
    if (requestId.trim().isEmpty) {
      throw const LedgerException('缺少幂等请求标识 request_id');
    }
    if (amountCents <= 0) throw const LedgerException('操作金额必须大于 0 分');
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
    if (!ctx.isOwner &&
        bucket.profile.staffMaxAmountCents > 0 &&
        amountCents > bucket.profile.staffMaxAmountCents) {
      final limitYuan =
          (bucket.profile.staffMaxAmountCents / 100).toStringAsFixed(2);
      throw LedgerException('单笔金额超出员工操作限额（上限 ¥$limitYuan），请联系老板亲自操作');
    }

    for (final existing in bucket.entries) {
      if (existing.requestId == requestId) {
        final curMember = bucket.members[existing.memberId] ?? member;
        return TransactionReceipt(
          duplicated: true,
          entryId: existing.id,
          memberId: existing.memberId,
          memberName: curMember.name,
          memberPhone: ctx.isOwner
              ? curMember.phone
              : PhoneMask.mask(curMember.phone),
          entryType: existing.entryType,
          paymentChannel: existing.paymentChannel,
          amountCents: existing.amountCents,
          balanceAfterCents: existing.balanceAfterCents,
          createdAt: existing.createdAt,
          note: existing.note,
          operatorName: existing.operatorName,
        );
      }
    }

    final current = bucket.members[member.id];
    if (current == null) throw const LedgerException('未找到指定会员或无权操作');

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
      operatorName: ctx.displayName,
      note: note.trim(),
      createdAt: now,
    );
    bucket.entries.add(entry);

    return TransactionReceipt(
      duplicated: false,
      entryId: entry.id,
      memberId: current.id,
      memberName: current.name,
      memberPhone:
          ctx.isOwner ? current.phone : PhoneMask.mask(current.phone),
      entryType: entryType,
      paymentChannel: paymentChannel,
      amountCents: signedAmount,
      balanceAfterCents: newBalance,
      createdAt: now,
      note: entry.note,
      operatorName: ctx.displayName,
    );
  }

  @override
  Future<TransactionReceipt> reverseLedgerEntry({
    required String requestId,
    required LedgerEntry targetEntry,
    String note = '手动错账冲正',
  }) async {
    final bucket = _requireOwnerBucket();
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
          operatorName: existing.operatorName,
        );
      }
    }

    final targetIndex =
        bucket.entries.indexWhere((e) => e.id == targetEntry.id);
    if (targetIndex < 0) throw const LedgerException('目标流水不存在或无权操作');
    final target = bucket.entries[targetIndex];
    if (target.entryType == LedgerEntryType.voidReversal) {
      throw const LedgerException('冲正流水本身不能再次被冲正');
    }
    if (bucket.entries.any((e) => e.reversedEntryId == target.id)) {
      throw const LedgerException('该笔流水已被撤销，请勿重复冲正');
    }

    final member = bucket.members[target.memberId];
    if (member == null) throw const LedgerException('未找到指定会员或无权操作');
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
      operatorName: '老板',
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
      operatorName: '老板',
    );
  }

  List<LedgerEntry> _hydrateReversed(
    _OwnerBucket bucket,
    Iterable<LedgerEntry> raw, {
    required bool isOwner,
  }) {
    final reversedIds = bucket.entries
        .map((e) => e.reversedEntryId)
        .whereType<String>()
        .toSet();
    return raw.map((e) {
      final latestMember = bucket.members[e.memberId];
      final rawPhone = latestMember?.phone ?? e.memberPhone;
      return LedgerEntry(
        id: e.id,
        requestId: e.requestId,
        memberId: e.memberId,
        memberName: latestMember?.name ?? e.memberName,
        memberPhone: isOwner ? rawPhone : PhoneMask.mask(rawPhone),
        entryType: e.entryType,
        amountCents: e.amountCents,
        balanceAfterCents: e.balanceAfterCents,
        paymentChannel: e.paymentChannel,
        reversedEntryId: e.reversedEntryId,
        operatorId: e.operatorId,
        operatorName: e.operatorName.isEmpty ? '老板' : e.operatorName,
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
    final ctx = _resolveActive();
    final bucket = ctx.bucket;
    Iterable<LedgerEntry> result = bucket.entries;
    if (!ctx.isOwner) {
      result = result.where((e) => e.operatorId == _session!.userId);
    }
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
    final list = _hydrateReversed(bucket, result, isOwner: ctx.isOwner)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list.take(limit).toList();
  }

  @override
  Future<List<LedgerEntry>> listAllLedgerEntries() async {
    final bucket = _requireOwnerBucket();
    final list = _hydrateReversed(bucket, bucket.entries, isOwner: true)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }
}
