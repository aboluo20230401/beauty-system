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
    required this.createdAt,
    required this.updatedAt,
  });

  final String ownerId;
  final String shopName;
  final DateTime createdAt;
  final DateTime updatedAt;

  factory ShopProfile.fromMap(Map<String, dynamic> map) {
    final now = DateTime.now().toUtc();
    return ShopProfile(
      ownerId: (map['owner_id'] as String?) ?? '',
      shopName: (map['shop_name'] as String? ?? '我的美业门店').trim(),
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
      note: note,
      createdAt: createdAt,
      isReversed: isReversed ?? this.isReversed,
    );
  }

  factory LedgerEntry.fromMap(
    Map<String, dynamic> map, {
    bool isReversed = false,
  }) {
    final memberObj = map['beauty_members'] ?? map['members'];
    String memberName = '';
    String memberPhone = '';
    if (memberObj is Map<String, dynamic>) {
      memberName = (memberObj['name'] as String?) ?? '';
      memberPhone = (memberObj['phone'] as String?) ?? '';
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
      note: (map['note'] as String?) ?? '',
      createdAt: DateTime.parse(map['created_at'] as String),
      isReversed: isReversed,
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
