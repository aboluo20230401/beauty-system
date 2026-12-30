enum LedgerEntryType {
  recharge('recharge', '充值'),
  consume('consume', '消费'),
  voidReversal('void_reversal', '红字冲正');

  const LedgerEntryType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static LedgerEntryType fromDb(String value) {
    return LedgerEntryType.values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw LedgerException('未知交易类型: $value'),
    );
  }
}

enum PaymentChannel {
  wechatQr('wechat_qr', '微信收款码'),
  alipayQr('alipay_qr', '支付宝收款码'),
  cash('cash', '现金'),
  balance('balance', '余额扣款'),
  reversal('reversal', '错账冲正');

  const PaymentChannel(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static List<PaymentChannel> get rechargeChannels => const [
        PaymentChannel.wechatQr,
        PaymentChannel.alipayQr,
        PaymentChannel.cash,
      ];

  static PaymentChannel fromDb(String value) {
    return PaymentChannel.values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw LedgerException('未知支付渠道: $value'),
    );
  }
}

enum WorkspaceStatus {
  owner('owner'),
  staffActive('staff_active'),
  staffPending('staff_pending'),
  staffRemoved('staff_removed'),
  unassigned('unassigned');

  const WorkspaceStatus(this.dbValue);
  final String dbValue;

  static WorkspaceStatus fromDb(String value) {
    return WorkspaceStatus.values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => WorkspaceStatus.unassigned,
    );
  }
}

enum LicenseStatus {
  pendingActivation('pending_activation', '待开通'),
  active('active', '正式授权'),
  expired('expired', '已到期'),
  suspended('suspended', '已停用');

  const LicenseStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static LicenseStatus fromDb(String value) {
    return LicenseStatus.values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => LicenseStatus.pendingActivation,
    );
  }
}

class PlatformPublicInfo {
  const PlatformPublicInfo({
    required this.supportWechat,
    required this.pricingNotice,
  });

  final String supportWechat;
  final String pricingNotice;

  factory PlatformPublicInfo.fromMap(Map<String, dynamic> map) {
    return PlatformPublicInfo(
      supportWechat:
          (map['support_wechat'] as String?) ?? '请联系平台客服开通授权或找回密码',
      pricingNotice: (map['pricing_notice'] as String?) ??
          '美业通正式版支持月卡/年卡/永久授权，联系平台客服微信转账后秒级开通或获取激活码。',
    );
  }
}

class WorkspaceContext {
  const WorkspaceContext({
    required this.status,
    required this.shopOwnerId,
    required this.shopName,
    required this.displayName,
    required this.joinCode,
    required this.staffMaxAmountCents,
    required this.pendingStaffCount,
    this.isPlatformAdmin = false,
    this.mustChangePassword = false,
    this.licenseStatus = LicenseStatus.active,
    this.licensePlan = 'lifetime',
    this.licenseExpiresAt,
    this.supportWechat = '',
    this.pricingNotice = '',
    this.pendingResetCount = 0,
  });

  final WorkspaceStatus status;
  final String shopOwnerId;
  final String shopName;
  final String displayName;
  final String joinCode;
  final int staffMaxAmountCents;
  final int pendingStaffCount;
  final bool isPlatformAdmin;
  final bool mustChangePassword;
  final LicenseStatus licenseStatus;
  final String licensePlan;
  final DateTime? licenseExpiresAt;
  final String supportWechat;
  final String pricingNotice;
  final int pendingResetCount;

  bool get isOwner => status == WorkspaceStatus.owner;
  bool get isStaffActive => status == WorkspaceStatus.staffActive;
  bool get isLicensedActive => licenseStatus == LicenseStatus.active;

  String get licensePlanLabel => switch (licensePlan) {
        'monthly' => '月卡版',
        'yearly' => '年卡版',
        'lifetime' => '永久授权版',
        'custom' => '定制期限版',
        _ => '未开通',
      };

  WorkspaceContext copyWith({
    String? shopName,
    String? joinCode,
    int? staffMaxAmountCents,
    int? pendingStaffCount,
    bool? mustChangePassword,
    LicenseStatus? licenseStatus,
    String? licensePlan,
    DateTime? licenseExpiresAt,
  }) {
    return WorkspaceContext(
      status: status,
      shopOwnerId: shopOwnerId,
      shopName: shopName ?? this.shopName,
      displayName: displayName,
      joinCode: joinCode ?? this.joinCode,
      staffMaxAmountCents: staffMaxAmountCents ?? this.staffMaxAmountCents,
      pendingStaffCount: pendingStaffCount ?? this.pendingStaffCount,
      isPlatformAdmin: isPlatformAdmin,
      mustChangePassword: mustChangePassword ?? this.mustChangePassword,
      licenseStatus: licenseStatus ?? this.licenseStatus,
      licensePlan: licensePlan ?? this.licensePlan,
      licenseExpiresAt: licenseExpiresAt ?? this.licenseExpiresAt,
      supportWechat: supportWechat,
      pricingNotice: pricingNotice,
      pendingResetCount: pendingResetCount,
    );
  }

  factory WorkspaceContext.fromMap(Map<String, dynamic> map) {
    return WorkspaceContext(
      status: WorkspaceStatus.fromDb((map['status'] as String?) ?? 'unassigned'),
      shopOwnerId: (map['shop_owner_id'] as String?) ?? '',
      shopName: (map['shop_name'] as String?) ?? '',
      displayName: (map['display_name'] as String?) ?? '',
      joinCode: (map['join_code'] as String?) ?? '',
      staffMaxAmountCents:
          ((map['staff_max_amount_cents'] as num?) ?? 0).toInt(),
      pendingStaffCount: ((map['pending_staff_count'] as num?) ?? 0).toInt(),
      isPlatformAdmin: (map['is_platform_admin'] as bool?) ?? false,
      mustChangePassword: (map['must_change_password'] as bool?) ?? false,
      licenseStatus: LicenseStatus.fromDb(
        (map['license_status'] as String?) ?? 'pending_activation',
      ),
      licensePlan: (map['license_plan'] as String?) ?? 'unpaid',
      licenseExpiresAt: map['license_expires_at'] != null
          ? DateTime.parse(map['license_expires_at'] as String)
          : null,
      supportWechat: (map['support_wechat'] as String?) ?? '',
      pricingNotice: (map['pricing_notice'] as String?) ?? '',
      pendingResetCount: ((map['pending_reset_count'] as num?) ?? 0).toInt(),
    );
  }
}

enum StaffMemberStatus {
  pending('pending', '待审核'),
  active('active', '在职'),
  removed('removed', '已移除');

  const StaffMemberStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static StaffMemberStatus fromDb(String value) {
    return StaffMemberStatus.values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => StaffMemberStatus.removed,
    );
  }
}

class StaffMember {
  const StaffMember({
    required this.id,
    required this.userId,
    required this.email,
    required this.displayName,
    required this.status,
    required this.createdAt,
    this.phone = '',
    this.approvedAt,
    this.removedAt,
  });

  final String id;
  final String userId;
  final String email;
  final String phone;
  final String displayName;
  final StaffMemberStatus status;
  final DateTime createdAt;
  final DateTime? approvedAt;
  final DateTime? removedAt;

  StaffMember copyWith({
    StaffMemberStatus? status,
    DateTime? approvedAt,
    DateTime? removedAt,
  }) {
    return StaffMember(
      id: id,
      userId: userId,
      email: email,
      phone: phone,
      displayName: displayName,
      status: status ?? this.status,
      createdAt: createdAt,
      approvedAt: approvedAt ?? this.approvedAt,
      removedAt: removedAt ?? this.removedAt,
    );
  }

  factory StaffMember.fromMap(Map<String, dynamic> map) {
    return StaffMember(
      id: map['id'] as String,
      userId: (map['user_id'] as String?) ?? '',
      email: (map['email'] as String?) ?? '',
      phone: (map['phone'] as String?) ?? '',
      displayName: (map['display_name'] as String?) ?? '',
      status: StaffMemberStatus.fromDb((map['status'] as String?) ?? 'removed'),
      createdAt: DateTime.parse(map['created_at'] as String),
      approvedAt: map['approved_at'] != null
          ? DateTime.parse(map['approved_at'] as String)
          : null,
      removedAt: map['removed_at'] != null
          ? DateTime.parse(map['removed_at'] as String)
          : null,
    );
  }
}

class AdminShopItem {
  const AdminShopItem({
    required this.ownerId,
    required this.shopName,
    required this.ownerName,
    required this.ownerPhone,
    required this.ownerEmail,
    required this.licenseStatus,
    required this.licensePlan,
    required this.staffCount,
    required this.memberCount,
    required this.createdAt,
    this.licenseExpiresAt,
  });

  final String ownerId;
  final String shopName;
  final String ownerName;
  final String ownerPhone;
  final String ownerEmail;
  final LicenseStatus licenseStatus;
  final String licensePlan;
  final DateTime? licenseExpiresAt;
  final int staffCount;
  final int memberCount;
  final DateTime createdAt;

  factory AdminShopItem.fromMap(Map<String, dynamic> map) {
    return AdminShopItem(
      ownerId: map['owner_id'] as String,
      shopName: (map['shop_name'] as String?) ?? '',
      ownerName: (map['owner_name'] as String?) ?? '',
      ownerPhone: (map['owner_phone'] as String?) ?? '',
      ownerEmail: (map['owner_email'] as String?) ?? '',
      licenseStatus: LicenseStatus.fromDb(
          (map['license_status'] as String?) ?? 'pending_activation'),
      licensePlan: (map['license_plan'] as String?) ?? 'unpaid',
      licenseExpiresAt: map['license_expires_at'] != null
          ? DateTime.parse(map['license_expires_at'] as String)
          : null,
      staffCount: ((map['staff_count'] as num?) ?? 0).toInt(),
      memberCount: ((map['member_count'] as num?) ?? 0).toInt(),
      createdAt: DateTime.parse(map['created_at'] as String),
    );
  }
}

class AdminUserItem {
  const AdminUserItem({
    required this.userId,
    required this.realName,
    required this.phone,
    required this.email,
    required this.role,
    required this.shopName,
    required this.mustChangePassword,
    required this.createdAt,
  });

  final String userId;
  final String realName;
  final String phone;
  final String email;
  final String role;
  final String shopName;
  final bool mustChangePassword;
  final DateTime createdAt;

  String get roleLabel => switch (role) {
        'owner' => '老板',
        'staff' => '员工',
        _ => '用户',
      };

  factory AdminUserItem.fromMap(Map<String, dynamic> map) {
    return AdminUserItem(
      userId: map['user_id'] as String,
      realName: (map['real_name'] as String?) ?? '',
      phone: (map['phone'] as String?) ?? '',
      email: (map['email'] as String?) ?? '',
      role: (map['role'] as String?) ?? 'user',
      shopName: (map['shop_name'] as String?) ?? '',
      mustChangePassword: (map['must_change_password'] as bool?) ?? false,
      createdAt: DateTime.parse(map['created_at'] as String),
    );
  }
}

class ActivationCodeItem {
  const ActivationCodeItem({
    required this.code,
    required this.planType,
    required this.durationDays,
    required this.note,
    required this.usedShopName,
    required this.createdAt,
    this.usedAt,
  });

  final String code;
  final String planType;
  final int durationDays;
  final String note;
  final String usedShopName;
  final DateTime? usedAt;
  final DateTime createdAt;

  bool get isUsed => usedAt != null;

  String get planLabel => switch (planType) {
        'monthly' => '月卡 (31天)',
        'yearly' => '年卡 (366天)',
        'lifetime' => '永久授权',
        _ => planType,
      };

  factory ActivationCodeItem.fromMap(Map<String, dynamic> map) {
    return ActivationCodeItem(
      code: map['code'] as String,
      planType: (map['plan_type'] as String?) ?? 'yearly',
      durationDays: ((map['duration_days'] as num?) ?? 0).toInt(),
      note: (map['note'] as String?) ?? '',
      usedShopName: (map['used_shop_name'] as String?) ?? '',
      usedAt: map['used_at'] != null
          ? DateTime.parse(map['used_at'] as String)
          : null,
      createdAt: DateTime.parse(map['created_at'] as String),
    );
  }
}

class PasswordResetRequestItem {
  const PasswordResetRequestItem({
    required this.id,
    required this.phone,
    required this.realName,
    required this.shopName,
    required this.roleHint,
    required this.status,
    required this.matchedRealName,
    required this.matchedShopName,
    required this.createdAt,
    this.matchedUserId,
    this.resolvedAt,
  });

  final String id;
  final String phone;
  final String realName;
  final String shopName;
  final String roleHint;
  final String status;
  final String? matchedUserId;
  final String matchedRealName;
  final String matchedShopName;
  final DateTime createdAt;
  final DateTime? resolvedAt;

  bool get isPending => status == 'pending';

  factory PasswordResetRequestItem.fromMap(Map<String, dynamic> map) {
    return PasswordResetRequestItem(
      id: map['id'] as String,
      phone: (map['phone'] as String?) ?? '',
      realName: (map['real_name'] as String?) ?? '',
      shopName: (map['shop_name'] as String?) ?? '',
      roleHint: (map['role_hint'] as String?) ?? 'owner',
      status: (map['status'] as String?) ?? 'pending',
      matchedUserId: map['matched_user_id'] as String?,
      matchedRealName: (map['matched_real_name'] as String?) ?? '',
      matchedShopName: (map['matched_shop_name'] as String?) ?? '',
      createdAt: DateTime.parse(map['created_at'] as String),
      resolvedAt: map['resolved_at'] != null
          ? DateTime.parse(map['resolved_at'] as String)
          : null,
    );
  }
}

class StaffSession {
  const StaffSession({
    required this.userId,
    required this.email,
    required this.isDemo,
  });

  final String userId;
  final String email;
  final bool isDemo;
}

class ShopProfile {
  const ShopProfile({
    required this.ownerId,
    required this.shopName,
    required this.joinCode,
    required this.staffMaxAmountCents,
    required this.createdAt,
    required this.updatedAt,
  });

  final String ownerId;
  final String shopName;
  final String joinCode;
  final int staffMaxAmountCents;
  final DateTime createdAt;
  final DateTime updatedAt;

  factory ShopProfile.fromMap(Map<String, dynamic> map) {
    final now = DateTime.now().toUtc();
    return ShopProfile(
      ownerId: (map['owner_id'] as String?) ?? '',
      shopName: (map['shop_name'] as String? ?? '我的美业门店').trim(),
      joinCode: (map['join_code'] as String?) ?? '',
      staffMaxAmountCents:
          ((map['staff_max_amount_cents'] as num?) ?? 200000).toInt(),
      createdAt: map['created_at'] != null
          ? DateTime.parse(map['created_at'] as String)
          : now,
      updatedAt: map['updated_at'] != null
          ? DateTime.parse(map['updated_at'] as String)
          : now,
    );
  }
}

class Member {
  const Member({
    required this.id,
    required this.name,
    required this.phone,
    required this.balanceCents,
    required this.note,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String phone;
  final int balanceCents;
  final String note;
  final DateTime createdAt;
  final DateTime updatedAt;

  Member copyWith({
    String? name,
    String? phone,
    int? balanceCents,
    String? note,
    DateTime? updatedAt,
  }) {
    return Member(
      id: id,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      balanceCents: balanceCents ?? this.balanceCents,
      note: note ?? this.note,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory Member.fromMap(Map<String, dynamic> map) {
    final now = DateTime.now().toUtc();
    return Member(
      id: map['id'] as String,
      name: (map['name'] as String? ?? '').trim(),
      phone: (map['phone'] as String? ?? '').trim(),
      balanceCents: (map['balance_cents'] as num).toInt(),
      note: (map['note'] as String?) ?? '',
      createdAt: map['created_at'] != null
          ? DateTime.parse(map['created_at'] as String)
          : (map['updated_at'] != null
              ? DateTime.parse(map['updated_at'] as String)
              : now),
      updatedAt: map['updated_at'] != null
          ? DateTime.parse(map['updated_at'] as String)
          : now,
    );
  }
}

class LedgerEntry {
  const LedgerEntry({
    required this.id,
    required this.requestId,
    required this.memberId,
    required this.memberName,
    required this.memberPhone,
    required this.entryType,
    required this.amountCents,
    required this.balanceAfterCents,
    required this.paymentChannel,
    required this.operatorId,
    required this.note,
    required this.createdAt,
    this.operatorName = '',
    this.reversedEntryId,
    this.isReversed = false,
  });

  final String id;
  final String requestId;
  final String memberId;
  final String memberName;
  final String memberPhone;
  final LedgerEntryType entryType;
  final int amountCents;
  final int balanceAfterCents;
  final PaymentChannel paymentChannel;
  final String? reversedEntryId;
  final String operatorId;
  final String operatorName;
  final String note;
  final DateTime createdAt;
  final bool isReversed;

  bool get canReverse =>
      entryType != LedgerEntryType.voidReversal && !isReversed;

  LedgerEntry copyWith({bool? isReversed}) {
    return LedgerEntry(
      id: id,
      requestId: requestId,
      memberId: memberId,
      memberName: memberName,
      memberPhone: memberPhone,
      entryType: entryType,
      amountCents: amountCents,
      balanceAfterCents: balanceAfterCents,
      paymentChannel: paymentChannel,
      reversedEntryId: reversedEntryId,
      operatorId: operatorId,
      operatorName: operatorName,
      note: note,
      createdAt: createdAt,
      isReversed: isReversed ?? this.isReversed,
    );
  }

  factory LedgerEntry.fromMap(
    Map<String, dynamic> map, {
    bool? isReversedOverride,
  }) {
    final memberObj = map['beauty_members'] ?? map['members'];
    String memberName = (map['member_name'] as String?) ?? '';
    String memberPhone = (map['member_phone'] as String?) ?? '';
    if (memberObj is Map<String, dynamic>) {
      if (memberName.isEmpty) {
        memberName = (memberObj['name'] as String?) ?? '';
      }
      if (memberPhone.isEmpty) {
        memberPhone = (memberObj['phone'] as String?) ?? '';
      }
    }
    return LedgerEntry(
      id: map['id'] as String,
      requestId: (map['request_id'] as String?) ?? '',
      memberId: map['member_id'] as String,
      memberName: memberName,
      memberPhone: memberPhone,
      entryType: LedgerEntryType.fromDb(map['entry_type'] as String),
      amountCents: (map['amount_cents'] as num).toInt(),
      balanceAfterCents: (map['balance_after_cents'] as num).toInt(),
      paymentChannel:
          PaymentChannel.fromDb(map['payment_channel'] as String),
      reversedEntryId: map['reversed_entry_id'] as String?,
      operatorId: (map['operator_id'] as String?) ?? '',
      operatorName: (map['operator_name'] as String?) ?? '',
      note: (map['note'] as String?) ?? '',
      createdAt: DateTime.parse(map['created_at'] as String),
      isReversed:
          isReversedOverride ?? ((map['is_reversed'] as bool?) ?? false),
    );
  }
}

class TransactionReceipt {
  const TransactionReceipt({
    required this.duplicated,
    required this.entryId,
    required this.memberId,
    required this.memberName,
    required this.memberPhone,
    required this.entryType,
    required this.paymentChannel,
    required this.amountCents,
    required this.balanceAfterCents,
    required this.createdAt,
    required this.note,
    this.operatorName = '',
  });

  final bool duplicated;
  final String entryId;
  final String memberId;
  final String memberName;
  final String memberPhone;
  final LedgerEntryType entryType;
  final PaymentChannel paymentChannel;
  final int amountCents;
  final int balanceAfterCents;
  final DateTime createdAt;
  final String note;
  final String operatorName;
}

class DailySummary {
  const DailySummary({
    required this.rechargeTotalCents,
    required this.consumeTotalCents,
    required this.reversalNetCents,
    required this.entryCount,
  });

  final int rechargeTotalCents;
  final int consumeTotalCents;
  final int reversalNetCents;
  final int entryCount;

  static DailySummary fromEntries(List<LedgerEntry> entries) {
    var recharge = 0;
    var consume = 0;
    var reversalNet = 0;
    for (final e in entries) {
      switch (e.entryType) {
        case LedgerEntryType.recharge:
          if (!e.isReversed) recharge += e.amountCents;
        case LedgerEntryType.consume:
          if (!e.isReversed) consume += e.amountCents.abs();
        case LedgerEntryType.voidReversal:
          reversalNet += e.amountCents;
      }
    }
    return DailySummary(
      rechargeTotalCents: recharge,
      consumeTotalCents: consume,
      reversalNetCents: reversalNet,
      entryCount: entries.length,
    );
  }
}

class LedgerException implements Exception {
  const LedgerException(this.message);
  final String message;

  @override
  String toString() => message;
}

class StaffRemovedException extends LedgerException {
  const StaffRemovedException([
    super.message = '您的员工权限已被门店移除或未激活，已自动退出登录',
  ]);
}
