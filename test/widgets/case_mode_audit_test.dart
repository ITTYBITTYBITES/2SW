// Phase 4: CaseMode selector + Audit/Delta rounds + shared
// Reward Briefcase debrief routing (non-core layers only).
//
// Covers: catalogue defaults (all five modes selectable since
// Phase 4c), generator invariant (exactly
// one attribute differs), selector rendering/switching without
// overflow at narrow widths and large text scales, Hub integration
// (ENTER launches the selected mode), a seeded Audit/Delta round
// scoring correct/wrong calls through to the shared debrief, and
// Audit completion earning the GiftSheet (Star Beans) path.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/ad_service.dart';
import 'package:second_witness/core/game_state.dart';
import 'package:second_witness/core/leaderboard_service.dart';
import 'package:second_witness/core/round_factory.dart';
import 'package:second_witness/data/audit_delta.dart';
import 'package:second_witness/data/case_mode.dart';
import 'package:second_witness/screens/hub_screen.dart';
import 'package:second_witness/screens/run_screen.dart';
import 'package:second_witness/state/app_controller.dart';
import 'package:second_witness/theme/app_theme.dart';
import 'package:second_witness/widgets/star_bean_icon.dart';
import 'package:second_witness/widgets/stimulus_card.dart';

String _stimulusSemantics(Stimulus s) =>
    '${s.color.label} ${s.shape.label}, arrow pointing ${s.direction.label}';

AppController _testController() => AppController()
  ..adGateway = NoOpAdGateway()
  ..leaderboardGateway = NoOpLeaderboardGateway();

Future<void> _pumpSelector(
  WidgetTester tester, {
  required CaseMode value,
  required ValueChanged<CaseMode> onChanged,
  double width = 360,
  double textScale = 1.0,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: width,
            child: CaseModeSelector(value: value, onChanged: onChanged),
          ),
        ),
      ),
    ),
  );
}

Future<void> _pumpAuditRun(
  WidgetTester tester,
  AppController controller, {
  required int seed,
  required int rounds,
}) async {
  await tester.binding.setSurfaceSize(const Size(800, 900));
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 800,
          height: 900,
          child: RunScreen(
            controller: controller,
            isCaseRun: false,
            caseMode: CaseMode.auditDelta,
            auditRandomSeed: seed,
            auditRoundCount: rounds,
          ),
        ),
      ),
    ),
  );
}

Future<void> _drain(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  group('CaseMode catalogue', () {
    test('selectable modes are all five, in catalogue order', () {
      expect(
        CaseMode.selectable,
        [
          CaseMode.standard,
          CaseMode.dailyCase,
          CaseMode.auditDelta,
          CaseMode.stroopGauntlet,
          CaseMode.deadDrop,
        ],
      );
    });

    test('all modes are available with stable ids and short labels', () {
      for (final mode in CaseMode.values) {
        expect(mode.availableNow, isTrue, reason: mode.id);
      }
      expect(
        CaseMode.values.map((m) => m.id),
        ['standard', 'daily_case', 'audit_delta', 'stroop_gauntlet', 'dead_drop'],
      );
      expect(
        CaseMode.values.map((m) => m.shortLabel),
        ['FIELD', 'DAILY', 'AUDIT Δ', 'STROOP', 'DROP'],
      );
      expect(CaseMode.stroopGauntlet.label, 'STROOP GAUNTLET');
      expect(CaseMode.deadDrop.label, 'DEAD DROP');
    });
  });

  group('generateAuditDeltaRound', () {
    test('exactly the changed attribute differs, across seeds', () {
      for (var seed = 0; seed < 40; seed++) {
        final round = generateAuditDeltaRound(math.Random(seed));
        final diffs = [
          if (round.before.color != round.after.color) Attribute.color,
          if (round.before.shape != round.after.shape) Attribute.shape,
          if (round.before.direction != round.after.direction)
            Attribute.direction,
        ];
        expect(diffs, [round.changedAttribute], reason: 'seed $seed');
        expect(round.beforeValue, isNot(round.afterValue), reason: '$seed');
        expect(round.isCorrectPick(round.changedAttribute), isTrue);
        for (final attr in Attribute.values) {
          if (attr != round.changedAttribute) {
            expect(round.isCorrectPick(attr), isFalse, reason: 'seed $seed');
          }
        }
      }
    });

    test('audit choice semantics mirror feedback wording', () {
      expect(auditChoiceSemanticsLabel(Attribute.color), 'Colour changed');
      expect(
        auditChoiceSemanticsLabel(Attribute.shape, showWrong: true),
        'Shape changed, wrong answer',
      );
      expect(
        auditChoiceSemanticsLabel(Attribute.direction, showCorrect: true),
        'Direction changed, correct answer',
      );
      expect(auditAttributeLabel(Attribute.color), 'COLOUR');
      expect(auditAttributeLabel(Attribute.shape), 'SHAPE');
      expect(auditAttributeLabel(Attribute.direction), 'DIRECTION');
    });
  });

  group('CaseModeSelector', () {
    testWidgets('renders the selectable modes, standard selected',
        (tester) async {
      await _pumpSelector(tester, value: CaseMode.standard, onChanged: (_) {});

      for (final mode in CaseMode.selectable) {
        expect(find.byKey(ValueKey('case-mode-${mode.id}')), findsOneWidget,
            reason: mode.id);
      }
      expect(find.byKey(const ValueKey('case-mode-stroop_gauntlet')),
          findsOneWidget);
      expect(
          find.byKey(const ValueKey('case-mode-dead_drop')), findsOneWidget);
      expect(find.bySemanticsLabel('STANDARD mode'), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('FIELD')).style?.color,
        AppColors.volt,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping a chip switches the active mode', (tester) async {
      CaseMode? changedTo;
      await _pumpSelector(
        tester,
        value: CaseMode.standard,
        onChanged: (mode) => changedTo = mode,
      );

      await tester.tap(find.byKey(const ValueKey('case-mode-audit_delta')));
      expect(changedTo, CaseMode.auditDelta);

      // Re-pumped with the new value, the audit chip is the selected one.
      await _pumpSelector(
        tester,
        value: CaseMode.auditDelta,
        onChanged: (_) {},
      );
      expect(
        tester.widget<Text>(find.text('AUDIT Δ')).style?.color,
        AppColors.volt,
      );
      expect(
        tester.widget<Text>(find.text('FIELD')).style?.color,
        AppColors.textPrimary,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('no overflow at narrow width and large text scale',
        (tester) async {
      await _pumpSelector(
        tester,
        value: CaseMode.dailyCase,
        onChanged: (_) {},
        width: 280,
        textScale: 1.6,
      );

      expect(find.byType(CaseModeSelector), findsOneWidget);
      expect(tester.getSize(find.byType(CaseModeSelector)).width, 280);
      expect(tester.takeException(), isNull);
    });
  });

  group('Hub integration', () {
    testWidgets('selector switches mode and ENTER launches it',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(420, 900));
      addTearDown(() async {
        await tester.binding.setSurfaceSize(null);
      });

      final controller = _testController();
      final modeNotifier = ValueNotifier<CaseMode>(CaseMode.standard);
      (CaseMode, bool)? launched;
      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: modeNotifier,
            builder: (context, _) => HubScreen(
              controller: controller,
              caseMode: modeNotifier.value,
              onCaseModeChanged: (mode) => modeNotifier.value = mode,
              onStartRun: ({required mode, required isCaseRun}) =>
                  launched = (mode, isCaseRun),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(CaseModeSelector), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('FIELD')).style?.color,
        AppColors.volt,
      );

      await tester.ensureVisible(
          find.byKey(const ValueKey('case-mode-audit_delta')));
      await tester.tap(find.byKey(const ValueKey('case-mode-audit_delta')));
      await tester.pump();
      expect(modeNotifier.value, CaseMode.auditDelta);
      expect(
        tester.widget<Text>(find.text('AUDIT Δ')).style?.color,
        AppColors.volt,
      );

      await tester.ensureVisible(find.text('ENTER THE TUNNEL  ▶'));
      await tester.tap(find.text('ENTER THE TUNNEL  ▶'));
      await tester.pump();
      expect(launched, (CaseMode.auditDelta, false));
      expect(tester.takeException(), isNull);

      await _drain(tester);
    });
  });

  group('Audit/Delta rounds', () {
    testWidgets('two-state prompt scores calls and routes to debrief',
        (tester) async {
      final controller = _testController();
      await _pumpAuditRun(tester, controller, seed: 42, rounds: 2);

      final rng = math.Random(42);
      final round1 = generateAuditDeltaRound(rng);
      final round2 = generateAuditDeltaRound(rng);

      // BEFORE state.
      await tester.pump();
      expect(find.byType(StimulusCard), findsOneWidget);
      expect(find.bySemanticsLabel(_stimulusSemantics(round1.before)),
          findsOneWidget);
      expect(find.text('AUDIT Δ · ROUND 1/2'), findsOneWidget);

      // AFTER state (rapid back-to-back).
      await tester.pump(const Duration(milliseconds: 1000));
      expect(find.bySemanticsLabel(_stimulusSemantics(round1.after)),
          findsOneWidget);

      // Question: all three change calls offered.
      await tester.pump(const Duration(milliseconds: 1000));
      expect(find.text('WHAT CHANGED?'), findsOneWidget);
      for (final attr in Attribute.values) {
        expect(find.text(auditAttributeLabel(attr)), findsOneWidget);
      }

      // Correct call scores + reveals the before→after values.
      await tester
          .tap(find.text(auditAttributeLabel(round1.changedAttribute)));
      await tester.pump();
      expect(
        find.bySemanticsLabel(auditChoiceSemanticsLabel(
            round1.changedAttribute,
            showCorrect: true)),
        findsOneWidget,
      );
      expect(find.textContaining('→'), findsOneWidget);

      // Round 2: wrong call scores a miss, correct answer highlighted.
      await tester.pump(const Duration(milliseconds: 650));
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pump(const Duration(milliseconds: 1000));
      expect(find.text('AUDIT Δ · ROUND 2/2'), findsOneWidget);
      final wrongAttr = Attribute.values
          .firstWhere((a) => a != round2.changedAttribute);
      await tester.tap(find.text(auditAttributeLabel(wrongAttr)));
      await tester.pump();
      expect(
        find.bySemanticsLabel(
            auditChoiceSemanticsLabel(wrongAttr, showWrong: true)),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(auditChoiceSemanticsLabel(
            round2.changedAttribute,
            showCorrect: true)),
        findsOneWidget,
      );

      // Completion routes into the shared debrief shell with the
      // session banked through existing persistence (xp/runs).
      await tester.pump(const Duration(milliseconds: 650));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('DEBRIEF — RUN COMPLETE'), findsOneWidget);
      expect(find.text('50%  (1 / 2)'), findsOneWidget);
      expect(controller.state.runsCompleted, 1);
      expect(controller.state.xp, 10);

      await tester.tap(find.text('BACK TO TUNNEL'));
      await tester.pump(const Duration(milliseconds: 400));
      await _drain(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('audit completion earning a gift shows Reward Briefcase',
        (tester) async {
      final controller = _testController();
      // 490 XP + one correct audit answer (+10) crosses the 500 XP
      // WITNESS threshold in finishRun, earning the gift sheet.
      controller.testState = const GameState().copyWith(xp: 490);
      await _pumpAuditRun(tester, controller, seed: 7, rounds: 1);

      final round = generateAuditDeltaRound(math.Random(7));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pump(const Duration(milliseconds: 1000));
      expect(find.text('WHAT CHANGED?'), findsOneWidget);

      await tester
          .tap(find.text(auditAttributeLabel(round.changedAttribute)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('DEBRIEF — RUN COMPLETE'), findsOneWidget);

      await tester.tap(find.text('BACK TO TUNNEL'));
      await tester.pump(const Duration(milliseconds: 600));
      // Shared Reward Briefcase shell after debrief dismissal.
      expect(find.text('STAR BEANS'), findsOneWidget);
      expect(find.byType(StarBeanIcon), findsWidgets);
      // 490 + 10 banked + 100 rank-up milestone XP.
      expect(controller.state.xp, 600);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });
  });
}
