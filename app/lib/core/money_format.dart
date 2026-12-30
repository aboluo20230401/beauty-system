/// 金额工具：严格以整型「分」计算与解析，禁止浮点乘法带来精度漂移。
class MoneyFormat {
  const MoneyFormat._();

  /// 最大单笔允许输入金额：999,999.99 元（99,999,999 分）
  static const int maxSingleAmountCents = 99999999;

  /// 将用户输入的「元」字符串精确转换为正整数「分」。
  /// 返回 null 表示格式非法、<= 0 或超过两位小数。
  static int? parsePositiveYuanToCents(String raw) {
    final cleaned = raw
        .trim()
        .replaceAll('¥', '')
        .replaceAll('￥', '')
        .replaceAll(',', '')
        .replaceAll(' ', '');
    if (cleaned.isEmpty) return null;

    final match = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(cleaned);
    if (match == null) return null;

    final yuanPart = int.tryParse(match.group(1)!);
    if (yuanPart == null) return null;

    final fracStr = match.group(2) ?? '';
    final centsPart = fracStr.isEmpty
        ? 0
        : fracStr.length == 1
            ? int.parse(fracStr) * 10
            : int.parse(fracStr);

    if (yuanPart > maxSingleAmountCents ~/ 100) return null;
    final totalCents = yuanPart * 100 + centsPart;
    if (totalCents <= 0 || totalCents > maxSingleAmountCents) return null;
    return totalCents;
  }

  /// 将整型「分」格式化为展示金额，例如：¥100.00 / +¥100.00 / -¥35.00
  static String formatCents(
    int cents, {
    bool withSymbol = true,
    bool signed = false,
  }) {
    final isNeg = cents < 0;
    final absVal = cents.abs();
    final yuan = absVal ~/ 100;
    final rem = (absVal % 100).toString().padLeft(2, '0');
    final numberText = '$yuan.$rem';

    final signPrefix = isNeg
        ? '-'
        : (signed && cents > 0)
            ? '+'
            : '';
    final symbol = withSymbol ? '¥' : '';
    return '$signPrefix$symbol$numberText';
  }

  /// 纯数字元格式（供 CSV 导出和输入框回填），例如 100.00 或 -35.00
  static String formatPlain(int cents) =>
      formatCents(cents, withSymbol: false, signed: false);
}
