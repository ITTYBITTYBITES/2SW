// PR-D regressions: Ad Dismissal & Lifecycle Token Sync.
//
// Covers:
//  - C-03: AdDismissalTracker resolves interstitials and rewarded ads strictly
//          on ad dismissal (never on show-start or early reward-earned);
//          AppController.withBgmDuckedForAd keeps BGM ducked until dismissal,
//          reference-counts nested calls, and restores on throw.
//  - H-06: Double-XP rewarded flow never presents GiftSheet or starts a
//          replayed run while the app is still paused behind an ad, and
//          reconciles _lifecycleToken / _routeCoveredToken / _timersPaused
//          across both breach-decline and Double-XP replay transitions so
//          subsequent rounds never freeze.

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
import 'package:second_witness/screens/run_modals.dart';
import 'package:second_witness/screens/run_screen.dart';
import 'package:second_witness/services/ad_service.dart';
import 'package:second_witness/state/app_controller.dart';
import 'package:second_witness/widgets/gift_sheet.dart';

class _ControlledAdGateway extends NoOpAdGateway {
  Completer<bool> rewardedCompleter = Completer<bool>();
  bool throwOnRewarded = false;
  int rewardedCalls = 0;

  @override
  Future<bool> showRewarded(RewardedSurface surface) {
    rewardedCalls++;
    if (throwOnRewarded) {
      return Future<bool>.error(StateError('plugin failure'));
    }
    return rewardedCompleter.future;
  }
}

class _GiftController extends AppController {
  final GiftSheetData? giftToReturn;

  _GiftController({
    GameState state = const GameState(),
    AdGateway? ads,
    this.giftToReturn,
  }) {
    testState = state;
    adGateway = ads ?? NoOpAdGateway();
    leaderboardGateway = NoOpLeaderboardGateway();
  }

  @override
  Future<GiftSheetData?> finishRun(
    RunResult result, {
    int bonusCoins = 0,
    bool countsTowardBestDepth = true,
  }) async {
    await super.finishRun(
      result,
      bonusCoins: bonusCoins,
      countsTowardBestDepth: countsTowardBestDepth,
    );
    return giftToReturn;
  }
}

Future<void> _sendLifecycle(WidgetTester tester, String state) async {
  final data = const StringCodec().encodeMessage('AppLifecycleState.$state');
  await tester.binding.defaultBinaryMessenger
      .handlePlatformMessage('flutter/lifecycle', data, (_) {});
  await tester.pump();
}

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

String _questionPrompt(Round round) {
  final label = switch (round.questionAttribute) {
    Attribute.color => 'COLOUR',
    Attribute.shape => 'SHAPE',
    Attribute.direction => 'DIRECTION',
  };
  return 'WHAT $label WAS THE CARD?';
}

Future<void> _answerRound(
  WidgetTester tester,
  Round round,
  int index,
) async {
  await _pumpUntil(tester, find.text(_questionPrompt(round)));
  final finder = find.text(round.choices[index].value);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
}

void main() {
  group('C-03: AdDismissalTracker & BGM un-ducking alignment', () {
    test('interstitial resolves only on dismissal or failure, not show-start',
        () async {
      final tracker = AdDismissalTracker(isRewarded: false);
      tracker.markShowed();
      expect(tracker.showed, isTrue);
      expect(tracker.isCompleted, isFalse);

      tracker.completeOnDismiss();
      expect(tracker.isCompleted, isTrue);
      expect(await tracker.future, isTrue);

      final failed = AdDismissalTracker(isRewarded: false);
      failed.completeFailed();
      expect(await failed.future, isFalse);
    });

    test('rewarded resolves only on dismissal, never early on markEarned',
        () async {
      final earnedTracker = AdDismissalTracker(isRewarded: true);
      earnedTracker.markShowed();
      earnedTracker.markEarned();
      // Still presenting end-card: must NOT resolve yet.
      expect(earnedTracker.earned, isTrue);
      expect(earnedTracker.isCompleted, isFalse);

      earnedTracker.completeOnDismiss();
      expect(earnedTracker.isCompleted, isTrue);
      expect(await earnedTracker.future, isTrue);

      // Dismissed early without earning reward -> false.
      final skippedTracker = AdDismissalTracker(isRewarded: true);
      skippedTracker.markShowed();
      skippedTracker.completeOnDismiss();
      expect(await skippedTracker.future, isFalse);

      // Failed / gateway disposed mid-show -> false.
      final disposedTracker = AdDismissalTracker(isRewarded: true);
      disposedTracker.markEarned();
      disposedTracker.completeFailed();
      expect(await disposedTracker.future, isFalse);
    });

    test(
        'withBgmDuckedForAd keeps BGM ducked until ad dismissal and ref-counts nested calls',
        () async {
      final events = <String>[];
      final controller = _GiftController()
        ..testDuckBgmForAd = () async {
          events.add('duck');
        }
        ..testRestoreBgmAfterAd = () async {
          events.add('restore');
        };

      final outer = Completer<bool>();
      final inner = Completer<bool>();

      final outerFuture = controller.withBgmDuckedForAd(() async {
        events.add('outer_start');
        expect(controller.isAdPresenting, isTrue);
        final innerResult = await controller.withBgmDuckedForAd(() async {
          events.add('inner_start');
          return inner.future;
        });
        events.add('inner_done');
        // Outer ad is still presenting -> BGM must still be ducked.
        expect(controller.isAdPresenting, isTrue);
        expect(events.where((e) => e == 'restore'), isEmpty);
        final outerResult = await outer.future;
        return innerResult && outerResult;
      });

      await Future<void>.delayed(Duration.zero);
      expect(events, ['duck', 'outer_start', 'inner_start']);

      inner.complete(true);
      await Future<void>.delayed(Duration.zero);
      expect(controller.isAdPresenting, isTrue);
      expect(events.where((e) => e == 'restore'), isEmpty);

      outer.complete(true);
      expect(await outerFuture, isTrue);
      expect(controller.isAdPresenting, isFalse);
      expect(events, ['duck', 'outer_start', 'inner_start', 'inner_done', 'restore']);

      // Throwing action still restores BGM and clears presentation state.
      await expectLater(
        controller.withBgmDuckedForAd<void>(
          () => Future<void>.error(StateError('boom')),
        ),
        throwsStateError,
      );
      expect(controller.isAdPresenting, isFalse);
      expect(events.where((e) => e == 'duck').length, 2);
      expect(events.where((e) => e == 'restore').length, 2);
    });
  });

  group('H-06: Lifecycle token sync across Double-XP and Breach Repair', () {
    testWidgets(
        'Double-XP waits for foreground resume before showing GiftSheet and replayed run does not freeze',
        (tester) async {
      await _setSurface(tester);
      final ads = _ControlledAdGateway();
      final controller = _GiftController(
        state: const GameState(hasSeenTraining: true, bestDepth: 50),
        ads: ads,
        giftToReturn: const GiftSheetData(
          title: 'RANK UP BRIEFCASE',
          coinsEarned: 150,
        ),
      );
      const seed = 77;
      final rng = math.Random(seed);
      final rounds = [
        generateAuditDeltaRound(rng),
        generateAuditDeltaRound(rng),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: RunScreen(
            controller: controller,
            isCaseRun: false,
            caseMode: CaseMode.auditDelta,
            auditRandomSeed: seed,
            auditRoundCount: 2,
          ),
        ),
      );

      for (var i = 0; i < 2; i++) {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1000));
        await tester.pump(const Duration(milliseconds: 1000));
        expect(find.text('WHAT CHANGED?'), findsOneWidget);
        await tester.tap(
          find.text(auditAttributeLabel(rounds[i].changedAttribute)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 650));
      }
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('DEBRIEF — RUN COMPLETE'), findsOneWidget);

      // Tap WATCH TO DOUBLE XP; OS backgrounds Flutter Activity for the ad.
      await tester.tap(find.text('WATCH TO DOUBLE XP'));
      await tester.pump();
      await _sendLifecycle(tester, 'paused');

      // Rewarded ad resolves BEFORE OS delivers AppLifecycleState.resumed.
      ads.rewardedCompleter.complete(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // GiftSheet must NOT present underneath the still-paused Activity.
      expect(find.text('RANK UP BRIEFCASE'), findsNothing);
      expect(find.text('COLLECT'), findsNothing);

      // OS resumes: GiftSheet now presents cleanly in the foreground.
      await _sendLifecycle(tester, 'resumed');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('RANK UP BRIEFCASE'), findsOneWidget);
      expect(find.text('COLLECT'), findsOneWidget);

      // Dismiss GiftSheet -> replayed Audit Δ run starts and its timers tick
      // live (not frozen on a stale lifecycle/route token).
      await tester.tap(find.text('COLLECT'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pump(const Duration(milliseconds: 1000));
      expect(find.text('WHAT CHANGED?'), findsOneWidget);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'declining Breach Repair after paused ad then tapping RUN AGAIN reconciles timers cleanly',
        (tester) async {
      await _setSurface(tester, const Size(420, 1000));
      const seed = 20251229;
      final ads = _ControlledAdGateway();
      final controller = _GiftController(
        state: const GameState(hasSeenTraining: true, bestDepth: 50),
        ads: ads,
      );
      final mirror = RunEngine(
        rng: math.Random(seed),
        startingShields: controller.state.shieldCount,
        rankSpeedOffset: controller.state.speedOffset,
      );
      var current = mirror.start();

      await tester.pumpWidget(
        MaterialApp(
          home: RunScreen(
            controller: controller,
            isCaseRun: false,
            runRandomSeed: seed,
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

      // Start rewarded ad (pausing OS), dismiss early (false).
      // Note: Flutter disables frame rendering while AppLifecycleState.paused,
      // so the dialog's enabled-button rebuild paints once resumed.
      await tester.tap(find.text('WATCH TO REPAIR'));
      await tester.pump();
      await _sendLifecycle(tester, 'paused');
      ads.rewardedCompleter.complete(false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Resume briefly so Flutter paints the re-enabled END RUN button,
      // then simulate a trailing pause race right as END RUN is tapped.
      await _sendLifecycle(tester, 'resumed');
      await tester.pump();
      await _sendLifecycle(tester, 'paused');
      await tester.tap(find.text('END RUN'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('DEBRIEF — RUN COMPLETE'), findsNothing);

      // OS resumes -> Debrief presents cleanly.
      await _sendLifecycle(tester, 'resumed');
      await _pumpUntil(tester, find.text('DEBRIEF — RUN COMPLETE'));
      expect(find.text('DEBRIEF — RUN COMPLETE'), findsOneWidget);

      // Tap RUN AGAIN -> replayed run must reconcile _timersPaused and advance
      // from memorize to the first question without freezing.
      final replayMirror = RunEngine(
        rng: math.Random(seed),
        startingShields: controller.state.shieldCount,
        rankSpeedOffset: controller.state.speedOffset,
      );
      final replayRound1 = replayMirror.start();

      await tester.tap(find.text('RUN AGAIN'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await _pumpUntil(tester, find.text(_questionPrompt(replayRound1)));
      expect(find.text(_questionPrompt(replayRound1)), findsOneWidget);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'throwing rewarded ad in showBreachRepair fails closed, restores BGM, and re-enables actions',
        (tester) async {
      await _setSurface(tester);
      var restored = 0;
      final ads = _ControlledAdGateway()..throwOnRewarded = true;
      final controller = _GiftController(ads: ads)
        ..testDuckBgmForAd = () async {}
        ..testRestoreBgmAfterAd = () async {
          restored++;
        };

      bool? outcome;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  outcome = await showBreachRepair(
                    context,
                    controller: controller,
                  );
                },
                child: const Text('OPEN'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('WATCH TO REPAIR'));
      await tester.pumpAndSettle();

      expect(restored, 1);
      expect(controller.isAdPresenting, isFalse);
      expect(find.text('Ad unavailable. End run or try again.'), findsOneWidget);
      expect(find.text('SIGNAL LOST'), findsOneWidget);

      await tester.tap(find.text('END RUN'));
      await tester.pumpAndSettle();
      expect(outcome, isFalse);
      expect(tester.takeException(), isNull);
    });
  });
}
