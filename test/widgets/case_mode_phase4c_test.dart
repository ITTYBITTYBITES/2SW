// Phase 4c: Stroop Gauntlet + Dead Drop enablement, phone-width
// overflow checks, and the final Star Beans string polish
// (non-core layers only).
//
// Covers: all five CaseModes selectable (short chip labels keep
// the single-row selector phone-width safe), Stroop conflict
// rounds scoring correct ink calls through the shared Reward
// Briefcase debrief (BEAN DELTA burst bonus), Dead Drop sequence
// recall feeding dossier log progression, selector activation
// from the Hub, and clean rendering at 360–412dp with 1.6× text
// scaling (widgets clamp internally to 1.15×).

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/ad_service.dart';
import 'package:second_witness/core/game_state.dart';
import 'package:second_witness/core/leaderboard_service.dart';
import 'package:second_witness/core/round_factory.dart';
import 'package:second_witness/data/case_mode.dart';
import 'package:second_witness/data/dead_drop.dart';
import 'package:second_witness/data/stroop_gauntlet.dart';
import 'package:second_witness/screens/hub_screen.dart';
import 'package:second_witness/screens/run_screen.dart';
import 'package:second_witness/state/app_controller.dart';
import 'package:second_witness/theme/app_theme.dart';
import 'package:second_witness/widgets/star_bean_icon.dart';

AppController _testController() => AppController()
  ..adGateway = NoOpAdGateway()
  ..leaderboardGateway = NoOpLeaderboardGateway();

Future<void> _pumpSelector(
  WidgetTester tester, {
  required CaseMode value,
  required ValueChanged<CaseMode> onChanged,
  double width = 360,
  double textScale = 1.6,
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

Future<void> _pumpModeRun(
  WidgetTester tester,
  AppController controller, {
  required CaseMode mode,
  required int seed,
  required int rounds,
  Size surface = const Size(800, 900),
  double textScale = 1.0,
}) async {
  await tester.binding.setSurfaceSize(surface);
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });
  await tester.pumpWidget(
    MaterialApp(
      builder: textScale == 1.0
          ? null
          : (context, child) => MediaQuery(
                data:
                    MediaQueryData(textScaler: TextScaler.linear(textScale)),
                child: child!,
              ),
      home: Scaffold(
        body: SizedBox(
          width: surface.width,
          height: surface.height,
          child: RunScreen(
            controller: controller,
            isCaseRun: false,
            caseMode: mode,
            stroopRandomSeed: seed,
            stroopRoundCount: rounds,
            deadDropRandomSeed: seed,
            deadDropRoundCount: rounds,
          ),
        ),
      ),
    ),
  );
}

/// Pumps fake time in 100ms steps until [finder] matches or the
/// budget runs out; returns whether it appeared.
Future<bool> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  int maxSteps = 120,
}) async {
  for (var i = 0; i < maxSteps; i++) {
    if (finder.evaluate().isNotEmpty) return true;
    await tester.pump(const Duration(milliseconds: 100));
  }
  return finder.evaluate().isNotEmpty;
}

Future<void> _drain(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  group('Phase 4c catalogue', () {
    test('stroop/deadDrop are selectable with short chip labels', () {
      expect(CaseMode.stroopGauntlet.availableNow, isTrue);
      expect(CaseMode.deadDrop.availableNow, isTrue);
      expect(
        CaseMode.selectable.map((m) => m.id),
        [
          'standard',
          'daily_case',
          'audit_delta',
          'stroop_gauntlet',
          'dead_drop',
        ],
      );
      expect(CaseMode.stroopGauntlet.shortLabel, 'STROOP');
      expect(CaseMode.deadDrop.shortLabel, 'DROP');
      // Full labels still drive the assistive chip names.
      expect('${CaseMode.stroopGauntlet.label} mode', 'STROOP GAUNTLET mode');
      expect('${CaseMode.deadDrop.label} mode', 'DEAD DROP mode');
    });
  });

  group('generateStroopRound', () {
    test('word always conflicts with ink; options distinct, seeds 0-39', () {
      for (var seed = 0; seed < 40; seed++) {
        final round = generateStroopRound(math.Random(seed));
        expect(round.word, isNot(round.ink), reason: 'seed $seed');
        expect(round.options.length, 4, reason: 'seed $seed');
        expect(round.options.toSet().length, 4, reason: 'seed $seed');
        expect(round.options, containsAll([round.ink, round.word]),
            reason: 'seed $seed');
        expect(round.isCorrectPick(round.ink), isTrue, reason: 'seed $seed');
        expect(round.isCorrectPick(round.word), isFalse,
            reason: 'seed $seed');
      }
    });

    test('stroop choice semantics mirror feedback wording', () {
      expect(stroopChoiceSemanticsLabel(StimulusColor.cyan), 'CYAN ink');
      expect(
        stroopChoiceSemanticsLabel(StimulusColor.cyan, showCorrect: true),
        'CYAN ink, correct answer',
      );
      expect(
        stroopChoiceSemanticsLabel(StimulusColor.cyan, showWrong: true),
        'CYAN ink, wrong answer',
      );
    });
  });

  group('dead drop sequences', () {
    test('lengths cycle 2-3-4 and pads never immediately repeat', () {
      expect(
        [for (var i = 0; i < 6; i++) deadDropLengthForRound(i)],
        [2, 3, 4, 2, 3, 4],
      );
      for (var seed = 0; seed < 40; seed++) {
        final seq = generateDeadDropSequence(math.Random(seed), 4);
        expect(seq.length, 4, reason: 'seed $seed');
        for (final step in seq) {
          expect(step, inInclusiveRange(0, 3), reason: 'seed $seed');
        }
        for (var i = 1; i < seq.length; i++) {
          expect(seq[i], isNot(seq[i - 1]), reason: 'seed $seed step $i');
        }
      }
    });

    test('pads are distinct in colour, shape and direction', () {
      expect(deadDropPads.length, 4);
      expect(deadDropPads.map((p) => p.color).toSet().length, 4);
      expect(deadDropPads.map((p) => p.shape).toSet().length, 4);
      expect(deadDropPads.map((p) => p.direction).toSet().length, 4);
      expect(deadDropSequenceLabel([1, 2]), '→ ↓');
    });
  });

  group('CaseModeSelector (five chips)', () {
    testWidgets('activates stroop and dead drop at phone widths',
        (tester) async {
      for (final width in [360.0, 412.0]) {
        CaseMode? changedTo;
        await _pumpSelector(
          tester,
          value: CaseMode.standard,
          width: width,
          onChanged: (mode) => changedTo = mode,
        );
        await tester.pump();

        for (final mode in CaseMode.selectable) {
          expect(find.byKey(ValueKey('case-mode-${mode.id}')), findsOneWidget,
              reason: 'width $width mode ${mode.id}');
        }
        expect(find.bySemanticsLabel('STROOP GAUNTLET mode'), findsOneWidget);
        expect(find.bySemanticsLabel('DEAD DROP mode'), findsOneWidget);
        expect(find.text('STROOP'), findsOneWidget);
        expect(find.text('DROP'), findsOneWidget);

        await tester.tap(
            find.byKey(const ValueKey('case-mode-stroop_gauntlet')));
        expect(changedTo, CaseMode.stroopGauntlet, reason: 'width $width');

        await _pumpSelector(
          tester,
          value: CaseMode.stroopGauntlet,
          width: width,
          onChanged: (mode) => changedTo = mode,
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('case-mode-dead_drop')));
        expect(changedTo, CaseMode.deadDrop, reason: 'width $width');
        expect(tester.takeException(), isNull, reason: 'width $width');
      }
    });
  });

  group('Hub integration', () {
    testWidgets('ENTER launches the selected stroop/dead-drop mode',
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

      await tester.ensureVisible(
          find.byKey(const ValueKey('case-mode-stroop_gauntlet')));
      await tester.tap(
          find.byKey(const ValueKey('case-mode-stroop_gauntlet')));
      await tester.pump();
      expect(modeNotifier.value, CaseMode.stroopGauntlet);
      expect(
        tester.widget<Text>(find.text('STROOP')).style?.color,
        AppColors.volt,
      );

      await tester.ensureVisible(find.text('ENTER THE TUNNEL  ▶'));
      await tester.tap(find.text('ENTER THE TUNNEL  ▶'));
      await tester.pump();
      expect(launched, (CaseMode.stroopGauntlet, false));

      modeNotifier.value = CaseMode.deadDrop;
      await tester.pump();
      await tester.ensureVisible(find.text('ENTER THE TUNNEL  ▶'));
      await tester.tap(find.text('ENTER THE TUNNEL  ▶'));
      await tester.pump();
      expect(launched, (CaseMode.deadDrop, false));
      expect(tester.takeException(), isNull);

      await _drain(tester);
    });
  });

  group('Stroop Gauntlet rounds', () {
    testWidgets('ink calls score and route to BEAN DELTA debrief',
        (tester) async {
      final controller = _testController();
      // 490 XP + one correct call (+10) crosses the 500 XP WITNESS
      // threshold in finishRun, earning the Reward Briefcase;
      // bestDepth preset so no new-best-depth bean bonus applies.
      controller.testState =
          const GameState().copyWith(xp: 490, coins: 0, bestDepth: 30);
      await _pumpModeRun(
        tester,
        controller,
        mode: CaseMode.stroopGauntlet,
        seed: 11,
        rounds: 2,
      );

      final rng = math.Random(11);
      final round1 = generateStroopRound(rng);
      final round2 = generateStroopRound(rng);

      await tester.pump();
      expect(find.text('STROOP · ROUND 1/2'), findsOneWidget);
      expect(find.text('NAME THE INK'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
            'Word ${round1.word.label} printed in ${round1.ink.label} ink'),
        findsOneWidget,
      );

      // Correct ink call (word meaning overridden).
      await tester.tap(find.bySemanticsLabel('${round1.ink.label} ink'));
      await tester.pump();
      expect(
        find.bySemanticsLabel('${round1.ink.label} ink, correct answer'),
        findsOneWidget,
      );

      // Round 2: calling the WORD meaning is a miss.
      await tester.pump(const Duration(milliseconds: 650));
      expect(find.text('STROOP · ROUND 2/2'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('${round2.word.label} ink'));
      await tester.pump();
      expect(
        find.bySemanticsLabel('${round2.word.label} ink, wrong answer'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('${round2.ink.label} ink, correct answer'),
        findsOneWidget,
      );

      // Completion banks through finishRun: base 10 beans + burst
      // bonus 5 (one correct) + XP milestone 100.
      await tester.pump(const Duration(milliseconds: 650));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('DEBRIEF — RUN COMPLETE'), findsOneWidget);
      expect(find.text('50%  (1 / 2)'), findsOneWidget);
      expect(controller.state.runsCompleted, 1);
      expect(controller.state.xp, 600);
      expect(controller.state.coins, 15);
      final colorStats = controller.state.byAttribute['color'];
      expect(colorStats?.shown, 2);
      expect(colorStats?.correct, 1);

      await tester.tap(find.text('BACK TO TUNNEL'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('BEAN DELTA'), findsOneWidget);
      expect(find.textContaining('+15 STAR BEANS'), findsOneWidget);
      expect(find.byType(StarBeanIcon), findsWidgets);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('Dead Drop rounds', () {
    testWidgets('sequence recall completes and declassifies a log',
        (tester) async {
      final controller = _testController();
      // op_01 LOG 01 gates at bestDepth 5 — preset exactly at the
      // milestone so the first completed drop declassifies it.
      controller.testState =
          const GameState().copyWith(bestDepth: 5, coins: 0, xp: 0);
      await _pumpModeRun(
        tester,
        controller,
        mode: CaseMode.deadDrop,
        seed: 3,
        rounds: 2,
      );

      final rng = math.Random(3);
      final seq1 = generateDeadDropSequence(
          rng, deadDropLengthForRound(0));
      final seq2 = generateDeadDropSequence(
          rng, deadDropLengthForRound(1));

      await tester.pump();
      expect(find.text('DEAD DROP · ROUND 1/2'), findsOneWidget);
      expect(find.text('WATCH THE SEQUENCE'), findsOneWidget);
      expect(
        await _pumpUntil(tester, find.text('REPEAT THE SEQUENCE')),
        isTrue,
      );

      for (final pad in seq1) {
        await tester.tap(find.byKey(ValueKey('dead-drop-pad-$pad')));
        await tester.pump();
      }
      expect(find.text('DROP RECEIVED'), findsOneWidget);
      // Lore progression: qualifying log declassified for free.
      expect(controller.isLogUnlocked('op_01_log_1'), isTrue);

      expect(
        await _pumpUntil(tester, find.text('REPEAT THE SEQUENCE')),
        isTrue,
      );
      expect(find.text('DEAD DROP · ROUND 2/2'), findsOneWidget);
      for (final pad in seq2) {
        await tester.tap(find.byKey(ValueKey('dead-drop-pad-$pad')));
        await tester.pump();
      }
      expect(find.text('DROP RECEIVED'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('DEBRIEF — RUN COMPLETE'), findsOneWidget);
      expect(
        find.textContaining('DOSSIER LOG DECLASSIFIED: LOG 01: BASELINE'),
        findsOneWidget,
      );
      expect(controller.state.runsCompleted, 1);
      expect(controller.state.xp, 20);
      // Base 10/run only: preset bestDepth (5) stays unbeaten.
      expect(controller.state.coins, 10);
      final dirStats = controller.state.byAttribute['direction'];
      expect(dirStats?.shown, 2);
      expect(dirStats?.correct, 2);

      await tester.tap(find.text('BACK TO TUNNEL'));
      await tester.pump(const Duration(milliseconds: 400));
      await _drain(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('phone-width overflow', () {
    testWidgets('stroop renders clean at 360dp with 1.6x text scale',
        (tester) async {
      final controller = _testController();
      await _pumpModeRun(
        tester,
        controller,
        mode: CaseMode.stroopGauntlet,
        seed: 5,
        rounds: 2,
        surface: const Size(360, 800),
        textScale: 1.6,
      );

      final round1 = generateStroopRound(math.Random(5));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('NAME THE INK'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.bySemanticsLabel('${round1.ink.label} ink'));
      await tester.pump();
      expect(
        find.bySemanticsLabel('${round1.ink.label} ink, correct answer'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await _drain(tester);
    });

    testWidgets('dead drop pads render clean at 412dp with 1.6x scale',
        (tester) async {
      final controller = _testController();
      controller.testState =
          const GameState().copyWith(bestDepth: 5, coins: 0, xp: 0);
      await _pumpModeRun(
        tester,
        controller,
        mode: CaseMode.deadDrop,
        seed: 8,
        rounds: 2,
        surface: const Size(412, 915),
        textScale: 1.6,
      );

      final seq = generateDeadDropSequence(
          math.Random(8), deadDropLengthForRound(0));
      await tester.pump();
      expect(find.text('WATCH THE SEQUENCE'), findsOneWidget);
      expect(
        await _pumpUntil(tester, find.text('REPEAT THE SEQUENCE')),
        isTrue,
      );
      await tester.tap(find.byKey(ValueKey('dead-drop-pad-${seq.first}')));
      await tester.pump();
      expect(tester.takeException(), isNull);

      await _drain(tester);
    });
  });
}
