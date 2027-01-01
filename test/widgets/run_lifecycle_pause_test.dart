// P1 lifecycle regressions — OS focus loss freezes the round and requires
// explicit RESUME, without costing a heart or triggering duplicate overlays.
//
// `_RunScreenState` registers an `AppLifecycleListener` that freezes
// every phase wait whenever an active round loses focus (`inactive`,
// `hidden`, `paused`, `detached`) and presents a `PAUSED` / `RESUME`
// overlay instead of auto-resuming on `resumed`. Tapping `RESUME`
// restores the monotonic round timer without counting paused duration and
// arms a ~350 ms post-resume tap guard so stray taps never register as a
// bad guess or flash `SIGNAL LOST`.
//
// Lifecycle events are delivered the way the platform delivers them — a
// `flutter/lifecycle` platform message — rather than by calling binding
// internals, so these cases exercise the real dispatch path.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/ad_service.dart';
import 'package:second_witness/core/leaderboard_service.dart';
import 'package:second_witness/core/round_factory.dart';
import 'package:second_witness/core/run_engine.dart';
import 'package:second_witness/data/case_mode.dart';
import 'package:second_witness/data/dead_drop.dart';
import 'package:second_witness/screens/run_screen.dart';
import 'package:second_witness/state/app_controller.dart';
import 'package:second_witness/widgets/stimulus_card.dart';

/// Deterministic round seed shared by the screen and the test mirror.
const int _seed = 20251229;

class _DelayedRewardedAdGateway extends NoOpAdGateway {
  Completer<bool>? pending;

  @override
  Future<bool> showRewarded(RewardedSurface surface) {
    final c = pending ?? (Completer<bool>()..complete(true));
    return c.future;
  }
}

AppController _testController() => AppController()
  ..adGateway = NoOpAdGateway()
  ..leaderboardGateway = NoOpLeaderboardGateway();

/// Mirror of the RunScreen's engine (same seed + same config), so the
/// test knows each round's choices and correct answer without reaching
/// into the screen's private state.
RunEngine _mirrorEngine(AppController controller) => RunEngine(
      rng: math.Random(_seed),
      startingShields: controller.state.shieldCount,
      rankSpeedOffset: controller.state.speedOffset,
    );

Widget _harness(AppController controller) {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => RunScreen(
                  controller: controller,
                  isCaseRun: false,
                  runRandomSeed: _seed,
                ),
              ),
            ),
            child: const Text('ENTER THE TUNNEL'),
          ),
        ),
      ),
    ),
  );
}

Future<void> _setSurface(WidgetTester tester,
    [Size size = const Size(420, 1000)]) async {
  // Tall phone surface: the Ahem test font is much wider than Inter, so
  // the run column needs headroom.
  await tester.binding.setSurfaceSize(size);
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });
}

/// Delivers an OS lifecycle change over the platform channel, exactly as
/// the engine does when the app is backgrounded or foregrounded.
///
/// The payload is the wire string (`AppLifecycleState.paused`), which is
/// what the engine sends; the framework rejects an unknown value with a
/// `FlutterError`, so a rename can never make these cases pass silently.
/// [state] is one of `resumed`, `inactive`, `hidden`, `paused`, `detached`.
Future<void> _lifecycle(WidgetTester tester, String state) async {
  final data =
      const StringCodec().encodeMessage('AppLifecycleState.$state');
  await tester.binding.defaultBinaryMessenger
      .handlePlatformMessage('flutter/lifecycle', data, (_) {});
  await tester.pump();
}

/// Hearts remaining, read straight off the HUD line ('♥ ♥ ♡').
int _hearts(WidgetTester tester) {
  final finder = find.textContaining('♥');
  expect(finder, findsOneWidget, reason: 'HUD hearts line');
  final data = tester.widget<Text>(finder).data ?? '';
  return '♥'.allMatches(data).length;
}

/// Pumps fake time in 100 ms steps until [finder] matches.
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

/// The question prompt shown for a single-card round.
String _questionPrompt(Round round) {
  final label = switch (round.questionAttribute) {
    Attribute.color => 'COLOUR',
    Attribute.shape => 'SHAPE',
    Attribute.direction => 'DIRECTION',
  };
  return 'WHAT $label WAS THE CARD?';
}

Future<void> _pumpToQuestion(WidgetTester tester, Round round) =>
    _pumpUntil(tester, find.text(_questionPrompt(round)));

/// Waits for [round]'s question phase and taps the choice at [index].
Future<void> _answerRound(
  WidgetTester tester,
  Round round,
  int index,
) async {
  await _pumpToQuestion(tester, round);
  final finder = find.text(round.choices[index].value);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _drain(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

Future<void> _openRun(WidgetTester tester) async {
  await tester.pump();
  await tester.tap(find.text('ENTER THE TUNNEL'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Plays two rounds (one miss, one hit) so the screen sits in round 3 at
/// depth 2 with one shield already lost and the answer window live.
Future<Round> _openLiveAnswerWindow(
  WidgetTester tester,
  RunEngine mirror,
) async {
  final round1 = mirror.currentRound!;
  final wrongIndex = (round1.correctIndex + 1) % round1.choices.length;
  await _answerRound(tester, round1, wrongIndex);
  mirror.showComplete();
  mirror.submitAnswer(wrongIndex);

  await tester.pump(const Duration(milliseconds: 700));
  final round2 = mirror.advanceAfterFeedback()!;
  await _answerRound(tester, round2, round2.correctIndex);
  mirror.showComplete();
  mirror.submitAnswer(round2.correctIndex);

  await tester.pump(const Duration(milliseconds: 700));
  final round3 = mirror.advanceAfterFeedback()!;
  await _pumpToQuestion(tester, round3);
  return round3;
}

/// Plays until only one shield remains and the next round's answer window
/// is live.
Future<Round> _openOneHeartLeftAnswerWindow(
  WidgetTester tester,
  RunEngine mirror,
) async {
  var current = mirror.currentRound!;
  final lossesNeeded = mirror.shields - 1;
  for (var i = 0; i < lossesNeeded; i++) {
    final wrongIdx = (current.correctIndex + 1) % current.choices.length;
    await _answerRound(tester, current, wrongIdx);
    mirror.showComplete();
    mirror.submitAnswer(wrongIdx);
    await tester.pump(const Duration(milliseconds: 700));
    current = mirror.advanceAfterFeedback()!;
  }
  await _pumpToQuestion(tester, current);
  return current;
}

void main() {
  testWidgets(
      'backgrounding freezes the answer window and requires explicit RESUME',
      (tester) async {
    await _setSurface(tester);
    final controller = _testController();
    final mirror = _mirrorEngine(controller);
    mirror.start();

    await tester.pumpWidget(_harness(controller));
    await _openRun(tester);
    final round3 = await _openLiveAnswerWindow(tester, mirror);
    expect(_hearts(tester), 2);

    // The player pulls the notification shade / switches apps mid-round.
    await _lifecycle(tester, 'paused');
    expect(find.text('PAUSED'), findsOneWidget);
    expect(find.text('RESUME'), findsOneWidget);

    // Six seconds away: with the round frozen this can never time the
    // answer window out (pre-fix the shield was gone here).
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(_hearts(tester), 2, reason: 'the away window must not cost a heart');
    expect(find.text('SIGNAL LOST'), findsNothing);
    expect(find.text(_questionPrompt(round3)), findsOneWidget,
        reason: 'the question must still be live on return');

    // Back in the foreground: PAUSED overlay stays up until RESUME is tapped.
    await _lifecycle(tester, 'resumed');
    expect(find.text('PAUSED'), findsOneWidget);
    expect(find.text('RESUME'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(_hearts(tester), 2);
    expect(find.text('PAUSED'), findsOneWidget);

    // Tapping RESUME dismisses the overlay and waits out the 350 ms guard.
    await tester.tap(find.text('RESUME'));
    await tester.pump();
    expect(find.text('PAUSED'), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));

    final answer = find.text(round3.choices[round3.correctIndex].value);
    await tester.ensureVisible(answer);
    await tester.tap(answer);
    await tester.pump();
    expect(_hearts(tester), 2, reason: 'a correct call after resume is scored');

    await _drain(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('backgrounding freezes the memorize phase without skipping it',
      (tester) async {
    await _setSurface(tester);
    final controller = _testController();
    final mirror = _mirrorEngine(controller);
    final round1 = mirror.start();

    await tester.pumpWidget(_harness(controller));
    await _openRun(tester);

    // Pause while the stimulus is still being memorized.
    expect(find.text(_questionPrompt(round1)), findsNothing);
    await _lifecycle(tester, 'paused');
    expect(find.text('PAUSED'), findsOneWidget);

    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text(_questionPrompt(round1)), findsNothing,
        reason: 'memorize must not elapse while the app is away');
    expect(_hearts(tester), 3);

    await _lifecycle(tester, 'resumed');
    expect(find.text('PAUSED'), findsOneWidget);
    await tester.tap(find.text('RESUME'));
    await tester.pump();
    expect(find.text('PAUSED'), findsNothing);

    await _pumpToQuestion(tester, round1);
    expect(_hearts(tester), 3);

    await _drain(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'inactive mid-round freezes timer, keeps PAUSED/RESUME across resumed, and arms post-resume tap guard without SIGNAL LOST',
      (tester) async {
    await _setSurface(tester);
    final controller = _testController();
    final mirror = _mirrorEngine(controller);
    mirror.start();

    await tester.pumpWidget(_harness(controller));
    await _openRun(tester);
    final lastHeartRound = await _openOneHeartLeftAnswerWindow(tester, mirror);
    expect(_hearts(tester), 1);

    // (a) Transient AppLifecycleState.inactive (e.g. heads-up notification)
    // immediately freezes the timer and shows PAUSED / RESUME with no heart lost.
    await _lifecycle(tester, 'inactive');
    expect(find.byKey(const ValueKey('run-paused-overlay')), findsOneWidget);
    expect(find.text('PAUSED'), findsOneWidget);
    expect(find.text('RESUME'), findsOneWidget);
    expect(find.text('EXIT'), findsOneWidget);

    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(_hearts(tester), 1, reason: 'inactive must freeze the round timer');
    expect(find.text('SIGNAL LOST'), findsNothing);

    // (b) Returning via resumed keeps the overlay up until RESUME is tapped.
    await _lifecycle(tester, 'resumed');
    expect(find.text('PAUSED'), findsOneWidget);
    expect(find.text('RESUME'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('PAUSED'), findsOneWidget);
    expect(_hearts(tester), 1);
    expect(find.text('SIGNAL LOST'), findsNothing);

    // (c) Tapping RESUME dismisses the overlay and arms the ~350 ms tap guard:
    // a stray wrong tap within 350 ms is ignored and does not flash SIGNAL LOST.
    await tester.tap(find.text('RESUME'));
    await tester.pump();
    expect(find.byKey(const ValueKey('run-paused-overlay')), findsNothing);
    expect(find.text('SIGNAL LOST'), findsNothing);

    final wrongIdx =
        (lastHeartRound.correctIndex + 1) % lastHeartRound.choices.length;
    final wrongChoice = find.text(lastHeartRound.choices[wrongIdx].value);
    await tester.ensureVisible(wrongChoice);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(wrongChoice);
    await tester.pump();
    expect(_hearts(tester), 1,
        reason: 'stray tap during post-resume tap guard must be ignored');
    expect(find.text('SIGNAL LOST'), findsNothing);

    // Once the 350 ms guard clears, tapping the right answer scores cleanly.
    await tester.pump(const Duration(milliseconds: 300));
    final correctChoice =
        find.text(lastHeartRound.choices[lastHeartRound.correctIndex].value);
    await tester.ensureVisible(correctChoice);
    await tester.tap(correctChoice);
    await tester.pump();
    expect(_hearts(tester), 1);
    expect(find.text('SIGNAL LOST'), findsNothing);

    await _drain(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'no duplicate PAUSED overlay over Exit modal, Breach Repair modal, or Debrief',
      (tester) async {
    await _setSurface(tester, const Size(520, 1000));
    final controller = _testController();
    final mirror = _mirrorEngine(controller);
    mirror.start();

    await tester.pumpWidget(_harness(controller));
    await _openRun(tester);
    final round3 = await _openLiveAnswerWindow(tester, mirror);
    expect(_hearts(tester), 2);

    // 1) Exit modal open: inactive/resumed must not stack PAUSED overlay.
    await tester.tap(find.text('← EXIT'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('ABANDON RUN?'), findsOneWidget);

    await _lifecycle(tester, 'inactive');
    expect(find.byKey(const ValueKey('run-paused-overlay')), findsNothing);
    await _lifecycle(tester, 'resumed');
    expect(find.byKey(const ValueKey('run-paused-overlay')), findsNothing);

    await tester.tap(find.text('STAY'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('ABANDON RUN?'), findsNothing);

    // Lose the remaining shields so Breach Repair (SIGNAL LOST) opens.
    var current = round3;
    while (true) {
      final wrongIdx = (current.correctIndex + 1) % current.choices.length;
      await _answerRound(tester, current, wrongIdx);
      mirror.showComplete();
      mirror.submitAnswer(wrongIdx);
      await tester.pump(const Duration(milliseconds: 700));
      final next = mirror.advanceAfterFeedback();
      if (next == null) break;
      current = next;
    }
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('SIGNAL LOST'), findsOneWidget);

    // 2) Breach Repair open: inactive/resumed must not stack PAUSED overlay.
    await _lifecycle(tester, 'inactive');
    expect(find.byKey(const ValueKey('run-paused-overlay')), findsNothing);
    await _lifecycle(tester, 'resumed');
    expect(find.byKey(const ValueKey('run-paused-overlay')), findsNothing);

    // Decline Breach Repair -> Debrief opens.
    await tester.tap(find.text('END RUN'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('DEBRIEF — RUN COMPLETE'), findsOneWidget);

    // 3) Debrief open: inactive/resumed must not stack PAUSED overlay.
    await _lifecycle(tester, 'inactive');
    expect(find.byKey(const ValueKey('run-paused-overlay')), findsNothing);
    await _lifecycle(tester, 'resumed');
    expect(find.byKey(const ValueKey('run-paused-overlay')), findsNothing);

    await _drain(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'EXIT on PAUSED overlay opens Abandon Run without duplicate overlays and STAY returns to PAUSED',
      (tester) async {
    await _setSurface(tester);
    final controller = _testController();
    final mirror = _mirrorEngine(controller);
    mirror.start();

    await tester.pumpWidget(_harness(controller));
    await _openRun(tester);
    await _openLiveAnswerWindow(tester, mirror);
    expect(_hearts(tester), 2);

    await _lifecycle(tester, 'inactive');
    await _lifecycle(tester, 'resumed');
    expect(find.text('PAUSED'), findsOneWidget);

    // Tapping EXIT on the PAUSED overlay hides PAUSED and shows ABANDON RUN?.
    await tester.tap(find.byKey(const ValueKey('run-paused-exit')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('ABANDON RUN?'), findsOneWidget);
    expect(find.byKey(const ValueKey('run-paused-overlay')), findsNothing);

    // STAY returns to PAUSED without unfreezing the round.
    await tester.tap(find.text('STAY'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('ABANDON RUN?'), findsNothing);
    expect(find.byKey(const ValueKey('run-paused-overlay')), findsOneWidget);

    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(_hearts(tester), 2);

    await _drain(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'inactive during post-breach countdown freezes countdown until RESUME',
      (tester) async {
    await _setSurface(tester);
    final ads = _DelayedRewardedAdGateway()
      ..pending = (Completer<bool>()..complete(true));
    final controller = _testController()..adGateway = ads;
    final mirror = _mirrorEngine(controller);
    var current = mirror.start();

    await tester.pumpWidget(_harness(controller));
    await _openRun(tester);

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
    await tester.tap(find.text('WATCH TO REPAIR'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('breach-countdown-value'))).data,
      '3',
    );

    // Focus loss mid-countdown freezes at 3 and requires RESUME.
    await _lifecycle(tester, 'inactive');
    expect(find.text('PAUSED'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('breach-countdown-value'))).data,
      '3',
    );

    await _lifecycle(tester, 'resumed');
    expect(find.text('PAUSED'), findsOneWidget);
    await tester.tap(find.text('RESUME'));
    await tester.pump();
    expect(find.text('PAUSED'), findsNothing);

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
    expect(find.byType(StimulusCard), findsOneWidget);

    await _drain(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'inactive during Dead Drop recall freezes recall timer and arms tap guard on RESUME',
      (tester) async {
    await _setSurface(tester);
    final controller = _testController();
    const deadDropSeed = 11;
    final sequence = generateDeadDropSequence(
      math.Random(deadDropSeed),
      deadDropLengthForRound(0),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: RunScreen(
          controller: controller,
          isCaseRun: false,
          caseMode: CaseMode.deadDrop,
          deadDropRandomSeed: deadDropSeed,
          deadDropRoundCount: 1,
        ),
      ),
    );

    await _pumpUntil(tester, find.text('REPEAT THE SEQUENCE'));

    await _lifecycle(tester, 'inactive');
    expect(find.text('PAUSED'), findsOneWidget);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('SIGNAL LOST'), findsNothing);

    await _lifecycle(tester, 'resumed');
    expect(find.text('PAUSED'), findsOneWidget);

    await tester.tap(find.text('RESUME'));
    await tester.pump();
    expect(find.text('PAUSED'), findsNothing);

    // Stray wrong pad tap during the 350 ms guard is ignored.
    final wrongPad = (sequence.first + 1) % deadDropPads.length;
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(ValueKey('dead-drop-pad-$wrongPad')));
    await tester.pump();
    expect(find.text('SIGNAL LOST'), findsNothing);

    // After 350 ms guard, completing the sequence succeeds cleanly.
    await tester.pump(const Duration(milliseconds: 300));
    for (final step in sequence) {
      await tester.tap(find.byKey(ValueKey('dead-drop-pad-$step')));
      await tester.pump();
    }
    expect(find.text('DROP RECEIVED'), findsOneWidget);

    await _drain(tester);
    expect(tester.takeException(), isNull);
  });
}
