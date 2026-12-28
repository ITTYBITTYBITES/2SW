import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/ad_service.dart';
import 'package:second_witness/core/billing_service.dart';
import 'package:second_witness/data/operatives.dart';
import 'package:second_witness/data/gear_catalog.dart';
import 'package:second_witness/screens/hub_screen.dart';
import 'package:second_witness/state/app_controller.dart';
import 'package:second_witness/widgets/star_bean_icon.dart';

class _TestController extends AppController {
  _TestController() {
    billingGateway = NoOpBillingGateway();
    adGateway = NoOpAdGateway();
  }
}

void main() {
  testWidgets('StarBeanIcon renders 5-point star path cleanly without overflow',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: StarBeanIcon(size: 32),
        ),
      ),
    );
    expect(find.byType(StarBeanIcon), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('Operative IDs match between OperativesCatalog and hub_screen operativeFlavorLines', () {
    for (final op in OperativesCatalog.seeded.operatives) {
      expect(operativeFlavorLines.containsKey(op.id), isTrue,
          reason: 'Operative ID ${op.id} must exist in hub_screen operativeFlavorLines');
    }
  });

  test('Declassifying a lore entry deducts Star Beans and persists', () async {
    final controller = _TestController();
    controller.testState = controller.state.copyWith(coins: 500);

    final op = OperativesCatalog.seeded.operatives.first;
    final log = op.logEntries.first;

    expect(controller.isLogUnlocked(log.id), isFalse);
    final (success, msg) = await controller.declassifyLog(log.id, log.unlockCostBeans);
    expect(success, isTrue);
    expect(controller.isLogUnlocked(log.id), isTrue);
    expect(controller.state.coins, 500 - log.unlockCostBeans);
  });

  test('Unlocking and equipping gear works correctly', () async {
    final controller = _TestController();
    controller.testState = controller.state.copyWith(coins: 1000);

    final gear = GearCatalog.seeded.items.last;
    expect(controller.isGearUnlocked(gear.id), isFalse);

    final (success, msg) = await controller.unlockAndEquipGear(gear);
    expect(success, isTrue);
    expect(controller.isGearUnlocked(gear.id), isTrue);
    expect(controller.equippedGearIdForSlot(gear.slot), gear.id);
  });
}
