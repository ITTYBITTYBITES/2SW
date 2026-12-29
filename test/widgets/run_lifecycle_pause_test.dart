// P1 lifecycle regressions — the OS background must not cost a heart.
//
// Before this pass the run screen's phase waits were plain timers, so a
// notification shade pull, the app switcher or a phone call kept the
// answer window counting down and the player came back to a lost
// shield. `_RunScreenState` registers an `AppLifecycleListener` that freezes
// every phase wait whenever the app leaves the foreground (inactive /
// hidden / paused / detached) and resumes them on return (guarded by
// `_runToken`, so a round that was overtaken while the app was away is
// never resumed).
//
// Lifecycle events are delivered the way the platform delivers them — a
// `flutter/lifecycle` platform message — rather than by calling binding
// internals, so these cases exercise the real dispatch path.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/ad_service.dart';
import 'package:second_witness/core/leaderboard_service.dart';
import 'package:second_witness/core/round_factory.dart';
import 'package:second_witness/core/run_engine.dart';
import 'package:second_witness/screens/run_screen.dart';
import 'package:second_witness/state/app_controller.dart';

/// Deterministic round seed shared by the screen and the test mirror.
const int _seed = 20251229;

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

Future<void> _setSurface(WidgetTester tester) async {
  // Tall phone surface: the Ahem test font is much wider than Inter, so
  // the run column needs headroom.
  await tester.binding.setSurfaceSize(const Size(420, 1000));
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

void main() {
  testWidgets('backgrounding freezes the answer window: no heart lost',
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

    // Six seconds away: with the round frozen this can never time the
    // answer window out (pre-fix the shield was gone here).
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(_hearts(tester), 2, reason: 'the away window must not cost a heart');
    expect(find.text('SIGNAL LOST'), findsNothing);
    expect(find.text(_questionPrompt(round3)), findsOneWidget,
        reason: 'the question must still be live on return');

    // Back in the foreground: the round continues where it left off.
    await _lifecycle(tester, 'resumed');
    expect(_hearts(tester), 2);
    expect(find.text(_questionPrompt(round3)), findsOneWidget);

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

    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text(_questionPrompt(round1)), findsNothing,
        reason: 'memorize must not elapse while the app is away');
    expect(_hearts(tester), 3);

    await _lifecycle(tester, 'resumed');
    await _pumpToQuestion(tester, round1);
    expect(_hearts(tester), 3);

    await _drain(tester);
    expect(tester.takeException(), isNull);
  });
}
