// Phase 2 (Hub clarity & mode framing) — non-core UI only.
//
// Covers: the renamed standard chip (FIELD, never STD), the ONE-line
// plain-language readout under the selector, family emphasis
// (observation path brightest; specialist drills and the daily
// wrapper set back a step), and the player-facing Star Bean copy in
// the shared Reward Briefcase plus the mode framing shown in the
// debrief before the next-action CTA.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/ad_service.dart';
import 'package:second_witness/core/leaderboard_service.dart';
import 'package:second_witness/core/run_engine.dart';
import 'package:second_witness/data/case_mode.dart';
import 'package:second_witness/screens/hub_screen.dart';
import 'package:second_witness/screens/run_modals.dart';
import 'package:second_witness/state/app_controller.dart';
import 'package:second_witness/theme/app_theme.dart';
import 'package:second_witness/widgets/gift_sheet.dart';

AppController _testController() => AppController()
  ..adGateway = NoOpAdGateway()
  ..leaderboardGateway = NoOpLeaderboardGateway();

const RunResult _result = RunResult(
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

Future<void> _pumpSelector(WidgetTester tester, CaseMode value) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: 360,
            child: CaseModeSelector(value: value, onChanged: (_) {}),
          ),
        ),
      ),
    ),
  );
}

Color? _chipColor(WidgetTester tester, String label) =>
    tester.widget<Text>(find.text(label)).style?.color;

String _readout(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('case-mode-readout'))).data!;

Future<void> _wideSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(800, 900));
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });
}

void main() {
  group('Hub mode framing', () {
    testWidgets('STD chip is gone; all five modes still render',
        (tester) async {
      await _pumpSelector(tester, CaseMode.standard);

      expect(find.text('FIELD'), findsOneWidget);
      expect(find.text('STD'), findsNothing);
      for (final mode in CaseMode.selectable) {
        expect(find.byKey(ValueKey('case-mode-${mode.id}')), findsOneWidget,
            reason: mode.id);
      }
      expect(find.text('DAILY'), findsOneWidget);
      expect(find.text('AUDIT Δ'), findsOneWidget);
      expect(find.text('STROOP'), findsOneWidget);
      expect(find.text('DROP'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('one plain-language readout line follows the selection',
        (tester) async {
      await _pumpSelector(tester, CaseMode.standard);
      expect(_readout(tester), 'Clean run: read the card, call the target.');

      for (final mode in CaseMode.selectable) {
        await _pumpSelector(tester, mode);
        expect(_readout(tester), mode.readout, reason: mode.id);
      }

      expect(CaseMode.auditDelta.readout, 'Spot the single change.');
      expect(CaseMode.stroopGauntlet.readout, 'Name the ink, ignore the word.');
      expect(CaseMode.deadDrop.readout, 'Repeat the pad sequence from memory.');
      expect(tester.takeException(), isNull);
    });

    testWidgets('observation path is emphasised, drills set back',
        (tester) async {
      // Observation selected: volt, drills/wrapper dimmer.
      await _pumpSelector(tester, CaseMode.standard);
      expect(_chipColor(tester, 'FIELD'), AppColors.volt);
      expect(_chipColor(tester, 'DAILY'), AppColors.textSecondary);
      expect(_chipColor(tester, 'STROOP'), AppColors.textSecondary);
      expect(_chipColor(tester, 'DROP'), AppColors.textSecondary);

      // Observation unselected still reads brightest.
      await _pumpSelector(tester, CaseMode.stroopGauntlet);
      expect(_chipColor(tester, 'FIELD'), AppColors.textPrimary);
      expect(_chipColor(tester, 'STROOP'), AppColors.cyan);
      expect(_chipColor(tester, 'DAILY'), AppColors.textSecondary);

      // Schedule wrapper has its own accent when selected.
      await _pumpSelector(tester, CaseMode.dailyCase);
      expect(_chipColor(tester, 'DAILY'), AppColors.gold);
      expect(_chipColor(tester, 'AUDIT Δ'), AppColors.textPrimary);
      expect(tester.takeException(), isNull);
    });

    test('families split observation / specialist / schedule', () {
      expect(CaseMode.standard.family, CaseModeFamily.observation);
      expect(CaseMode.auditDelta.family, CaseModeFamily.observation);
      expect(CaseMode.stroopGauntlet.family, CaseModeFamily.specialist);
      expect(CaseMode.deadDrop.family, CaseModeFamily.specialist);
      expect(CaseMode.dailyCase.family, CaseModeFamily.schedule);
      expect(CaseMode.standard.isObservationPath, isTrue);
      expect(CaseMode.stroopGauntlet.isSpecialist, isTrue);
      expect(CaseMode.dailyCase.isScheduleWrapper, isTrue);
    });
  });

  group('Debrief / briefcase copy', () {
    testWidgets('briefcase reads +X Star Beans and the updated balance',
        (tester) async {
      await _wideSurface(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showGiftSheet(
                  context,
                  const GiftSheetData(
                    title: 'RUN BANKED',
                    coinsEarned: 15,
                    beanBalanceAfter: 115,
                  ),
                  modeLabel: CaseMode.stroopGauntlet.label,
                  modeFraming: CaseMode.stroopGauntlet.debriefFraming,
                ),
                child: const Text('SHOW GIFT'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('SHOW GIFT'));
      await tester.pumpAndSettle();

      expect(find.text('STAR BEANS'), findsOneWidget);
      expect(find.text('BEAN DELTA'), findsNothing);
      expect(find.text('+15 Star Beans'), findsOneWidget);
      expect(find.text('115 Star Beans'), findsOneWidget);
      expect(find.text('STROOP GAUNTLET'), findsOneWidget);
      expect(find.text(CaseMode.stroopGauntlet.debriefFraming), findsOneWidget);
      expect(find.byKey(const ValueKey('gift-mode-framing')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('mode framing sits in the debrief before the actions',
        (tester) async {
      await _wideSurface(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showDebrief(
                  context,
                  controller: _testController(),
                  result: _result,
                  runMultiplier: 1,
                  isCaseRun: false,
                  callout: 'Fastest split: 0.40s',
                  modeLabel: CaseMode.auditDelta.label,
                  modeFraming: CaseMode.auditDelta.debriefFraming,
                ),
                child: const Text('FINISH RUN'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('FINISH RUN'));
      await tester.pumpAndSettle();

      expect(find.text('DEBRIEF — RUN COMPLETE'), findsOneWidget);
      expect(find.byKey(const ValueKey('debrief-mode-framing')), findsOneWidget);
      expect(find.text(CaseMode.auditDelta.debriefFraming), findsOneWidget);
      // The shared shell is intact: stats + next-action CTA.
      expect(find.text('XP EARNED'), findsOneWidget);
      expect(find.text('RUN AGAIN'), findsOneWidget);

      await tester.tap(find.text('BACK TO TUNNEL'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
