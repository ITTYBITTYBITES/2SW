// PR-A regressions: Economy, Navigation & Double-Tap Guards.
//
// Covers:
//  - C-01: Daily Case reward farming prevention (HubScreen, RunScreen,
//          AppController.runConfig / finishRun).
//  - C-02: Zero-answer bank farm rejection on immediate EXIT
//          (RunScreen._onExit / _finishRun, AppController.finishRun).
//  - H-03: Modal double-tap & in-flight guards (showDebrief free/rewarded
//          Double-XP, showBreachRepair, AppController.applyDoubleXp) plus
//          calm-monetization rewarded callback signaling.
//  - H-04: MainShell._startRun navigation double-tap guard and
//          covered-route freeze in RunScreen.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/ad_service.dart';
import 'package:second_witness/core/daily_case.dart';
import 'package:second_witness/core/game_state.dart';
import 'package:second_witness/core/leaderboard_service.dart';
import 'package:second_witness/core/round_factory.dart';
import 'package:second_witness/core/run_engine.dart';
import 'package:second_witness/data/case_mode.dart';
import 'package:second_witness/main.dart';
import 'package:second_witness/screens/hub_screen.dart';
import 'package:second_witness/screens/run_modals.dart';
import 'package:second_witness/screens/run_screen.dart';
import 'package:second_witness/state/app_controller.dart';

const int _seed = 20251229;

AppController _testController([GameState state = const GameState()]) =>
    AppController()
      ..testState = state
      ..adGateway = NoOpAdGateway()
      ..leaderboardGateway = NoOpLeaderboardGateway();

/// Controllable rewarded ad gateway for testing concurrent double-taps.
class _ControllableAdGateway extends NoOpAdGateway {
  int rewardedCalls = 0;
  Completer<bool>? pendingRewarded;

  @override
  Future<bool> showRewarded(RewardedSurface surface) {
    rewardedCalls++;
    final completer = pendingRewarded ?? (Completer<bool>()..complete(true));
    return completer.future;
  }
}

/// Controller whose applyDoubleXp can be held in flight for double-tap tests.
class _ControllableDoubleXpController extends AppController {
  int doubleXpCalls = 0;
  Completer<int>? pendingDoubleXp;

  _ControllableDoubleXpController({
    GameState state = const GameState(),
    AdGateway? ads,
  }) {
    testState = state;
    adGateway = ads ?? NoOpAdGateway();
    leaderboardGateway = NoOpLeaderboardGateway();
  }

  @override
  Future<int> applyDoubleXp(int runXpEarned) {
    doubleXpCalls++;
    final completer = pendingDoubleXp;
    if (completer != null) return completer.future;
    return super.applyDoubleXp(runXpEarned);
  }
}

const RunResult _sampleResult = RunResult(
  maxDepth: 12,
  correct: 10,
  shown: 12,
  bestStreak: 8,
  distance: 1000,
  xpEarned: 100,
  zeroBlink: false,
  caseCleared: false,
  attributeOutcomes: {},
);

Future<void> _setSurface(WidgetTester tester,
    [Size size = const Size(420, 1000)]) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });
}

Future<void> _drain(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

int _hearts(WidgetTester tester) {
  final finder = find.textContaining('♥');
  expect(finder, findsWidgets);
  final data = tester.widget<Text>(finder.last).data ?? '';
  return '♥'.allMatches(data).length;
}

String _questionPrompt(Round round) {
  final label = switch (round.questionAttribute) {
    Attribute.color => 'COLOUR',
    Attribute.shape => 'SHAPE',
    Attribute.direction => 'DIRECTION',
  };
  return 'WHAT $label WAS THE CARD?';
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
  group('C-01: Daily Case reward farming guards', () {
    test('runConfig disables case evaluator once today is already claimed', () {
      final fresh = _testController();
      expect(fresh.dailyAvailable, isTrue);
      final openConfig = fresh.runConfig(isCaseRun: true);
      expect(openConfig.isCaseRun, isTrue);
      expect(openConfig.caseCheck, isNotNull);

      final claimed = _testController(
        GameState(lastDailyClaim: utcDayKey(DateTime.now())),
      );
      expect(claimed.dailyAvailable, isFalse);
      final blockedConfig = claimed.runConfig(isCaseRun: true);
      expect(blockedConfig.isCaseRun, isFalse);
      expect(blockedConfig.caseCheck, isNull);
    });

    test('finishRun ignores duplicate caseCleared on the same UTC day',
        () async {
      final controller = _testController(
        const GameState(bestDepth: 50),
      );
      const clearedRun = RunResult(
        maxDepth: 12,
        correct: 10,
        shown: 12,
        bestStreak: 6,
        distance: 1000,
        xpEarned: 100,
        zeroBlink: false,
        caseCleared: true,
        attributeOutcomes: {},
      );

      final firstGift = await controller.finishRun(clearedRun);
      expect(firstGift, isNotNull);
      expect(controller.state.casesCleared, 1);
      expect(controller.state.dailyDoubleNextRun, isTrue);
      expect(controller.dailyAvailable, isFalse);

      // Consume the armed daily double as RUN AGAIN would.
      final replayConfig = controller.runConfig(isCaseRun: true);
      expect(replayConfig.isCaseRun, isFalse);
      expect(replayConfig.caseCheck, isNull);
      expect(replayConfig.multiplier, 2);
      expect(controller.state.dailyDoubleNextRun, isFalse);

      final xpBeforeSecond = controller.state.xp;
      final coinsBeforeSecond = controller.state.coins;

      // Even if a crafted RunResult claims caseCleared: true again today,
      // finishRun must not grant case XP, case beans, case pack, or re-arm 2x.
      await controller.finishRun(clearedRun);
      expect(controller.state.casesCleared, 1);
      expect(controller.state.dailyDoubleNextRun, isFalse);
      expect(controller.state.xp - xpBeforeSecond, clearedRun.xpEarned);
      expect(controller.state.coins - coinsBeforeSecond, 10);
    });

    testWidgets(
        'HubScreen blocks Daily Case card and ENTER when dailyAvailable is false',
        (tester) async {
      await _setSurface(tester);
      final controller = _testController(
        GameState(lastDailyClaim: utcDayKey(DateTime.now())),
      );
      var launchCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: HubScreen(
            controller: controller,
            caseMode: CaseMode.dailyCase,
            onStartRun: ({required mode, required isCaseRun}) => launchCount++,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('CLAIMED'), findsOneWidget);
      expect(find.text('DAILY CASE CLAIMED'), findsOneWidget);

      await tester.tap(find.text('DAILY ${controller.todaysCase.id}'));
      await tester.pump();
      await tester.ensureVisible(find.text('DAILY CASE CLAIMED'));
      await tester.tap(find.text('DAILY CASE CLAIMED'));
      await tester.pump();

      expect(launchCount, 0);
      await _drain(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'RunScreen resolves claimed or non-case dailyCase launch to standard mode',
        (tester) async {
      await _setSurface(tester);
      final controller = _testController(
        GameState(lastDailyClaim: utcDayKey(DateTime.now())),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: RunScreen(
            controller: controller,
            isCaseRun: true,
            caseMode: CaseMode.dailyCase,
            runRandomSeed: _seed,
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('CASE #'), findsNothing);
      await _drain(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('C-02: Zero-answer bank farm rejection on EXIT', () {
    test('finishRun rejects shown == 0 with zero economy or streak mutation',
        () async {
      final controller = _testController();
      const emptyRun = RunResult(
        maxDepth: 1,
        correct: 0,
        shown: 0,
        bestStreak: 0,
        distance: 0,
        xpEarned: 0,
        zeroBlink: false,
        caseCleared: false,
        attributeOutcomes: {},
      );

      final gift = await controller.finishRun(emptyRun, bonusCoins: 50);
      expect(gift, isNull);
      expect(controller.state.coins, 0);
      expect(controller.state.runsCompleted, 0);
      expect(controller.state.dailyStreakDays, 0);
      expect(controller.state.xp, 0);
      expect(controller.state.punchcard, const {'season': '2026-01', 'stamps': 0});
    });

    testWidgets('immediate EXIT with zero attempts pops to Hub without banking',
        (tester) async {
      await _setSurface(tester);
      final controller = _testController();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => RunScreen(
                      controller: controller,
                      isCaseRun: false,
                      runRandomSeed: _seed,
                    ),
                  ),
                ),
                child: const Text('LAUNCH'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('LAUNCH'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('← EXIT'), findsOneWidget);

      await tester.tap(find.text('← EXIT'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('DEBRIEF — RUN COMPLETE'), findsNothing);
      expect(find.text('LAUNCH'), findsOneWidget);
      expect(controller.state.coins, 0);
      expect(controller.state.runsCompleted, 0);
      expect(controller.state.dailyStreakDays, 0);
      expect(controller.state.punchcard, const {'season': '2026-01', 'stamps': 0});

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('H-03: Modal double-tap & applyDoubleXp in-flight guards', () {
    test('concurrent applyDoubleXp calls credit XP only once and reset guard',
        () async {
      final controller = _testController();
      await Future.wait([
        controller.applyDoubleXp(100),
        controller.applyDoubleXp(100),
      ]);
      expect(controller.state.xp, 100);

      // Guard must reset after completion so a later run can still apply 2x.
      await controller.applyDoubleXp(50);
      expect(controller.state.xp, 150);
    });

    testWidgets(
        'showDebrief rewarded Double-XP double-tap fires one ad and one grant',
        (tester) async {
      await _setSurface(tester, const Size(800, 900));
      final adCompleter = Completer<bool>();
      final ads = _ControllableAdGateway()..pendingRewarded = adCompleter;
      final controller = _ControllableDoubleXpController(ads: ads);
      var rewardedCallbackCount = 0;
      DebriefAction? returnedAction;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  returnedAction = await showDebrief(
                    context,
                    controller: controller,
                    result: _sampleResult,
                    runMultiplier: 1,
                    isCaseRun: false,
                    onRewardedAdShown: () => rewardedCallbackCount++,
                  );
                },
                child: const Text('OPEN DEBRIEF'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN DEBRIEF'));
      await tester.pumpAndSettle();

      // Same-frame rapid double-tap before rebuild, then another tap while
      // the ad is still in flight.
      await tester.tap(find.text('WATCH TO DOUBLE XP'));
      await tester.tap(find.text('WATCH TO DOUBLE XP'));
      await tester.pump();
      await tester.tap(find.text('WATCH TO DOUBLE XP'));
      await tester.pump();

      expect(ads.rewardedCalls, 1);
      expect(controller.doubleXpCalls, 0);

      adCompleter.complete(true);
      await tester.pumpAndSettle();

      expect(ads.rewardedCalls, 1);
      expect(controller.doubleXpCalls, 1);
      expect(rewardedCallbackCount, 1);
      expect(controller.state.xp, _sampleResult.xpEarned);
      expect(returnedAction, DebriefAction.runAgain);
      expect(find.text('OPEN DEBRIEF'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'showDebrief free Double-XP double-tap credits XP only once',
        (tester) async {
      await _setSurface(tester, const Size(800, 900));
      final xpCompleter = Completer<int>();
      final controller = _ControllableDoubleXpController(
        state: const GameState(directorsAccess: true),
      )..pendingDoubleXp = xpCompleter;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showDebrief(
                  context,
                  controller: controller,
                  result: _sampleResult,
                  runMultiplier: 1,
                  isCaseRun: false,
                ),
                child: const Text('OPEN DEBRIEF'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN DEBRIEF'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('DOUBLE XP — FREE'));
      await tester.tap(find.text('DOUBLE XP — FREE'));
      await tester.pump();
      await tester.tap(find.text('DOUBLE XP — FREE'));
      await tester.pump();

      expect(controller.doubleXpCalls, 1);

      xpCompleter.complete(0);
      await tester.pumpAndSettle();
      expect(controller.doubleXpCalls, 1);
      expect(find.text('OPEN DEBRIEF'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'showBreachRepair double-tap launches one ad and resets on failure',
        (tester) async {
      await _setSurface(tester, const Size(800, 900));
      final adCompleter = Completer<bool>();
      final ads = _ControllableAdGateway()..pendingRewarded = adCompleter;
      final controller = _ControllableDoubleXpController(ads: ads);
      bool? repaired;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  repaired = await showBreachRepair(
                    context,
                    controller: controller,
                  );
                },
                child: const Text('OPEN BREACH'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN BREACH'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('WATCH TO REPAIR'));
      await tester.tap(find.text('WATCH TO REPAIR'));
      await tester.pump();
      await tester.tap(find.text('WATCH TO REPAIR'));
      await tester.pump();
      expect(ads.rewardedCalls, 1);

      // Ad unavailable: guard must reset so END RUN becomes tappable again.
      adCompleter.complete(false);
      await tester.pumpAndSettle();
      expect(find.text('SIGNAL LOST'), findsOneWidget);

      await tester.tap(find.text('END RUN'));
      await tester.pumpAndSettle();
      expect(repaired, isFalse);
      expect(find.text('OPEN BREACH'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('H-04: Navigation double-tap & covered-route freeze', () {
    testWidgets('MainShell double-tap on ENTER pushes only one RunScreen',
        (tester) async {
      await _setSurface(tester, const Size(420, 900));
      final controller = _testController();

      await tester.pumpWidget(
        MaterialApp(
          home: MainShell(controller: controller),
        ),
      );
      await tester.pump();

      final enter = find.text('ENTER THE TUNNEL  ▶');
      await tester.ensureVisible(enter);
      // Double-tap before transition completes.
      await tester.tap(enter);
      await tester.tap(enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byType(RunScreen), findsOneWidget);

      // Single EXIT returns directly to MainShell (proving no duplicate
      // RunScreen was stacked underneath) and resets the in-flight guard.
      await tester.tap(find.text('← EXIT'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(RunScreen), findsNothing);
      expect(find.text('ENTER THE TUNNEL  ▶'), findsOneWidget);

      // Guard reset: can launch a new run cleanly.
      await tester.tap(find.text('ENTER THE TUNNEL  ▶'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(RunScreen), findsOneWidget);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'covered RunScreen freezes round timers until covering route pops',
        (tester) async {
      await _setSurface(tester);
      final controller = _testController();
      final mirror = RunEngine(
        rng: math.Random(_seed),
        startingShields: controller.state.shieldCount,
        rankSpeedOffset: controller.state.speedOffset,
      );
      final round1 = mirror.start();
      final navKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          home: RunScreen(
            controller: controller,
            isCaseRun: false,
            runRandomSeed: _seed,
          ),
        ),
      );
      await _pumpUntil(tester, find.text(_questionPrompt(round1)));
      expect(_hearts(tester), 3);

      // Push an opaque route on top of the active RunScreen.
      navKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(
            body: Center(child: Text('COVERING ROUTE')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('COVERING ROUTE'), findsOneWidget);

      // Six seconds while covered: no answer-window timeout may occur.
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
      }

      // Pop the covering route and verify the round is intact.
      expect(find.text('COVERING ROUTE'), findsOneWidget);
      Navigator.of(tester.element(find.text('COVERING ROUTE'))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(find.text('COVERING ROUTE'), findsNothing);
      expect(_hearts(tester), 3);
      expect(find.text(_questionPrompt(round1)), findsOneWidget);

      // Once uncovered, the resumed answer window expires normally.
      final window = round1.answerWindowSeconds + 1.0;
      await tester.pump(Duration(milliseconds: (window * 1000).round()));
      await tester.pump();
      expect(_hearts(tester), 2);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });
  });
}
