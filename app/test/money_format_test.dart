import 'package:beauty_ledger/core/money_format.dart';
import 'package:beauty_ledger/core/phone_mask.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MoneyFormat integer-cent conversion', () {
    test('parses integer and decimal yuan strings accurately without float drift', () {
      expect(MoneyFormat.parsePositiveYuanToCents('100'), 10000);
      expect(MoneyFormat.parsePositiveYuanToCents('0.01'), 1);
      expect(MoneyFormat.parsePositiveYuanToCents('0.1'), 10);
      expect(MoneyFormat.parsePositiveYuanToCents('19.99'), 1999);
      expect(MoneyFormat.parsePositiveYuanToCents('0.29'), 29);
      expect(MoneyFormat.parsePositiveYuanToCents('¥ 1,234.50'), 123450);
    });

    test('rejects zero, negative, malformed, or >2 decimal inputs', () {
      expect(MoneyFormat.parsePositiveYuanToCents(''), isNull);
      expect(MoneyFormat.parsePositiveYuanToCents('0'), isNull);
      expect(MoneyFormat.parsePositiveYuanToCents('0.00'), isNull);
      expect(MoneyFormat.parsePositiveYuanToCents('-35'), isNull);
      expect(MoneyFormat.parsePositiveYuanToCents('12.345'), isNull);
      expect(MoneyFormat.parsePositiveYuanToCents('abc'), isNull);
    });

    test('formats signed and unsigned amounts properly', () {
      expect(MoneyFormat.formatCents(10000), '¥100.00');
      expect(MoneyFormat.formatCents(10000, signed: true), '+¥100.00');
      expect(MoneyFormat.formatCents(-3500, signed: true), '-¥35.00');
      expect(MoneyFormat.formatPlain(-3500), '-35.00');
      expect(MoneyFormat.formatPlain(5), '0.05');
    });
  });

  group('PhoneMask', () {
    test('masks 11-digit mobile numbers and extracts last 4 digits', () {
      expect(PhoneMask.mask('13800138826'), '138****8826');
      expect(PhoneMask.last4('13800138826'), '8826');
      expect(PhoneMask.isValid('13800138826'), isTrue);
      expect(PhoneMask.isValid('8826'), isTrue);
      expect(PhoneMask.isValid('123'), isFalse);
    });
  });
}
