// PR-E regressions: Mode Counters, Caps & Best-Depth Hygiene.
//
// Covers:
//  - H-05: Audit Δ and Stroop Gauntlet sprints never pollute `bestDepth`,
//          never award fake new-best-depth Star Beans or depth-tier packs,
//          and never submit sprint round counts as tunnel depth.
//  - M-04: Dead Drop HUD disambiguates session drops (`DROPS ✓ x/y`) from
//          per-sequence pad progress (`STEP a/b`); Debrief displays mode-
//          appropriate primary metrics (`ROUNDS` / `SEQUENCES`) instead of
//          misleading `DEPTH 0`.
//  - Configurable round counts: `MainShell` defaults to 10-round Sprint
//    and forwards custom round counts (clamped 1..30) into `RunScreen`.
//  - Minimal Stroop & Dead Drop parity guards: Stroop double-tap grades
//    once; Dead Drop stalling mid-sequence still honors the recall timeout.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/ad_service.dart';
import 'package:second_witness/core/game_state.dart';
import 'package:second_witness/core/leaderboard_service.dart';
import 'package:second_witness/core/run_engine.dart';
import 'package:second_witness/data/audit_delta.dart';
import 'package:second_witness/data/case_mode.dart';
import 'package:second_witness/data/dead_drop.dart';
import 'package:second_witness/data/stroop_gauntlet.dart';
import 'package:second_witness/main.dart';
import 'package:second_witness/screens/run_screen.dart';
import 'package:second_witness/state/app_controller.dart';

AppController _testController({
  GameState state = const GameState(),
  NoOpLeaderboardGateway? leaderboard,
}) =>
    AppController()
      ..testState = state
      ..adGateway = NoOpAdGateway()
      ..leaderboardGateway = leaderboard ?? NoOpLeaderboardGateway();

Future<void> _setSurface(WidgetTester tester,
    [Size size = const Size(800, 900)]) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });
}

Future<void> _drain(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

Future<void> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  int maxSteps = 80,
}) async {
  for (var i = 0; i < maxSteps; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(finder, findsWidgets, reason: 'timed out waiting for $finder');
}

void main() {
  group('H-05: Best-depth hygiene for Audit Δ & Stroop sprints', () {
    test(
        'finishRun(countsTowardBestDepth: false) leaves bestDepth untouched and skips depth bonuses',
        () async {
      final lb = NoOpLeaderboardGateway();
      final controller = _testController(
        state: const GameState(bestDepth: 4, coins: 0, xp: 0),
        leaderboard: lb,
      );

      final gift = await controller.finishRun(
        const RunResult(
          maxDepth: 25,
          correct: 10,
          shown: 10,
          bestStreak: 5,
          distance: 1000,
          xpEarned: 100,
          zeroBlink: false,
          caseCleared: false,
          attributeOutcomes: {},
        ),
        countsTowardBestDepth: false,
      );

      expect(controller.state.bestDepth, 4);
      // Base 10/run only — no +20 new-best-depth bonus.
      expect(controller.state.coins, 10);
      // No depth-tier milestone XP or Depth Pack granted.
      expect(controller.state.xp, 100);
      expect(gift, isNull);
      expect(lb.lastSubmittedDepth, 0);
    });

    testWidgets(
        'Audit Δ sprint does not pollute bestDepth and shows ROUNDS in debrief',
        (tester) async {
      await _setSurface(tester);
      final controller = _testController(
        state: const GameState(bestDepth: 0, coins: 0, xp: 0),
      );
      const seed = 42;
      final rng = math.Random(seed);
      final rounds = [
        for (var i = 0; i < 3; i++) generateAuditDeltaRound(rng),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: RunScreen(
            controller: controller,
            isCaseRun: false,
            caseMode: CaseMode.auditDelta,
            auditRandomSeed: seed,
            auditRoundCount: 3,
          ),
        ),
      );

      for (var i = 0; i < 3; i++) {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1000));
        await tester.pump(const Duration(milliseconds: 1000));
        await tester.tap(
          find.text(auditAttributeLabel(rounds[i].changedAttribute)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 650));
      }
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('DEBRIEF — RUN COMPLETE'), findsOneWidget);
      expect(find.text('ROUNDS'), findsOneWidget);
      expect(find.text('3 / 3'), findsOneWidget);
      expect(find.text('DEPTH'), findsNothing);
      expect(controller.state.bestDepth, 0);
      // Base +10 beans only (no fake +20 new-best-depth bonus).
      expect(controller.state.coins, 10);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Stroop Gauntlet sprint does not pollute bestDepth and shows ROUNDS in debrief',
        (tester) async {
      await _setSurface(tester);
      final controller = _testController(
        state: const GameState(bestDepth: 0, coins: 0, xp: 0),
      );
      const seed = 11;
      final rng = math.Random(seed);
      final rounds = [
        for (var i = 0; i < 3; i++) generateStroopRound(rng),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: RunScreen(
            controller: controller,
            isCaseRun: false,
            caseMode: CaseMode.stroopGauntlet,
            stroopRandomSeed: seed,
            stroopRoundCount: 3,
          ),
        ),
      );

      for (var i = 0; i < 3; i++) {
        await tester.pump();
        await tester.tap(find.bySemanticsLabel('${rounds[i].ink.label} ink'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 650));
      }
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('DEBRIEF — RUN COMPLETE'), findsOneWidget);
      expect(find.text('ROUNDS'), findsOneWidget);
      expect(find.text('3 / 3'), findsOneWidget);
      expect(find.text('DEPTH'), findsNothing);
      expect(controller.state.bestDepth, 0);
      // Base +10 beans + 15 Stroop burst bonus (no fake +20 best-depth bonus).
      expect(controller.state.coins, 25);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('M-04: Dead Drop HUD & Debrief counter disambiguation', () {
    testWidgets(
        'Dead Drop HUD shows DROPS ✓ x/y vs STEP a/b and Debrief shows SEQUENCES',
        (tester) async {
      await _setSurface(tester);
      final controller = _testController(
        state: const GameState(bestDepth: 5, coins: 0, xp: 0),
      );
      const seed = 3;
      final rng = math.Random(seed);
      final seq1 = generateDeadDropSequence(rng, deadDropLengthForRound(0));
      final seq2 = generateDeadDropSequence(rng, deadDropLengthForRound(1));

      await tester.pumpWidget(
        MaterialApp(
          home: RunScreen(
            controller: controller,
            isCaseRun: false,
            caseMode: CaseMode.deadDrop,
            deadDropRandomSeed: seed,
            deadDropRoundCount: 2,
          ),
        ),
      );

      await tester.pump();
      expect(find.text('DEAD DROP · ROUND 1/2'), findsOneWidget);
      expect(find.text('DROPS ✓ 0/2'), findsOneWidget);

      await _pumpUntil(tester, find.text('REPEAT THE SEQUENCE'));
      expect(find.textContaining('STEP 0/${seq1.length}'), findsOneWidget);
      expect(find.textContaining('REPEAT 0/'), findsNothing);

      // Tap first pad: step advances while session drops stay 0/2.
      await tester.tap(find.byKey(ValueKey('dead-drop-pad-${seq1[0]}')));
      await tester.pump();
      expect(find.textContaining('STEP 1/${seq1.length}'), findsOneWidget);
      expect(find.text('DROPS ✓ 0/2'), findsOneWidget);

      for (var i = 1; i < seq1.length; i++) {
        await tester.tap(find.byKey(ValueKey('dead-drop-pad-${seq1[i]}')));
        await tester.pump();
      }
      expect(find.text('DROPS ✓ 1/2'), findsOneWidget);

      await _pumpUntil(tester, find.text('REPEAT THE SEQUENCE'));
      for (final pad in seq2) {
        await tester.tap(find.byKey(ValueKey('dead-drop-pad-$pad')));
        await tester.pump();
      }
      expect(find.text('DROPS ✓ 2/2'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('DEBRIEF — RUN COMPLETE'), findsOneWidget);
      expect(find.text('SEQUENCES'), findsOneWidget);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(find.text('DEPTH'), findsNothing);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('Configurable round counts via MainShell', () {
    test('MainShell defaults to 10-round Sprint across all UI-layer modes', () {
      final controller = _testController();
      final shell = MainShell(controller: controller);
      expect(shell.auditRoundCount, 10);
      expect(shell.stroopRoundCount, 10);
      expect(shell.deadDropRoundCount, 10);
    });

    testWidgets(
        'MainShell forwards configured round counts into RunScreen (clamped 1..30)',
        (tester) async {
      await _setSurface(tester, const Size(420, 900));
      final controller = _testController();

      await tester.pumpWidget(
        MaterialApp(
          home: MainShell(
            controller: controller,
            auditRoundCount: 5,
            stroopRoundCount: 99,
          ),
        ),
      );
      await tester.pump();

      // Select Audit Δ and launch -> 5 rounds.
      await tester.ensureVisible(
          find.byKey(const ValueKey('case-mode-audit_delta')));
      await tester.tap(find.byKey(const ValueKey('case-mode-audit_delta')));
      await tester.pump();
      await tester.ensureVisible(find.text('ENTER THE TUNNEL  ▶'));
      await tester.tap(find.text('ENTER THE TUNNEL  ▶'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('AUDIT Δ · ROUND 1/5'), findsOneWidget);

      // Exit back to Hub and launch Stroop -> clamped to 30.
      await tester.tap(find.text('← EXIT'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      await tester.ensureVisible(
          find.byKey(const ValueKey('case-mode-stroop_gauntlet')));
      await tester.tap(
          find.byKey(const ValueKey('case-mode-stroop_gauntlet')));
      await tester.pump();
      await tester.ensureVisible(find.text('ENTER THE TUNNEL  ▶'));
      await tester.tap(find.text('ENTER THE TUNNEL  ▶'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('STROOP · ROUND 1/30'), findsOneWidget);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('Stroop & Dead Drop minimal parity guards', () {
    testWidgets('Stroop rapid double-tap grades once and ignores feedback taps',
        (tester) async {
      await _setSurface(tester);
      final controller = _testController();
      const seed = 19;
      final round1 = generateStroopRound(math.Random(seed));

      await tester.pumpWidget(
        MaterialApp(
          home: RunScreen(
            controller: controller,
            isCaseRun: false,
            caseMode: CaseMode.stroopGauntlet,
            stroopRandomSeed: seed,
            stroopRoundCount: 2,
          ),
        ),
      );
      await tester.pump();

      final target = find.bySemanticsLabel('${round1.ink.label} ink');
      await tester.tap(target);
      await tester.tap(target);
      await tester.pump();

      expect(find.text('STROOP · ROUND 1/2'), findsOneWidget);
      expect(find.text('✓ 1/2'), findsOneWidget);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Dead Drop stalling after first pad still honors the 4s recall timeout',
        (tester) async {
      await _setSurface(tester);
      final controller = _testController(
        state: const GameState(bestDepth: 5),
      );
      const seed = 7;
      final seq1 = generateDeadDropSequence(
        math.Random(seed),
        deadDropLengthForRound(0),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: RunScreen(
            controller: controller,
            isCaseRun: false,
            caseMode: CaseMode.deadDrop,
            deadDropRandomSeed: seed,
            deadDropRoundCount: 2,
          ),
        ),
      );

      await _pumpUntil(tester, find.text('REPEAT THE SEQUENCE'));
      // Tap only the first pad, then stall past the 4s recall window.
      await tester.tap(find.byKey(ValueKey('dead-drop-pad-${seq1[0]}')));
      await tester.pump();
      expect(find.textContaining('STEP 1/${seq1.length}'), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(find.text('MISSED'), findsOneWidget);
      expect(find.text('DROPS ✓ 0/2'), findsOneWidget);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });
  });
}
