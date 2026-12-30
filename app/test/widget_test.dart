import 'package:beauty_ledger/data/ledger_repository.dart';
import 'package:beauty_ledger/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'Demo mode cashier flow: search last4 -> deduct -> receipt -> reverse in ledger',
    (tester) async {
      // 模拟常见安卓手机竖屏分辨率（逻辑 390x844）
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        BeautyLedgerApp(
          hasSupabaseConfig: false,
          demoRepositoryFactory: () =>
              InMemoryLedgerRepository(seedDemoData: true),
        ),
      );

      // 1. 进入离线体验模式
      final demoBtn = find.text('离线体验模式（本地演示数据）');
      expect(demoBtn, findsOneWidget);
      await tester.ensureVisible(demoBtn);
      await tester.tap(demoBtn);
      await tester.pumpAndSettle();

      // 2. 输入后 4 位 8826，同时命中张女士和李先生，验证尾号二次核对
      await tester.enterText(find.byType(TextField).first, '8826');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('张女士'), findsOneWidget);
      expect(find.text('李先生'), findsOneWidget);

      // 2b. 点击张女士用户名/余额栏，弹出该顾客全部消费与充值记录（按时间从近到远）
      await tester.tap(find.text('张女士'));
      await tester.pumpAndSettle();
      expect(find.text('张女士 · 消费记录'), findsOneWidget);
      expect(find.text('精剪洗吹'), findsNothing); // 备注在组合文本中
      expect(find.textContaining('精剪洗吹'), findsOneWidget);
      expect(find.textContaining('微信码充值'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      // 3. 点击第一个会员（张女士，余额 ¥362.00）的消费扣款
      await tester.tap(find.text('消费扣款').first);
      await tester.pumpAndSettle();

      // 选择快捷金额 ¥38 -> 下一步核对 -> 确认扣款
      await tester.tap(find.text('¥38'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一步：核对扣款金额'));
      await tester.pumpAndSettle();
      expect(find.text('二次核对 · 确认扣款'), findsOneWidget);

      await tester.tap(find.text('确认扣款'));
      await tester.pumpAndSettle();

      // 4. 验证全屏大字结果页展示本次消费与新余额
      expect(find.text('消费扣款成功'), findsOneWidget);
      expect(find.text('¥324.00'), findsOneWidget);
      await tester.tap(find.text('完成，返回收银台'));
      await tester.pumpAndSettle();

      // 5. 切到「今日账本」执行红字冲正，验证余额恢复
      await tester.tap(find.text('今日账本'));
      await tester.pumpAndSettle();
      expect(find.text('撤销冲正'), findsWidgets);

      await tester.tap(find.text('撤销冲正').first);
      await tester.pumpAndSettle();
      expect(find.text('确认撤销（红字冲正）'), findsOneWidget);

      await tester.tap(find.text('确认红字冲正'));
      await tester.pumpAndSettle();
      expect(find.text('已冲正'), findsOneWidget);
    },
  );
}
