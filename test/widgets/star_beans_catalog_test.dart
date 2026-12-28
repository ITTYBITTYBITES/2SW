import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/data/operatives.dart';
import 'package:second_witness/data/gear_catalog.dart';
import 'package:second_witness/widgets/star_bean_icon.dart';
import 'package:second_witness/widgets/gift_sheet.dart';

void main() {
  testWidgets('StarBeanIcon and Star Beans labels render cleanly without overflow',
      (tester) async {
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
