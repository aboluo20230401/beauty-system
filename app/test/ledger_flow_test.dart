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

    test('staff lifecycle & anti-abuse: invite -> pending -> approve -> masked search -> limit guard -> owner-only guard -> instant removal', () async {
      final shopRepo = InMemoryLedgerRepository(seedDemoData: false);

      // 1. 老板开店建档，拿到 6 位邀请码（默认限额 ¥2,000）
      await shopRepo.signUp(
        email: 'owner@salon.com',
        password: 'password123',
        shopName: '星辰造型',
      );
      final ownerCtx = await shopRepo.getWorkspaceStatus();
      expect(ownerCtx.isOwner, isTrue);
      expect(ownerCtx.joinCode.length, 6);
      expect(ownerCtx.staffMaxAmountCents, 200000);

      final customer = await shopRepo.createMember(
        name: '林小姐',
        phone: '13888885678',
      );

      // 2. 员工凭 6 位邀请码申请加入 -> 进入 pending（不可查卡/不可记账）
      await shopRepo.signOut();
      await shopRepo.signUpAsStaff(
        email: 'xiao_zhang@salon.com',
        password: 'password123',
        joinCode: ownerCtx.joinCode,
        displayName: '小张',
      );
      final pendingCtx = await shopRepo.getWorkspaceStatus();
      expect(pendingCtx.status, WorkspaceStatus.staffPending);
      expect(
        () => shopRepo.searchMembers('5678'),
        throwsA(isA<StaffRemovedException>()),
      );

      // 3. 老板审批通过员工申请
      await shopRepo.signOut();
      await shopRepo.signIn(email: 'owner@salon.com', password: 'password123');
      final staffList = await shopRepo.listStaff();
      expect(staffList.length, 1);
      expect(staffList.first.status, StaffMemberStatus.pending);
      await shopRepo.approveStaff(staffList.first.id);

      // 4. 员工登录后验证防作恶红线
      await shopRepo.signOut();
      await shopRepo.signIn(
          email: 'xiao_zhang@salon.com', password: 'password123');
      final staffCtx = await shopRepo.getWorkspaceStatus();
      expect(staffCtx.isStaffActive, isTrue);
      expect(staffCtx.joinCode, isEmpty); // 员工不可见邀请码

      // 4a. 防偷客源：空搜索和1字符搜索返回空；尾号搜索仅返回脱敏手机号
      expect(await shopRepo.searchMembers(''), isEmpty);
      expect(await shopRepo.searchMembers('8'), isEmpty);
      final staffFound = await shopRepo.searchMembers('5678');
      expect(staffFound.length, 1);
      expect(staffFound.first.phone, '138****5678');

      // 4b. 员工禁止导出全量会员/流水、禁止改资料
      expect(() => shopRepo.listAllMembers(), throwsA(isA<LedgerException>()));
      expect(() => shopRepo.listAllLedgerEntries(),
          throwsA(isA<LedgerException>()));
      expect(
        () => shopRepo.updateMemberProfile(
          memberId: customer.id,
          name: '恶意改名',
          phone: '13888885678',
        ),
        throwsA(isA<LedgerException>()),
      );

      // 4c. 单笔金额上限护栏：超过 ¥2,000 被拦截，限额内正常充值
      expect(
        () => shopRepo.recordTransaction(
          requestId: 'staff-over-limit',
          member: staffFound.first,
          entryType: LedgerEntryType.recharge,
          amountCents: 200100,
          paymentChannel: PaymentChannel.wechatQr,
        ),
        throwsA(isA<LedgerException>()),
      );
      final staffRecharge = await shopRepo.recordTransaction(
        requestId: 'staff-ok-1',
        member: staffFound.first,
        entryType: LedgerEntryType.recharge,
        amountCents: 50000,
        paymentChannel: PaymentChannel.wechatQr,
        note: '小张收银',
      );
      expect(staffRecharge.operatorName, '小张');
      expect(staffRecharge.balanceAfterCents, 50000);

      // 4d. 员工禁止红字冲正；但按 memberId 查看指定顾客明细时，可看该顾客全部历史记录（含老板经手）且手机号脱敏
      final staffLogs = await shopRepo.listLedgerEntries();
      expect(staffLogs.length, 1);
      final customerHistoryForStaff =
          await shopRepo.listLedgerEntries(memberId: customer.id);
      expect(customerHistoryForStaff.length, 1);
      expect(customerHistoryForStaff.first.memberPhone, '138****5678');
      expect(
        () => shopRepo.reverseLedgerEntry(
          requestId: 'staff-rev-attack',
          targetEntry: staffLogs.first,
        ),
        throwsA(isA<LedgerException>()),
      );

      // 5. 老板点击离职移除员工并刷新邀请码
      await shopRepo.signOut();
      await shopRepo.signIn(email: 'owner@salon.com', password: 'password123');
      await shopRepo.removeStaff(staffList.first.id);
      final rotated = await shopRepo.rotateJoinCode();
      expect(rotated.joinCode, isNot(ownerCtx.joinCode));

      // 老板历史流水仍完整保留操作人「小张」审计记录
      final ownerLogs = await shopRepo.listLedgerEntries();
      expect(ownerLogs.length, 1);
      expect(ownerLogs.first.operatorName, '小张');

      // 6. 离职员工秒级失效，且无法用新旧邀请码重入
      await shopRepo.signOut();
      await shopRepo.signIn(
          email: 'xiao_zhang@salon.com', password: 'password123');
      expect((await shopRepo.getWorkspaceStatus()).status,
          WorkspaceStatus.staffRemoved);
      expect(
        () => shopRepo.searchMembers('5678'),
        throwsA(isA<StaffRemovedException>()),
      );
      expect(
        () => shopRepo.requestJoinShop(
          joinCode: rotated.joinCode,
          displayName: '小张',
        ),
        throwsA(isA<LedgerException>()),
      );
    });

    test('v2.0 commercial SaaS: phone auth, unpaid activation gate, activation code redemption, tiered password reset & mandatory password change', () async {
      final saasRepo = InMemoryLedgerRepository(
        seedDemoData: false,
        requireLicenseOnSignUp: true,
      );

      // 1. 平台超管账号初始化
      await saasRepo.signUp(
        email: 'admin@platform.com',
        password: 'adminpassword',
        shopName: '平台总控',
        realName: '平台超管',
      );
      saasRepo.promoteToPlatformAdmin('admin@platform.com');
      final codes = await saasRepo.adminGenerateCodes(
        planType: 'yearly',
        count: 1,
        note: '给张老板的年卡',
      );
      expect(codes.length, 1);
      final activationCode = codes.first.code;
      expect(activationCode.startsWith('MYT-'), isTrue);

      // 2. 新老板用「真实姓名 + 11位手机号 + 密码」注册开店 -> 默认未开通拦截写操作
      await saasRepo.signOut();
      await saasRepo.signUp(
        email: '13811112222',
        phone: '13811112222',
        realName: '张大老板',
        password: 'oldpassword',
        shopName: '张记美发',
      );
      final unpaidWs = await saasRepo.getWorkspaceStatus();
      expect(unpaidWs.licenseStatus, LicenseStatus.pendingActivation);
      expect(
        () => saasRepo.createMember(name: '测试客', phone: '13900001234'),
        throwsA(isA<LedgerException>()),
      );

      // 3. 老板兑换激活码 -> 立即解锁正式授权，可正常建档
      await saasRepo.redeemActivationCode(activationCode);
      final paidWs = await saasRepo.getWorkspaceStatus();
      expect(paidWs.licenseStatus, LicenseStatus.active);
      expect(paidWs.licensePlan, 'yearly');
      final m = await saasRepo.createMember(name: '王女士', phone: '13900001234');
      expect(m.name, '王女士');

      // 重复兑换同一激活码被拦截
      expect(
        () => saasRepo.redeemActivationCode(activationCode),
        throwsA(isA<LedgerException>()),
      );

      // 4. 员工用手机号加入 -> 老板审批 -> 老板重置员工密码 -> 员工用临时密码登录并被要求强制改密
      await saasRepo.signOut();
      await saasRepo.signUpAsStaff(
        email: '13733334444',
        phone: '13733334444',
        password: 'staffoldpwd',
        joinCode: paidWs.joinCode,
        displayName: '小李',
      );
      await saasRepo.signOut();
      await saasRepo.signIn(email: '13811112222', password: 'oldpassword');
      final staff = (await saasRepo.listStaff()).first;
      await saasRepo.approveStaff(staff.id);
      await saasRepo.ownerResetStaffPassword(
        staffId: staff.id,
        tempPassword: 'TempStaff88',
      );

      await saasRepo.signOut();
      await saasRepo.signIn(email: '13733334444', password: 'TempStaff88');
      expect((await saasRepo.getWorkspaceStatus()).mustChangePassword, isTrue);
      await saasRepo.changeOwnPassword('StaffNewPwd99');
      expect((await saasRepo.getWorkspaceStatus()).mustChangePassword, isFalse);

      // 5. 老板忘记密码 -> 提交工单 -> 平台超管在后台一键重置老板密码 -> 老板用临时密码登录强制改密
      await saasRepo.signOut();
      await saasRepo.submitPasswordResetRequest(
        phone: '13811112222',
        realName: '张大老板',
        shopName: '张记美发',
        roleHint: 'owner',
      );
      await saasRepo.signIn(
        email: 'admin@platform.com',
        password: 'adminpassword',
      );
      final reqs = await saasRepo.adminListResetRequests();
      expect(reqs.length, 1);
      expect(reqs.first.matchedUserId, isNotNull);
      await saasRepo.adminResetUserPassword(
        targetUserId: reqs.first.matchedUserId!,
        tempPassword: 'TempBoss66',
        requestId: reqs.first.id,
      );

      await saasRepo.signOut();
      await saasRepo.signIn(email: '13811112222', password: 'TempBoss66');
      expect((await saasRepo.getWorkspaceStatus()).mustChangePassword, isTrue);
      await saasRepo.changeOwnPassword('BossNewPwd99');
      expect((await saasRepo.getWorkspaceStatus()).mustChangePassword, isFalse);
    });
  });
}
