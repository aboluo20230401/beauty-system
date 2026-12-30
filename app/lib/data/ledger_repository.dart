import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../config/app_config.dart';
import '../core/phone_mask.dart';
import 'models/ledger_models.dart';

abstract class LedgerRepository {
  bool get isDemoMode;
  StaffSession? get currentSession;

  Future<PlatformPublicInfo> getPlatformPublicInfo();

  /// 支持 11 位手机号登录，并向下兼容历史邮箱账号
  Future<StaffSession> signIn({
    required String email,
    required String password,
  });

  /// 老板开店注册（真实姓名 + 手机号 + 密码）
  Future<StaffSession> signUp({
    required String email,
    required String password,
    String shopName = '我的美业门店',
    String realName = '',
    String phone = '',
  });

  /// 员工加入注册（6位邀请码 + 真实姓名 + 手机号 + 密码）
  Future<StaffSession> signUpAsStaff({
    required String email,
    required String password,
    required String joinCode,
    required String displayName,
    String phone = '',
  });

  Future<void> requestJoinShop({
    required String joinCode,
    required String displayName,
    String phone = '',
  });

  Future<void> signOut();

  Future<void> changeOwnPassword(String newPassword);

  Future<void> submitPasswordResetRequest({
    required String phone,
    required String realName,
    String shopName = '',
    String roleHint = 'owner',
  });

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

  Future<void> redeemActivationCode(String code);

  Future<List<StaffMember>> listStaff();

  Future<StaffMember> approveStaff(String staffId);

  Future<StaffMember> removeStaff(String staffId);

  Future<void> ownerResetStaffPassword({
    required String staffId,
    required String tempPassword,
  });

  // 平台超级管理员后台接口
  Future<List<AdminShopItem>> adminListShops({String query = ''});

  Future<void> adminGrantLicense({
    required String shopOwnerId,
    required String action,
    int days = 31,
  });

  Future<List<ActivationCodeItem>> adminGenerateCodes({
    required String planType,
    int count = 1,
    String note = '',
  });

  Future<List<ActivationCodeItem>> adminListCodes({int limit = 50});

  Future<List<AdminUserItem>> adminSearchUsers({String query = ''});

  Future<List<PasswordResetRequestItem>> adminListResetRequests();

  Future<void> adminResetUserPassword({
    required String targetUserId,
    required String tempPassword,
    String? requestId,
  });

  Future<void> adminRejectResetRequest(String requestId);

  Future<PlatformPublicInfo> adminUpdatePlatformConfig({
    required String supportWechat,
    required String pricingNotice,
  });

  // 业务账本接口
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

/// 正式 Supabase 实现（美业通 v2.0 商业版）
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
        throw const LedgerException('账号或密码不正确，请核对后重试');
      }
      if (lower.contains('already registered') ||
          lower.contains('user already exists')) {
        throw const LedgerException('该手机号/账号已注册，请直接登录或点忘记密码');
      }
      if (lower.contains('email not confirmed')) {
        throw const LedgerException('账号尚未完成验证，请联系平台客服');
      }
      if (lower.contains('password should be at least')) {
        throw const LedgerException('密码长度不足，请至少输入 6 位密码');
      }
      if (lower.contains('new password should be different')) {
        throw const LedgerException('新密码不能与原密码相同，请更换其他密码');
      }
      throw LedgerException(err.message);
    }
    if (err is PostgrestException) {
      if (err.message.contains('STAFF_REMOVED')) {
        throw const StaffRemovedException();
      }
      if (err.message.contains('LICENSE_UNACTIVATED')) {
        throw const LedgerException('门店尚未开通正式授权，请先输入激活码或联系平台客服开通');
      }
      if (err.message.contains('LICENSE_EXPIRED')) {
        throw const LedgerException('门店授权已到期，历史账本仍可查看和导出，续费后恢复记账');
      }
      if (err.message.contains('LICENSE_SUSPENDED')) {
        throw const LedgerException('门店授权已停用，请联系平台客服处理');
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
  Future<PlatformPublicInfo> getPlatformPublicInfo() async {
    try {
      final data = await _client.rpc('beauty_get_platform_public_info');
      return PlatformPublicInfo.fromMap(
        Map<String, dynamic>.from(data as Map),
      );
    } catch (_) {
      return const PlatformPublicInfo(
        supportWechat: '请联系平台客服微信开通授权或找回密码',
        pricingNotice: '美业通正式版支持月卡/年卡/永久授权，联系平台客服开通或输入激活码即可使用。',
      );
    }
  }

  @override
  Future<StaffSession> signIn({
    required String email,
    required String password,
  }) async {
    try {
      final authEmail = AppConfig.accountToAuthEmail(email);
      final res = await _client.auth.signInWithPassword(
        email: authEmail,
        password: password,
      );
      final user = res.user;
      if (user == null) {
        throw const LedgerException('登录未返回账号信息，请重试');
      }
      return StaffSession(
        userId: user.id,
        email: user.email ?? authEmail,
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
    String realName = '',
    String phone = '',
  }) async {
    try {
      final effectivePhone = phone.trim().isNotEmpty
          ? phone.trim()
          : (email.contains('@') ? '' : email.trim());
      final authEmail = AppConfig.accountToAuthEmail(
        effectivePhone.isNotEmpty ? effectivePhone : email,
      );
      final res = await _client.auth.signUp(
        email: authEmail,
        password: password,
      );
      final user = res.user;
      if (user == null || res.session == null) {
        throw const LedgerException('注册未返回有效会话，请稍后重试');
      }
      await _client.rpc(
        'beauty_create_owner_shop',
        params: {
          'p_shop_name': shopName.trim().isEmpty ? '我的美业门店' : shopName.trim(),
          'p_owner_name': realName.trim(),
          'p_owner_phone': effectivePhone,
        },
      );
      return StaffSession(
        userId: user.id,
        email: user.email ?? authEmail,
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
    String phone = '',
  }) async {
    try {
      final effectivePhone = phone.trim().isNotEmpty
          ? phone.trim()
          : (email.contains('@') ? '' : email.trim());
      final authEmail = AppConfig.accountToAuthEmail(
        effectivePhone.isNotEmpty ? effectivePhone : email,
      );
      AuthResponse res;
      try {
        res = await _client.auth.signUp(
          email: authEmail,
          password: password,
        );
      } on AuthException catch (e) {
        final lower = e.message.toLowerCase();
        if (lower.contains('already registered') ||
            lower.contains('user already exists')) {
          res = await _client.auth.signInWithPassword(
            email: authEmail,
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
        await requestJoinShop(
          joinCode: joinCode,
          displayName: displayName,
          phone: effectivePhone,
        );
      } catch (e) {
        await _client.auth.signOut();
        rethrow;
      }
      return StaffSession(
        userId: user.id,
        email: user.email ?? authEmail,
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
    String phone = '',
  }) async {
    try {
      await _client.rpc(
        'beauty_request_join_shop',
        params: {
          'p_join_code': joinCode.trim().toUpperCase(),
          'p_display_name': displayName.trim(),
          'p_phone': phone.trim(),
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
  Future<void> changeOwnPassword(String newPassword) async {
    try {
      if (newPassword.length < 6) {
        throw const LedgerException('新密码长度至少 6 位');
      }
      await _client.auth.updateUser(UserAttributes(password: newPassword));
      await _client.rpc('beauty_clear_must_change_password');
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<void> submitPasswordResetRequest({
    required String phone,
    required String realName,
    String shopName = '',
    String roleHint = 'owner',
  }) async {
    try {
      await _client.rpc(
        'beauty_submit_password_reset_request',
        params: {
          'p_phone': phone.trim(),
          'p_real_name': realName.trim(),
          'p_shop_name': shopName.trim(),
          'p_role_hint': roleHint,
        },
      );
    } catch (e) {
      _rethrowFriendly(e);
    }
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
  Future<void> redeemActivationCode(String code) async {
    try {
      await _client.rpc(
        'beauty_redeem_activation_code',
        params: {'p_code': code.trim().toUpperCase()},
      );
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
  Future<void> ownerResetStaffPassword({
    required String staffId,
    required String tempPassword,
  }) async {
    try {
      await _client.rpc(
        'beauty_owner_reset_staff_password',
        params: {
          'p_staff_id': staffId,
          'p_temp_password': tempPassword,
        },
      );
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<List<AdminShopItem>> adminListShops({String query = ''}) async {
    try {
      final data = await _client.rpc(
        'beauty_admin_list_shops',
        params: {'p_query': query.trim()},
      );
      final rows = (data as List<dynamic>).cast<Map<String, dynamic>>();
      return rows.map(AdminShopItem.fromMap).toList();
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<void> adminGrantLicense({
    required String shopOwnerId,
    required String action,
    int days = 31,
  }) async {
    try {
      await _client.rpc(
        'beauty_admin_grant_license',
        params: {
          'p_shop_owner_id': shopOwnerId,
          'p_action': action,
          'p_days': days,
        },
      );
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<List<ActivationCodeItem>> adminGenerateCodes({
    required String planType,
    int count = 1,
    String note = '',
  }) async {
    try {
      final data = await _client.rpc(
        'beauty_admin_generate_codes',
        params: {
          'p_plan_type': planType,
          'p_count': count,
          'p_note': note.trim(),
        },
      );
      final rows = (data as List<dynamic>).cast<Map<String, dynamic>>();
      return rows.map(ActivationCodeItem.fromMap).toList();
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<List<ActivationCodeItem>> adminListCodes({int limit = 50}) async {
    try {
      final data = await _client.rpc(
        'beauty_admin_list_codes',
        params: {'p_limit': limit},
      );
      final rows = (data as List<dynamic>).cast<Map<String, dynamic>>();
      return rows.map(ActivationCodeItem.fromMap).toList();
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<List<AdminUserItem>> adminSearchUsers({String query = ''}) async {
    try {
      final data = await _client.rpc(
        'beauty_admin_search_users',
        params: {'p_query': query.trim()},
      );
      final rows = (data as List<dynamic>).cast<Map<String, dynamic>>();
      return rows.map(AdminUserItem.fromMap).toList();
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<List<PasswordResetRequestItem>> adminListResetRequests() async {
    try {
      final data = await _client.rpc('beauty_admin_list_reset_requests');
      final rows = (data as List<dynamic>).cast<Map<String, dynamic>>();
      return rows.map(PasswordResetRequestItem.fromMap).toList();
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<void> adminResetUserPassword({
    required String targetUserId,
    required String tempPassword,
    String? requestId,
  }) async {
    try {
      await _client.rpc(
        'beauty_admin_reset_user_password',
        params: {
          'p_target_user_id': targetUserId,
          'p_temp_password': tempPassword,
          'p_request_id': requestId,
        },
      );
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<void> adminRejectResetRequest(String requestId) async {
    try {
      await _client.rpc(
        'beauty_admin_reject_reset_request',
        params: {'p_request_id': requestId},
      );
    } catch (e) {
      _rethrowFriendly(e);
    }
  }

  @override
  Future<PlatformPublicInfo> adminUpdatePlatformConfig({
    required String supportWechat,
    required String pricingNotice,
  }) async {
    try {
      final data = await _client.rpc(
        'beauty_admin_update_platform_config',
        params: {
          'p_support_wechat': supportWechat.trim(),
          'p_pricing_notice': pricingNotice.trim(),
        },
      );
      return PlatformPublicInfo.fromMap(
        Map<String, dynamic>.from(data as Map),
      );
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

class _MemUser {
  _MemUser({
    required this.userId,
    required this.email,
    required this.password,
    required this.realName,
    required this.phone,
    this.isPlatformAdmin = false,
  });

  final String userId;
  final String email;
  String password;
  String realName;
  String phone;
  bool isPlatformAdmin;
  bool mustChangePassword = false;
  final DateTime createdAt = DateTime.now();
}

class _OwnerBucket {
  _OwnerBucket({
    required this.profile,
    this.ownerName = '',
    this.ownerPhone = '',
    this.licenseStatus = LicenseStatus.active,
    this.licensePlan = 'lifetime',
  });

  ShopProfile profile;
  String ownerName;
  String ownerPhone;
  LicenseStatus licenseStatus;
  String licensePlan;
  DateTime? licenseExpiresAt;
  final Map<String, Member> members = {};
  final List<LedgerEntry> entries = [];
  final List<StaffMember> staff = [];

  LicenseStatus get effectiveLicenseStatus {
    if (licenseStatus == LicenseStatus.suspended) {
      return LicenseStatus.suspended;
    }
    if (licenseStatus != LicenseStatus.active) {
      return LicenseStatus.pendingActivation;
    }
    if (licensePlan == 'lifetime') return LicenseStatus.active;
    if (licenseExpiresAt == null || licenseExpiresAt!.isBefore(DateTime.now())) {
      return LicenseStatus.expired;
    }
    return LicenseStatus.active;
  }
}

/// 内存账本实现：100% 对齐美业通 v2.0 收费授权 + 卡密 + 分层重置密码 + 平台超管语义
class InMemoryLedgerRepository implements LedgerRepository {
  InMemoryLedgerRepository({
    bool seedDemoData = true,
    this.requireLicenseOnSignUp = false,
  }) {
    if (seedDemoData) {
      _seedDemoOwner();
    }
  }

  /// 默认 false 保持历史单测无需额外发卡密；商业化测试中可设为 true 验证未开通拦截与卡密激活
  final bool requireLicenseOnSignUp;

  final _uuid = const Uuid();
  final _rng = Random();
  StaffSession? _session;
  final Map<String, _MemUser> _usersByEmail = {};
  final Map<String, _MemUser> _usersById = {};
  final Map<String, _OwnerBucket> _bucketsByOwner = {};
  final Map<String, ActivationCodeItem> _codes = {};
  final List<PasswordResetRequestItem> _resetRequests = [];
  PlatformPublicInfo _platformInfo = const PlatformPublicInfo(
    supportWechat: 'meiyetong_kf（演示客服微信号）',
    pricingNotice: '联系平台客服微信转账开通，支持月卡/年卡/永久版。',
  );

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

  String _generateActivationCode() {
    const chars = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
    while (true) {
      final p1 =
          List.generate(4, (_) => chars[_rng.nextInt(chars.length)]).join();
      final p2 =
          List.generate(4, (_) => chars[_rng.nextInt(chars.length)]).join();
      final code = 'MYT-$p1-$p2';
      if (!_codes.containsKey(code)) return code;
    }
  }

  _OwnerBucket _createOwnerBucket(
    String ownerId, {
    String defaultName = '我的美业门店',
    String ownerName = '',
    String ownerPhone = '',
    String? fixedJoinCode,
    bool autoActivate = true,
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
        ownerName: ownerName,
        ownerPhone: ownerPhone,
        licenseStatus: autoActivate
            ? LicenseStatus.active
            : LicenseStatus.pendingActivation,
        licensePlan: autoActivate ? 'lifetime' : 'unpaid',
      );
    });
  }

  _MemUser _requireAdminUser() {
    final s = _session;
    if (s == null) throw const LedgerException('未授权访问：请先登录');
    final u = _usersById[s.userId];
    if (u == null || !u.isPlatformAdmin) {
      throw const LedgerException('权限不足：仅平台超级管理员可执行此操作');
    }
    return u;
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

  void _assertLicensed(_OwnerBucket bucket) {
    final st = bucket.effectiveLicenseStatus;
    if (st == LicenseStatus.suspended) {
      throw const LedgerException('门店授权已停用，请联系平台客服处理');
    }
    if (st == LicenseStatus.pendingActivation) {
      throw const LedgerException('门店尚未开通正式授权，请先输入激活码或联系平台客服开通');
    }
    if (st == LicenseStatus.expired) {
      throw const LedgerException('门店授权已到期，历史账本仍可查看和导出，续费后恢复记账');
    }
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
    final demoUser = _MemUser(
      userId: ownerId,
      email: 'demo@shop.local',
      password: 'demo-password',
      realName: '演示老板',
      phone: '13800000000',
      isPlatformAdmin: true,
    );
    _usersByEmail[demoUser.email] = demoUser;
    _usersById[ownerId] = demoUser;
    final bucket = _createOwnerBucket(
      ownerId,
      defaultName: '美业通演示店',
      ownerName: '演示老板',
      ownerPhone: '13800000000',
      fixedJoinCode: 'MYT888',
      autoActivate: true,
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

  /// 供测试设定超管账号
  void promoteToPlatformAdmin(String emailOrPhone) {
    final key = AppConfig.accountToAuthEmail(emailOrPhone);
    final u = _usersByEmail[key];
    if (u != null) u.isPlatformAdmin = true;
  }

  @override
  Future<PlatformPublicInfo> getPlatformPublicInfo() async => _platformInfo;

  @override
  Future<StaffSession> signIn({
    required String email,
    required String password,
  }) async {
    final normalized = email.trim().isEmpty
        ? 'demo@shop.local'
        : AppConfig.accountToAuthEmail(email);
    final existing = _usersByEmail[normalized];
    if (existing != null) {
      if (existing.password != password) {
        throw const LedgerException('账号或密码不正确，请核对后重试');
      }
      _session = StaffSession(
        userId: existing.userId,
        email: normalized,
        isDemo: true,
      );
      return _session!;
    }
    final uid = _uuid.v4();
    final u = _MemUser(
      userId: uid,
      email: normalized,
      password: password,
      realName: '老板',
      phone: '',
    );
    _usersByEmail[normalized] = u;
    _usersById[uid] = u;
    _createOwnerBucket(uid, autoActivate: !requireLicenseOnSignUp);
    _session = StaffSession(userId: uid, email: normalized, isDemo: true);
    return _session!;
  }

  @override
  Future<StaffSession> signUp({
    required String email,
    required String password,
    String shopName = '我的美业门店',
    String realName = '',
    String phone = '',
  }) async {
    final effectivePhone = phone.trim().isNotEmpty
        ? phone.trim()
        : (email.contains('@') ? '' : email.trim());
    final authEmail = AppConfig.accountToAuthEmail(
      effectivePhone.isNotEmpty ? effectivePhone : email,
    );
    if (_usersByEmail.containsKey(authEmail)) {
      throw const LedgerException('该手机号/账号已注册，请直接登录');
    }
    final uid = _uuid.v4();
    final u = _MemUser(
      userId: uid,
      email: authEmail,
      password: password,
      realName: realName.trim(),
      phone: effectivePhone,
    );
    _usersByEmail[authEmail] = u;
    _usersById[uid] = u;
    _createOwnerBucket(
      uid,
      defaultName: shopName.trim().isEmpty ? '我的美业门店' : shopName.trim(),
      ownerName: realName.trim(),
      ownerPhone: effectivePhone,
      autoActivate: !requireLicenseOnSignUp,
    );
    _session = StaffSession(userId: uid, email: authEmail, isDemo: true);
    return _session!;
  }

  @override
  Future<StaffSession> signUpAsStaff({
    required String email,
    required String password,
    required String joinCode,
    required String displayName,
    String phone = '',
  }) async {
    final effectivePhone = phone.trim().isNotEmpty
        ? phone.trim()
        : (email.contains('@') ? '' : email.trim());
    final authEmail = AppConfig.accountToAuthEmail(
      effectivePhone.isNotEmpty ? effectivePhone : email,
    );
    final existing = _usersByEmail[authEmail];
    late String uid;
    if (existing != null) {
      if (existing.password != password) {
        throw const LedgerException('该账号已存在但密码不正确');
      }
      uid = existing.userId;
    } else {
      uid = _uuid.v4();
      final u = _MemUser(
        userId: uid,
        email: authEmail,
        password: password,
        realName: displayName.trim(),
        phone: effectivePhone,
      );
      _usersByEmail[authEmail] = u;
      _usersById[uid] = u;
    }
    _session = StaffSession(userId: uid, email: authEmail, isDemo: true);
    try {
      await requestJoinShop(
        joinCode: joinCode,
        displayName: displayName,
        phone: effectivePhone,
      );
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
    String phone = '',
  }) async {
    final s = _session;
    if (s == null) throw const LedgerException('未授权操作：请先登录账号');
    final code = joinCode.trim().toUpperCase();
    final name = displayName.trim();
    if (code.length != 6) throw const LedgerException('请输入 6 位门店邀请码');
    if (name.isEmpty) throw const LedgerException('请输入员工姓名');
    if (_bucketsByOwner.containsKey(s.userId)) {
      throw const LedgerException('当前账号已是门店老板，请使用其他手机号作为员工加入');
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
        phone: phone.trim(),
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
  Future<void> changeOwnPassword(String newPassword) async {
    final s = _session;
    if (s == null) throw const LedgerException('请先登录');
    if (newPassword.length < 6) throw const LedgerException('新密码长度至少 6 位');
    final u = _usersById[s.userId];
    if (u != null) {
      u.password = newPassword;
      u.mustChangePassword = false;
    }
  }

  @override
  Future<void> submitPasswordResetRequest({
    required String phone,
    required String realName,
    String shopName = '',
    String roleHint = 'owner',
  }) async {
    final trimmedPhone = phone.trim();
    final trimmedName = realName.trim();
    if (trimmedPhone.length < 4) throw const LedgerException('请输入有效手机号');
    if (trimmedName.isEmpty) throw const LedgerException('请输入真实姓名');

    final matchedUser = _usersById.values
        .where((u) => u.phone == trimmedPhone)
        .firstOrNull;
    String matchedShop = '';
    if (matchedUser != null) {
      final own = _bucketsByOwner[matchedUser.userId];
      if (own != null) {
        matchedShop = own.profile.shopName;
      } else {
        for (final b in _bucketsByOwner.values) {
          if (b.staff.any((s) => s.userId == matchedUser.userId)) {
            matchedShop = b.profile.shopName;
            break;
          }
        }
      }
    }

    _resetRequests.insert(
      0,
      PasswordResetRequestItem(
        id: _uuid.v4(),
        phone: trimmedPhone,
        realName: trimmedName,
        shopName: shopName.trim(),
        roleHint: roleHint,
        status: 'pending',
        matchedUserId: matchedUser?.userId,
        matchedRealName: matchedUser?.realName ?? '',
        matchedShopName: matchedShop,
        createdAt: DateTime.now(),
      ),
    );
  }

  @override
  Future<WorkspaceContext> getWorkspaceStatus() async {
    final s = _session;
    if (s == null) throw const LedgerException('未授权访问：请先登录账号');
    final curUser = _usersById[s.userId];
    final isAdmin = curUser?.isPlatformAdmin ?? false;
    final mustChange = curUser?.mustChangePassword ?? false;
    final pendingResets = isAdmin
        ? _resetRequests.where((r) => r.status == 'pending').length
        : 0;

    final own = _bucketsByOwner[s.userId];
    if (own != null) {
      final pending = own.staff
          .where((e) => e.status == StaffMemberStatus.pending)
          .length;
      return WorkspaceContext(
        status: WorkspaceStatus.owner,
        shopOwnerId: own.profile.ownerId,
        shopName: own.profile.shopName,
        displayName: own.ownerName.isEmpty ? '老板' : own.ownerName,
        joinCode: own.profile.joinCode,
        staffMaxAmountCents: own.profile.staffMaxAmountCents,
        pendingStaffCount: pending,
        isPlatformAdmin: isAdmin,
        mustChangePassword: mustChange,
        licenseStatus: own.effectiveLicenseStatus,
        licensePlan: own.licensePlan,
        licenseExpiresAt: own.licenseExpiresAt,
        supportWechat: _platformInfo.supportWechat,
        pricingNotice: _platformInfo.pricingNotice,
        pendingResetCount: pendingResets,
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
          isPlatformAdmin: isAdmin,
          mustChangePassword: mustChange,
          licenseStatus: b.effectiveLicenseStatus,
          licensePlan: b.licensePlan,
          licenseExpiresAt: b.licenseExpiresAt,
          supportWechat: _platformInfo.supportWechat,
          pricingNotice: _platformInfo.pricingNotice,
          pendingResetCount: pendingResets,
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
          isPlatformAdmin: isAdmin,
          mustChangePassword: mustChange,
          supportWechat: _platformInfo.supportWechat,
          pricingNotice: _platformInfo.pricingNotice,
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
          licenseStatus: LicenseStatus.suspended,
        );
      }
    }
    return WorkspaceContext(
      status: WorkspaceStatus.unassigned,
      shopOwnerId: '',
      shopName: '',
      displayName: '',
      joinCode: '',
      staffMaxAmountCents: 0,
      pendingStaffCount: 0,
      isPlatformAdmin: isAdmin,
      mustChangePassword: mustChange,
      licenseStatus: LicenseStatus.pendingActivation,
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
  Future<void> redeemActivationCode(String code) async {
    final bucket = _requireOwnerBucket();
    final key = code.trim().toUpperCase();
    final item = _codes[key];
    if (item == null) throw const LedgerException('激活码无效，请核对后重试');
    if (item.isUsed) throw const LedgerException('该激活码已被使用，无法重复兑换');
    _codes[key] = ActivationCodeItem(
      code: item.code,
      planType: item.planType,
      durationDays: item.durationDays,
      note: item.note,
      usedShopName: bucket.profile.shopName,
      usedAt: DateTime.now(),
      createdAt: item.createdAt,
    );
    bucket.licenseStatus = LicenseStatus.active;
    if (item.planType == 'lifetime' || bucket.licensePlan == 'lifetime') {
      bucket.licensePlan = 'lifetime';
      bucket.licenseExpiresAt = null;
    } else {
      final base = (bucket.licenseExpiresAt != null &&
              bucket.licenseExpiresAt!.isAfter(DateTime.now()))
          ? bucket.licenseExpiresAt!
          : DateTime.now();
      bucket.licensePlan = item.planType;
      bucket.licenseExpiresAt = base.add(Duration(days: item.durationDays));
    }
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
  Future<void> ownerResetStaffPassword({
    required String staffId,
    required String tempPassword,
  }) async {
    final bucket = _requireOwnerBucket();
    if (tempPassword.length < 6) throw const LedgerException('临时密码长度至少 6 位');
    final staff = bucket.staff
        .where((s) =>
            s.id == staffId &&
            (s.status == StaffMemberStatus.active ||
                s.status == StaffMemberStatus.pending))
        .firstOrNull;
    if (staff == null) throw const LedgerException('未找到本店该员工记录');
    final user = _usersById[staff.userId];
    if (user == null) throw const LedgerException('目标账号不存在');
    user.password = tempPassword;
    user.mustChangePassword = true;
  }

  @override
  Future<List<AdminShopItem>> adminListShops({String query = ''}) async {
    _requireAdminUser();
    final q = query.trim().toLowerCase();
    return _bucketsByOwner.values.where((b) {
      if (q.isEmpty) return true;
      final u = _usersById[b.profile.ownerId];
      return b.profile.shopName.toLowerCase().contains(q) ||
          b.ownerName.toLowerCase().contains(q) ||
          b.ownerPhone.contains(q) ||
          (u?.email.toLowerCase().contains(q) ?? false);
    }).map((b) {
      final u = _usersById[b.profile.ownerId];
      return AdminShopItem(
        ownerId: b.profile.ownerId,
        shopName: b.profile.shopName,
        ownerName: b.ownerName,
        ownerPhone: b.ownerPhone,
        ownerEmail: u?.email ?? '',
        licenseStatus: b.effectiveLicenseStatus,
        licensePlan: b.licensePlan,
        licenseExpiresAt: b.licenseExpiresAt,
        staffCount: b.staff
            .where((s) => s.status == StaffMemberStatus.active)
            .length,
        memberCount: b.members.length,
        createdAt: b.profile.createdAt,
      );
    }).toList();
  }

  @override
  Future<void> adminGrantLicense({
    required String shopOwnerId,
    required String action,
    int days = 31,
  }) async {
    _requireAdminUser();
    final bucket = _bucketsByOwner[shopOwnerId];
    if (bucket == null) throw const LedgerException('未找到目标门店');
    if (action == 'suspend') {
      bucket.licenseStatus = LicenseStatus.suspended;
    } else if (action == 'pending') {
      bucket.licenseStatus = LicenseStatus.pendingActivation;
      bucket.licensePlan = 'unpaid';
      bucket.licenseExpiresAt = null;
    } else if (action == 'lifetime') {
      bucket.licenseStatus = LicenseStatus.active;
      bucket.licensePlan = 'lifetime';
      bucket.licenseExpiresAt = null;
    } else {
      final base = (bucket.licenseExpiresAt != null &&
              bucket.licenseExpiresAt!.isAfter(DateTime.now()))
          ? bucket.licenseExpiresAt!
          : DateTime.now();
      bucket.licenseStatus = LicenseStatus.active;
      bucket.licensePlan = action;
      bucket.licenseExpiresAt = base.add(Duration(days: days));
    }
  }

  @override
  Future<List<ActivationCodeItem>> adminGenerateCodes({
    required String planType,
    int count = 1,
    String note = '',
  }) async {
    _requireAdminUser();
    final days = switch (planType) {
      'monthly' => 31,
      'yearly' => 366,
      'lifetime' => 0,
      _ => throw const LedgerException('无效的套餐类型'),
    };
    final created = <ActivationCodeItem>[];
    for (var i = 0; i < count.clamp(1, 20); i++) {
      final item = ActivationCodeItem(
        code: _generateActivationCode(),
        planType: planType,
        durationDays: days,
        note: note.trim(),
        usedShopName: '',
        createdAt: DateTime.now(),
      );
      _codes[item.code] = item;
      created.add(item);
    }
    return created;
  }

  @override
  Future<List<ActivationCodeItem>> adminListCodes({int limit = 50}) async {
    _requireAdminUser();
    return _codes.values.take(limit).toList();
  }

  @override
  Future<List<AdminUserItem>> adminSearchUsers({String query = ''}) async {
    _requireAdminUser();
    final q = query.trim().toLowerCase();
    final list = <AdminUserItem>[];
    for (final u in _usersById.values) {
      final own = _bucketsByOwner[u.userId];
      String role = 'user';
      String shopName = '';
      if (own != null) {
        role = 'owner';
        shopName = own.profile.shopName;
      } else {
        for (final b in _bucketsByOwner.values) {
          if (b.staff.any((s) => s.userId == u.userId)) {
            role = 'staff';
            shopName = b.profile.shopName;
            break;
          }
        }
      }
      if (q.isEmpty ||
          u.realName.toLowerCase().contains(q) ||
          u.phone.contains(q) ||
          u.email.toLowerCase().contains(q) ||
          shopName.toLowerCase().contains(q)) {
        list.add(AdminUserItem(
          userId: u.userId,
          realName: u.realName.isEmpty ? '未命名' : u.realName,
          phone: u.phone,
          email: u.email,
          role: role,
          shopName: shopName,
          mustChangePassword: u.mustChangePassword,
          createdAt: u.createdAt,
        ));
      }
    }
    return list;
  }

  @override
  Future<List<PasswordResetRequestItem>> adminListResetRequests() async {
    _requireAdminUser();
    return List<PasswordResetRequestItem>.from(_resetRequests);
  }

  @override
  Future<void> adminResetUserPassword({
    required String targetUserId,
    required String tempPassword,
    String? requestId,
  }) async {
    _requireAdminUser();
    if (tempPassword.length < 6) throw const LedgerException('临时密码长度至少 6 位');
    final u = _usersById[targetUserId];
    if (u == null) throw const LedgerException('目标账号不存在');
    u.password = tempPassword;
    u.mustChangePassword = true;
    if (requestId != null) {
      final idx = _resetRequests.indexWhere((r) => r.id == requestId);
      if (idx >= 0) {
        final r = _resetRequests[idx];
        _resetRequests[idx] = PasswordResetRequestItem(
          id: r.id,
          phone: r.phone,
          realName: r.realName,
          shopName: r.shopName,
          roleHint: r.roleHint,
          status: 'resolved',
          matchedUserId: r.matchedUserId,
          matchedRealName: r.matchedRealName,
          matchedShopName: r.matchedShopName,
          createdAt: r.createdAt,
          resolvedAt: DateTime.now(),
        );
      }
    }
  }

  @override
  Future<void> adminRejectResetRequest(String requestId) async {
    _requireAdminUser();
    final idx = _resetRequests.indexWhere((r) => r.id == requestId);
    if (idx >= 0) {
      final r = _resetRequests[idx];
      _resetRequests[idx] = PasswordResetRequestItem(
        id: r.id,
        phone: r.phone,
        realName: r.realName,
        shopName: r.shopName,
        roleHint: r.roleHint,
        status: 'rejected',
        matchedUserId: r.matchedUserId,
        matchedRealName: r.matchedRealName,
        matchedShopName: r.matchedShopName,
        createdAt: r.createdAt,
        resolvedAt: DateTime.now(),
      );
    }
  }

  @override
  Future<PlatformPublicInfo> adminUpdatePlatformConfig({
    required String supportWechat,
    required String pricingNotice,
  }) async {
    _requireAdminUser();
    _platformInfo = PlatformPublicInfo(
      supportWechat: supportWechat.trim(),
      pricingNotice: pricingNotice.trim(),
    );
    return _platformInfo;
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
    _assertLicensed(ctx.bucket);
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
    _assertLicensed(ctx.bucket);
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
    if (!ctx.isOwner && (memberId == null || memberId.isEmpty)) {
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
