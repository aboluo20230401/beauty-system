import 'dart:math';

class AppConfig {
  const AppConfig._();

  static const String supabaseUrl = String.fromEnvironment('SUPABASE_URL');

  static const String _publishableKey =
      String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  static const String _legacyAnonKey =
      String.fromEnvironment('SUPABASE_ANON_KEY');

  static String get supabasePublishableKey =>
      _publishableKey.isNotEmpty ? _publishableKey : _legacyAnonKey;

  static const String appName = '美业通';
  static const String appVersion = '2.0';

  static const String shopName = String.fromEnvironment(
    'SHOP_NAME',
    defaultValue: appName,
  );

  static const bool demoModeDefault = bool.fromEnvironment(
    'DEMO_MODE',
    defaultValue: false,
  );

  static bool get hasSupabaseConfig =>
      supabaseUrl.trim().isNotEmpty && supabasePublishableKey.trim().isNotEmpty;

  /// 快捷充值金额（元）
  static const List<int> quickRechargeYuan = [200, 300, 500, 1000];

  /// 快捷消费金额（元）
  static const List<int> quickConsumeYuan = [28, 38, 58, 88, 128];

  /// 单笔防误输提醒阈值（分）：超过 5,000 元时在确认抽屉高亮警示
  static const int highAmountWarningCents = 500000;

  static const String phoneEmailSuffix = '@phone.meiyetong.local';

  /// 校验中国大陆 11 位手机号
  static bool isChinaMobile(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[\s\-]'), '');
    return RegExp(r'^1[3-9]\d{9}$').hasMatch(cleaned);
  }

  /// 将登录输入（11 位手机号或兼容旧邮箱）规范转换为 Supabase Auth 内部邮箱标识
  static String accountToAuthEmail(String raw) {
    final trimmed = raw.trim().toLowerCase();
    if (trimmed.contains('@')) return trimmed;
    final digits = trimmed.replaceAll(RegExp(r'[\s\-]'), '');
    return '$digits$phoneEmailSuffix';
  }

  /// 将内部伪邮箱还原为友好展示的手机号（真实邮箱原样展示）
  static String formatAccountDisplay(String email, {String phone = ''}) {
    if (phone.trim().isNotEmpty) return phone.trim();
    final lower = email.trim().toLowerCase();
    if (lower.endsWith(phoneEmailSuffix)) {
      return lower.substring(0, lower.length - phoneEmailSuffix.length);
    }
    return email.trim();
  }

  /// 生成 8 位防混淆随机临时密码（不含 0/O/1/I/L）
  static String generateTempPassword() {
    const chars = '23456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz';
    final rng = Random.secure();
    return List.generate(8, (_) => chars[rng.nextInt(chars.length)]).join();
  }
}
