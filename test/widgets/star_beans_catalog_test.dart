import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/data/operatives.dart';
import 'package:second_witness/data/gear_catalog.dart';
import 'package:second_witness/widgets/star_bean_icon.dart';
import 'package:second_witness/widgets/gift_sheet.dart';

void main() {
  testWidgets('StarBeanIcon and Star Beans labels render cleanly without overflow',
      (tester) async {
    // Guarded wide surface: sheets are sized for the 800x900 harness
    // used by the case-mode tests (the Ahem test font overflows
    // sheet rows at phone widths that are fine on-device).
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showGiftSheet(
                context,
                const GiftSheetData(
                  title: 'PACK EARNED',
                  coinsEarned: 300,
                ),
              ),
              child: const Text('SHOW GIFT'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('SHOW GIFT'));
    await tester.pumpAndSettle();

    expect(find.byType(StarBeanIcon), findsWidgets);
    expect(find.textContaining('BEAN DELTA'), findsOneWidget);
    expect(find.textContaining('+300 STAR BEANS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('OperativesCatalog loads seeded entries and supports extension', () {
    final catalog = OperativesCatalog.seeded;
    expect(catalog.operatives, isNotEmpty);
    expect(catalog.operatives.length, greaterThanOrEqualTo(5));

    final first = catalog.operatives.first;
    expect(first.id, 'op_01');
    expect(first.name, 'WITNESS');
    expect(first.logEntries, isNotEmpty);
    expect(first.debriefLines, isNotEmpty);

    final extended = OperativesCatalog.append(catalog, [
      const OperativeProfile(
        id: 'operative_06',
        name: 'TEST_OP',
        callsign: 'TEST_01',
        rarity: 'LEGENDARY',
        bio: 'Test bio',
        logEntries: [],
        debriefLines: ['Test quote'],
        perkTag: 'TEST PERK',
      ),
    ]);
    expect(extended.operatives.length, catalog.operatives.length + 1);
    expect(extended.operatives.last.name, 'TEST_OP');
  });

  test('GearCatalog loads non-empty items across 3 slots including Geometry Violet', () {
    final catalog = GearCatalog.seeded;
    expect(catalog.items, isNotEmpty);

    final optics = catalog.itemsForSlot('optics');
    final rig = catalog.itemsForSlot('rig');
    final fieldTag = catalog.itemsForSlot('fieldTag');

    expect(optics, isNotEmpty);
    expect(rig, isNotEmpty);
    expect(fieldTag, isNotEmpty);

    final geometryVioletItems = catalog.items.where((i) => i.setTag == 'Geometry Violet').toList();
    expect(geometryVioletItems, isNotEmpty);
  });
}
