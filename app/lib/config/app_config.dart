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
  static const String appVersion = '1.1';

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
}
