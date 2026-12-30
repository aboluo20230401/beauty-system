class PhoneMask {
  const PhoneMask._();

  /// 手机号脱敏显示：
  /// - 11 位标准手机号 -> 138****1234
  /// - 7~10 位号码 -> 前2位 + **** + 后4位
  /// - 4~6 位短号 -> 原样或仅保留后4位
  static String mask(String rawPhone) {
    final phone = rawPhone.trim();
    if (phone.length == 11) {
      return '${phone.substring(0, 3)}****${phone.substring(7)}';
    }
    if (phone.length >= 7) {
      return '${phone.substring(0, 2)}****${phone.substring(phone.length - 4)}';
    }
    return phone;
  }

  static String last4(String rawPhone) {
    final phone = rawPhone.trim();
    if (phone.length <= 4) return phone;
    return phone.substring(phone.length - 4);
  }

  static bool isValid(String rawPhone) {
    final phone = rawPhone.trim();
    if (phone.length < 4 || phone.length > 20) return false;
    return RegExp(r'^[0-9+\-\s]+$').hasMatch(phone);
  }
}
