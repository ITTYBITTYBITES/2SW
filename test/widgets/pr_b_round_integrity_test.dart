// PR-B regressions: Depth 14+ Round Integrity, Transition Lock & Audit Loop.
//
// Covers:
//  - H-01: Feedback card at Depth 11+ reveals round.stimuli[round.targetIndex]
//          (the actual graded card), never _stimulusIndex (last memorized card).
//  - H-02: No cross-round buffered ghost taps; synchronous input lock on
//          answer/timeout with visual transition lock bar between rounds;
//          atomic round stamping prevents stale callbacks from grading twice.
//  - Known Issue #2: Clear 3-second countdown (3 → 2 → 1) after a SIGNAL LOST
//          breach repair before the resumed stimulus card appears.
//  - #5 / M-05: Audit Δ loop tap debouncing, transition lock bar, token checks,
//          and clean dispose() timer cancellation mid-feedback.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/ad_service.dart';
import 'package:second_witness/core/game_state.dart';
import 'package:second_witness/core/leaderboard_service.dart';
import 'package:second_witness/core/round_factory.dart';
import 'package:second_witness/core/run_engine.dart';
import 'package:second_witness/data/audit_delta.dart';
import 'package:second_witness/data/case_mode.dart';
import 'package:second_witness/screens/run_screen.dart';
import 'package:second_witness/state/app_controller.dart';
import 'package:second_witness/widgets/stimulus_card.dart';

const int _seed = 20251229;

class _DelayedRewardedAdGateway extends NoOpAdGateway {
  Completer<bool>? pending;

  @override
  Future<bool> showRewarded(RewardedSurface surface) {
    final c = pending ?? (Completer<bool>()..complete(true));
    return c.future;
  }
}

Future<void> _sendLifecycle(WidgetTester tester, String state) async {
  final data = const StringCodec().encodeMessage('AppLifecycleState.$state');
  await tester.binding.defaultBinaryMessenger
      .handlePlatformMessage('flutter/lifecycle', data, (_) {});
  await tester.pump();
}

AppController _testController([GameState state = const GameState()]) =>
    AppController()
      ..testState = state
      ..adGateway = NoOpAdGateway()
      ..leaderboardGateway = NoOpLeaderboardGateway();

RunEngine _mirrorEngine(AppController controller, {int seed = _seed}) =>
    RunEngine(
      rng: math.Random(seed),
      startingShields: controller.state.shieldCount,
      rankSpeedOffset: controller.state.speedOffset,
    );

String _stimulusSemantics(Stimulus s) =>
    '${s.color.label} ${s.shape.label}, arrow pointing ${s.direction.label}';

String _questionPrompt(Round round) {
  final label = switch (round.questionAttribute) {
    Attribute.color => 'COLOUR',
    Attribute.shape => 'SHAPE',
    Attribute.direction => 'DIRECTION',
  };
  final target = round.targetIndex == 0
      ? '1ST'
      : round.targetIndex == 1
          ? '2ND'
          : '3RD';
  return 'WHAT $label WAS THE '
      '${round.stimuli.length == 1 ? '' : '$target '}CARD?';
}

Future<void> _setSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(420, 1000));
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
  int maxSteps = 120,
}) async {
  for (var i = 0; i < maxSteps; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(finder, findsWidgets, reason: 'timed out waiting for $finder');
}

int _hearts(WidgetTester tester) {
  final finder = find.textContaining('♥');
  expect(finder, findsOneWidget);
  final data = tester.widget<Text>(finder).data ?? '';
  return '♥'.allMatches(data).length;
}

Future<void> _answerRound(
  WidgetTester tester,
  Round round,
  int choiceIndex,
) async {
  await _pumpUntil(tester, find.text(_questionPrompt(round)));
  final choiceFinder = find.text(round.choices[choiceIndex].value);
  await tester.ensureVisible(choiceFinder);
  await tester.tap(choiceFinder);
  await tester.pump();
}

void main() {
  group('H-01: Depth 11+ feedback card matches graded targetIndex', () {
    testWidgets(
        'at depth >= 11 when targetIndex is 0, feedback shows 1st card not last',
        (tester) async {
      await _setSurface(tester);
      final controller = _testController();
      final mirror = _mirrorEngine(controller);
      var current = mirror.start();

      await tester.pumpWidget(
        MaterialApp(
          home: RunScreen(
            controller: controller,
            isCaseRun: false,
            runRandomSeed: _seed,
          ),
        ),
      );

      // Advance cleanly into depth 11+ until a multi-card round asks
      // about the 1st card (targetIndex == 0 while _stimulusIndex ends at >= 1).
      Round? verifiedMultiCard;
      for (var step = 0; step < 30; step++) {
        await _answerRound(tester, current, current.correctIndex);
        mirror.showComplete();
        mirror.submitAnswer(current.correctIndex);

        if (current.stimuli.length >= 2 && current.targetIndex == 0) {
          verifiedMultiCard = current;
          // During feedback, the graded card (stimuli[0]) must be revealed,
          // NOT the last memorized card (stimuli[last]).
          expect(
            find.bySemanticsLabel(_stimulusSemantics(current.stimuli[0])),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel(
                _stimulusSemantics(current.stimuli[current.stimuli.length - 1])),
            findsNothing,
          );
          break;
        }

        await tester.pump(const Duration(milliseconds: 700));
        current = mirror.advanceAfterFeedback()!;
      }

      expect(verifiedMultiCard, isNotNull,
          reason: 'expected a depth 11+ round with targetIndex == 0');
      await _drain(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('H-02: Atomic round swap, synchronous lock, no ghost taps', () {
    testWidgets(
        'feedback shows transition lock bar and ignores taps without ghost-grading next round',
        (tester) async {
      await _setSurface(tester);
      final controller = _testController();
      final mirror = _mirrorEngine(controller);
      final round1 = mirror.start();

      await tester.pumpWidget(
        MaterialApp(
          home: RunScreen(
            controller: controller,
            isCaseRun: false,
            runRandomSeed: _seed,
          ),
        ),
      );

      // Rapid same-frame double-tap during question phase must grade once.
      await _pumpUntil(tester, find.text(_questionPrompt(round1)));
      final r1Correct = find.text(round1.choices[round1.correctIndex].value);
      await tester.ensureVisible(r1Correct);
      await tester.tap(r1Correct);
      await tester.tap(r1Correct);
      await tester.pump();
      mirror.showComplete();
      mirror.submitAnswer(round1.correctIndex);

      // Visual lock bar is visible and buffered-tap caption is gone.
      expect(find.byKey(const ValueKey('round-transition-lock-bar')),
          findsOneWidget);
      expect(find.text('INPUT LOCKED · NEXT ROUND'), findsOneWidget);
      expect(find.text('ANSWER BUFFERED'), findsNothing);

      // Tap choices repeatedly during the locked 650 ms feedback window.
      final wrongIdx = (round1.correctIndex + 1) % round1.choices.length;
      await tester.tap(find.text(round1.choices[wrongIdx].value));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text(round1.choices[wrongIdx].value));
      await tester.pump(const Duration(milliseconds: 500));

      final round2 = mirror.advanceAfterFeedback()!;
      await _pumpUntil(tester, find.text(_questionPrompt(round2)));

      // Round 2 must still await player input with all 3 shields intact
      // (no ghost-tap auto-grading against round 2's shuffled choices).
      expect(find.text(_questionPrompt(round2)), findsOneWidget);
      expect(_hearts(tester), 3);
      expect(find.byKey(const ValueKey('round-transition-lock-bar')),
          findsNothing);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('Known Issue #2: 3-second post-breach resume countdown', () {
    testWidgets(
        'SIGNAL LOST repair shows 3 -> 2 -> 1 countdown before next stimulus',
        (tester) async {
      await _setSurface(tester);
      final controller = _testController(
        const GameState(directorsAccess: true),
      );
      final mirror = _mirrorEngine(controller);
      var current = mirror.start();

      await tester.pumpWidget(
        MaterialApp(
          home: RunScreen(
            controller: controller,
            isCaseRun: false,
            runRandomSeed: _seed,
          ),
        ),
      );

      // Lose all starting shields to trigger SIGNAL LOST breach modal.
      for (var miss = 0; miss < controller.state.shieldCount; miss++) {
        final wrongIdx = (current.correctIndex + 1) % current.choices.length;
        await _answerRound(tester, current, wrongIdx);
        mirror.showComplete();
        mirror.submitAnswer(wrongIdx);
        await tester.pump(const Duration(milliseconds: 700));
        final next = mirror.advanceAfterFeedback();
        if (next != null) current = next;
      }

      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('SIGNAL LOST'), findsOneWidget);

      await tester.tap(find.text('CONTINUE — FREE'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const ValueKey('breach-resume-countdown')),
          findsOneWidget);
      expect(find.text('SIGNAL RESTORED'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('breach-countdown-value'))).data,
        '3',
      );
      expect(find.byType(StimulusCard), findsNothing);

      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('breach-countdown-value'))).data,
        '2',
      );
      expect(find.byType(StimulusCard), findsNothing);

      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('breach-countdown-value'))).data,
        '1',
      );
      expect(find.byType(StimulusCard), findsNothing);

      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('breach-resume-countdown')),
          findsNothing);
      expect(find.byType(StimulusCard), findsOneWidget);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'breach countdown unpauses when OS lifecycle resumes after rewarded ad pops modal',
        (tester) async {
      await _setSurface(tester);
      final adCompleter = Completer<bool>();
      final ads = _DelayedRewardedAdGateway()..pending = adCompleter;
      final controller = _testController()..adGateway = ads;
      final mirror = _mirrorEngine(controller);
      var current = mirror.start();

      await tester.pumpWidget(
        MaterialApp(
          home: RunScreen(
            controller: controller,
            isCaseRun: false,
            runRandomSeed: _seed,
          ),
        ),
      );

      for (var miss = 0; miss < controller.state.shieldCount; miss++) {
        final wrongIdx = (current.correctIndex + 1) % current.choices.length;
        await _answerRound(tester, current, wrongIdx);
        mirror.showComplete();
        mirror.submitAnswer(wrongIdx);
        await tester.pump(const Duration(milliseconds: 700));
        final next = mirror.advanceAfterFeedback();
        if (next != null) current = next;
      }

      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('SIGNAL LOST'), findsOneWidget);

      // Launch rewarded ad, OS backgrounds the Flutter Activity for the ad.
      await tester.tap(find.text('WATCH TO REPAIR'));
      await tester.pump();
      await _sendLifecycle(tester, 'paused');

      // Reward completes and starts _runBreachCountdown (advancing _runToken)
      // BEFORE the OS delivers AppLifecycleState.resumed.
      adCompleter.complete(true);
      await tester.pump();

      // OS resumes: countdown must unpause and complete 3 -> 2 -> 1 -> card.
      await _sendLifecycle(tester, 'resumed');
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('breach-countdown-value'))).data,
        '3',
      );
      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('breach-countdown-value'))).data,
        '2',
      );
      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('breach-countdown-value'))).data,
        '1',
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('breach-resume-countdown')),
          findsNothing);
      expect(find.byType(StimulusCard), findsOneWidget);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('#5 / M-05: Audit Δ loop debouncing & dispose cleanup', () {
    testWidgets(
        'Audit Δ double-tap scores once, shows lock bar, and disposes cleanly mid-feedback',
        (tester) async {
      await _setSurface(tester);
      final controller = _testController();
      const auditSeed = 42;
      final round1 = generateAuditDeltaRound(math.Random(auditSeed));

      await tester.pumpWidget(
        MaterialApp(
          home: RunScreen(
            controller: controller,
            isCaseRun: false,
            caseMode: CaseMode.auditDelta,
            auditRandomSeed: auditSeed,
            auditRoundCount: 2,
          ),
        ),
      );

      // Before (1000 ms) -> After (1000 ms) -> Question.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pump(const Duration(milliseconds: 1000));
      expect(find.text('WHAT CHANGED?'), findsOneWidget);

      // Rapid double-tap on the correct attribute during question phase.
      final target = find.text(auditAttributeLabel(round1.changedAttribute));
      await tester.tap(target);
      await tester.tap(target);
      await tester.pump();

      expect(find.byKey(const ValueKey('round-transition-lock-bar')),
          findsOneWidget);
      expect(find.text('AUDIT Δ · ROUND 1/2'), findsOneWidget);
      expect(find.text('✓ 1/2'), findsOneWidget);

      // Dispose mid-feedback: all pending timers must cancel without error
      // and without banking an incomplete session.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
      expect(controller.state.runsCompleted, 0);
      expect(tester.takeException(), isNull);
    });
  });
}
