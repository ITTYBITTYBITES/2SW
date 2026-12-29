import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/ad_service.dart';
import 'package:second_witness/core/run_engine.dart';
import 'package:second_witness/screens/run_modals.dart';
import 'package:second_witness/state/app_controller.dart';
import 'package:second_witness/widgets/gift_sheet.dart';

class _FakeAdGateway extends NoOpAdGateway {
  @override
  Future<bool> showRewarded(RewardedSurface surface) async => true;
}

/// Double-XP always lands a punchcard completion (+200 coins).
class _FakeController extends AppController {
  _FakeController() {
    adGateway = _FakeAdGateway();
  }

  @override
  Future<int> applyDoubleXp(int runXpEarned) async => 200;
}

const _result = RunResult(
  maxDepth: 12,
  correct: 10,
  shown: 12,
  bestStreak: 8,
  distance: 120,
  xpEarned: 300,
  zeroBlink: false,
  caseCleared: false,
  attributeOutcomes: {},
);

void main() {
  testWidgets(
      'debrief double XP surfaces punchcard bonus, then gift sheet shows Star Beans',
      (tester) async {
    // Guarded wide surface (see star_beans_catalog_test): the gift
    // sheet overflows narrow surfaces under the Ahem test font.
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
    });
    final controller = _FakeController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                await showDebrief(
                  context,
                  controller: controller,
                  result: _result,
                  runMultiplier: 1,
                  isCaseRun: false,
                  callout: 'Fastest split: 0.4s',
                );
                if (!context.mounted) return;
                await showGiftSheet(
                  context,
                  const GiftSheetData(title: 'PACK EARNED', coinsEarned: 200),
                );
              },
              child: const Text('FINISH RUN'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('FINISH RUN'));
    await tester.pumpAndSettle();
    expect(find.text('DEBRIEF — RUN COMPLETE'), findsOneWidget);

    await tester.tap(find.text('WATCH TO DOUBLE XP'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Punchcard complete — +200 star beans!'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text('+200 Star Beans'), findsOneWidget);
  });
}
