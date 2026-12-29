// Phase 1 regressions — exit-modal freeze & deterministic exit.
//
// Covers: the exit confirmation modal (opened at depth > 1 after a
// shield was lost) freezes the round so no heart is lost behind the
// dialog, cancelling it resumes the round cleanly with no penalty for
// the paused window, and confirming it performs ONE deterministic pop
// back to the Hub with the controls immediately responsive again.

import 'dart:math' as math;

import 'package:flutter/material.dart';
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

/// Hub stand-in: ENTER pushes the RunScreen, HUB CONTROL proves the
/// route underneath is live again after the run pops.
Widget _harness(AppController controller, {required VoidCallback onHubControl}) {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ElevatedButton(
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
              ElevatedButton(
                onPressed: onHubControl,
                child: const Text('HUB CONTROL'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<void> _setSurface(WidgetTester tester) async {
  // Tall phone surface: the Ahem test font is much wider than Inter,
  // so the run column needs headroom for the prompt to stay on one
  // line-free measurement (the screen itself scrolls when it does not).
  await tester.binding.setSurfaceSize(const Size(420, 1000));
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });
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

/// The question prompt shown for a single-card round ('WHAT COLOUR WAS
/// THE CARD?', ...). Waiting on it (rather than on a choice label —
/// arrows also appear on the stimulus card) pins the question phase.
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

/// Opens the run and plays two rounds so the screen sits in round 3 at
/// depth 2 with one shield already lost — the exact state that gates
/// the exit confirmation modal — with the round's answer window live.
Future<Round> _openExitGate(WidgetTester tester, RunEngine mirror) async {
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
  // Wait for round 3's question so the answer window is counting down.
  await _pumpToQuestion(tester, round3);
  return round3;
}

void main() {
  testWidgets('exit modal freezes the round: no heart lost behind it',
      (tester) async {
    await _setSurface(tester);
    final controller = _testController();
    final mirror = _mirrorEngine(controller);
    mirror.start();

    await tester.pumpWidget(_harness(controller, onHubControl: () {}));
    await tester.pump();
    await tester.tap(find.text('ENTER THE TUNNEL'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await _openExitGate(tester, mirror);
    expect(_hearts(tester), 2);

    await tester.tap(find.text('← EXIT'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('ABANDON RUN?'), findsOneWidget);

    // Six seconds behind the dialog: with the round frozen this can
    // never cost a shield (pre-fix the answer window timed out here).
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(_hearts(tester), 2);
    expect(find.text('SIGNAL LOST'), findsNothing);
    expect(find.text('ABANDON RUN?'), findsOneWidget);

    await _drain(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancelling the modal resumes the round cleanly',
      (tester) async {
    await _setSurface(tester);
    final controller = _testController();
    final mirror = _mirrorEngine(controller);
    mirror.start();

    await tester.pumpWidget(_harness(controller, onHubControl: () {}));
    await tester.pump();
    await tester.tap(find.text('ENTER THE TUNNEL'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final round3 = await _openExitGate(tester, mirror);
    expect(_hearts(tester), 2);

    await tester.tap(find.text('← EXIT'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('ABANDON RUN?'), findsOneWidget);

    await tester.tap(find.text('STAY'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Nothing was lost while the modal was open, and the run continued
    // where it was paused.
    expect(find.text('ABANDON RUN?'), findsNothing);
    expect(_hearts(tester), 2);
    expect(find.text('← EXIT'), findsOneWidget);

    // The resumed round still owns its answer window: a real timeout
    // lands normally (proving the round was not left frozen).
    final window = round3.answerWindowSeconds + 1.0;
    await tester.pump(Duration(milliseconds: (window * 1000).round()));
    await tester.pump();
    expect(_hearts(tester), 1);
    expect(find.text('← EXIT'), findsOneWidget);

    await _drain(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('confirming exit pops once back to the Hub, controls live',
      (tester) async {
    await _setSurface(tester);
    final controller = _testController();
    final mirror = _mirrorEngine(controller);
    mirror.start();
    var hubTaps = 0;

    await tester.pumpWidget(
      _harness(controller, onHubControl: () => hubTaps++),
    );
    await tester.pump();
    await tester.tap(find.text('ENTER THE TUNNEL'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await _openExitGate(tester, mirror);

    await tester.tap(find.text('← EXIT'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('ABANDON RUN?'), findsOneWidget);

    await tester.tap(find.text('ABANDON RUN'));
    // Dialog exit animation, then the single route pop it triggers.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // Exactly one pop: the run screen is gone, no debrief/gift sheet is
    // stacked above the Hub.
    expect(find.text('← EXIT'), findsNothing);
    expect(find.text('DEBRIEF — RUN COMPLETE'), findsNothing);
    expect(find.text('HUB CONTROL'), findsOneWidget);

    // Controls are immediately responsive.
    await tester.tap(find.text('HUB CONTROL'));
    await tester.pump();
    expect(hubTaps, 1);

    // And the Hub can launch a fresh run straight away.
    await tester.tap(find.text('ENTER THE TUNNEL'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('← EXIT'), findsOneWidget);

    await _drain(tester);
    expect(tester.takeException(), isNull);
  });
}
