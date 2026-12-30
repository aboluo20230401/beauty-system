import 'package:beauty_ledger/core/csv_exporter.dart';
import 'package:beauty_ledger/data/ledger_repository.dart';
import 'package:beauty_ledger/data/models/ledger_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Ledger business invariants & end-to-end flow', () {
    late InMemoryLedgerRepository repo;

    setUp(() async {
      repo = InMemoryLedgerRepository(seedDemoData: false);
      await repo.signIn(email: 'boss@shop.com', password: 'secret');
    });

    test('full lifecycle: create -> recharge -> last4 search -> consume -> idempotency -> reversal -> zero-out -> CSV', () async {
      // 1. 新建会员（自动 trim 去空格）
      final member = await repo.createMember(
        name: '  陈先生 ',
        phone: ' 13812345678 ',
        note: '老客',
      );
      expect(member.name, '陈先生');
      expect(member.phone, '13812345678');
      expect(member.balanceCents, 0);

      // 重复手机号建档被拦截
      expect(
        () => repo.createMember(name: '重名', phone: '13812345678'),
        throwsA(isA<LedgerException>()),
      );

      // 2. 微信收款码充值 100 元
      final rechargeReceipt = await repo.recordTransaction(
        requestId: 'req-recharge-1',
        member: member,
        entryType: LedgerEntryType.recharge,
        amountCents: 10000,
        paymentChannel: PaymentChannel.wechatQr,
        note: '微信码实收',
      );
      expect(rechargeReceipt.duplicated, isFalse);
      expect(rechargeReceipt.balanceAfterCents, 10000);

      // 3. 同一 request_id 幂等重试：不重复加款
      final dupReceipt = await repo.recordTransaction(
        requestId: 'req-recharge-1',
        member: member,
        entryType: LedgerEntryType.recharge,
        amountCents: 10000,
        paymentChannel: PaymentChannel.wechatQr,
      );
      expect(dupReceipt.duplicated, isTrue);
      expect(dupReceipt.balanceAfterCents, 10000);

      // 4. 尾号 5678 检索并消费扣款 35 元
      final found = await repo.searchMembers('5678');
      expect(found.length, 1);
      expect(found.first.balanceCents, 10000);

      final consumeReceipt = await repo.recordTransaction(
        requestId: 'req-consume-1',
        member: found.first,
        entryType: LedgerEntryType.consume,
        amountCents: 3500,
        paymentChannel: PaymentChannel.balance,
        note: '洗剪吹',
      );
      expect(consumeReceipt.amountCents, -3500);
      expect(consumeReceipt.balanceAfterCents, 6500);

      // 5. 余额不足拦截
      expect(
        () => repo.recordTransaction(
          requestId: 'req-overdraft',
          member: found.first,
          entryType: LedgerEntryType.consume,
          amountCents: 7000,
          paymentChannel: PaymentChannel.balance,
        ),
        throwsA(isA<LedgerException>()),
      );

      // 6. 误扣 35 元 -> 红字冲正恢复到 100 元
      final entriesBefore = await repo.listLedgerEntries(memberId: member.id);
      final consumeEntry = entriesBefore
          .firstWhere((e) => e.entryType == LedgerEntryType.consume);
      final reversalReceipt = await repo.reverseLedgerEntry(
        requestId: 'req-reverse-1',
        targetEntry: consumeEntry,
        note: '输错人冲正',
      );
      expect(reversalReceipt.amountCents, 3500);
      expect(reversalReceipt.balanceAfterCents, 10000);

      // 7. 同一流水禁止二次冲正
      expect(
        () => repo.reverseLedgerEntry(
          requestId: 'req-reverse-2',
          targetEntry: consumeEntry,
        ),
        throwsA(isA<LedgerException>()),
      );

      // 8. 改资料不影响余额
      final updated = await repo.updateMemberProfile(
        memberId: member.id,
        name: '陈大卫',
        phone: '13812345678',
        note: '已改名',
      );
      expect(updated.balanceCents, 10000);
      expect(updated.name, '陈大卫');

      // 9. 退卡清零
      final zeroOut = await repo.recordTransaction(
        requestId: 'req-zero-out',
        member: updated,
        entryType: LedgerEntryType.consume,
        amountCents: 10000,
        paymentChannel: PaymentChannel.balance,
        note: '退卡清零',
      );
      expect(zeroOut.balanceAfterCents, 0);

      // 10. CSV 导出带 UTF-8 BOM 且字段完整
      final allMembers = await repo.listAllMembers();
      final allEntries = await repo.listAllLedgerEntries();
      final membersCsv = CsvExporter.buildMembersCsv(allMembers);
      final ledgerCsv = CsvExporter.buildLedgerCsv(allEntries);
      expect(membersCsv.startsWith(CsvExporter.utf8Bom), isTrue);
      expect(ledgerCsv.startsWith(CsvExporter.utf8Bom), isTrue);
      expect(membersCsv, contains('陈大卫'));
      expect(ledgerCsv, contains('退卡清零'));
      expect(ledgerCsv, contains('红字冲正'));
    });

    test('prevents reversing a recharge when balance would drop below zero', () async {
      final m = await repo.createMember(name: '赵女士', phone: '13900001111');
      await repo.recordTransaction(
        requestId: 'r1',
        member: m,
        entryType: LedgerEntryType.recharge,
        amountCents: 10000,
        paymentChannel: PaymentChannel.alipayQr,
      );
      await repo.recordTransaction(
        requestId: 'c1',
        member: m,
        entryType: LedgerEntryType.consume,
        amountCents: 4000,
        paymentChannel: PaymentChannel.balance,
      );
      final entries = await repo.listLedgerEntries(memberId: m.id);
      final rechargeEntry =
          entries.firstWhere((e) => e.entryType == LedgerEntryType.recharge);

      expect(
        () => repo.reverseLedgerEntry(
          requestId: 'rev-bad',
          targetEntry: rechargeEntry,
        ),
        throwsA(isA<LedgerException>()),
      );
    });

    test('multi-owner strict isolation: two bosses cannot see or mutate each other and may share member phone numbers', () async {
      final multiRepo = InMemoryLedgerRepository(seedDemoData: false);

      // 老板 A 注册并建档充值
      await multiRepo.signUp(
        email: 'bossA@shop.com',
        password: 'password123',
        shopName: 'A 门店',
      );
      expect((await multiRepo.getOrCreateShopProfile()).shopName, 'A 门店');
      final memberA = await multiRepo.createMember(
        name: '同号顾客-A',
        phone: '13800009999',
      );
      await multiRepo.recordTransaction(
        requestId: 'req-a-1',
        member: memberA,
        entryType: LedgerEntryType.recharge,
        amountCents: 20000,
        paymentChannel: PaymentChannel.wechatQr,
      );
      final entriesA = await multiRepo.listAllLedgerEntries();
      expect(entriesA.length, 1);

      // 切换到老板 B 注册
      await multiRepo.signOut();
      await multiRepo.signUp(
        email: 'bossB@shop.com',
        password: 'password123',
        shopName: 'B 门店',
      );
      expect((await multiRepo.getOrCreateShopProfile()).shopName, 'B 门店');

      // 老板 B 看不到老板 A 的任何会员与流水
      expect(await multiRepo.listAllMembers(), isEmpty);
      expect(await multiRepo.listAllLedgerEntries(), isEmpty);

      // 老板 B 可以建档相同手机号顾客且余额独立为 0
      final memberB = await multiRepo.createMember(
        name: '同号顾客-B',
        phone: '13800009999',
      );
      expect(memberB.balanceCents, 0);

      // 老板 B 尝试对老板 A 的会员记账或冲正必须被拦截
      expect(
        () => multiRepo.recordTransaction(
          requestId: 'req-cross-attack',
          member: memberA,
          entryType: LedgerEntryType.consume,
          amountCents: 1000,
          paymentChannel: PaymentChannel.balance,
        ),
        throwsA(isA<LedgerException>()),
      );
      expect(
        () => multiRepo.reverseLedgerEntry(
          requestId: 'req-cross-rev',
          targetEntry: entriesA.first,
        ),
        throwsA(isA<LedgerException>()),
      );
    });
  });
}
