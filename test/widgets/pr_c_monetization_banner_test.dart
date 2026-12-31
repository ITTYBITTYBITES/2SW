// PR-C regressions: Monetization Invariant & Banner Reactivity.
//
// Covers:
//  - C-04: Double-XP rewarded and Director's Access flows never chain into
//          a post-run interstitial, even on an interstitial-eligible 5th run.
//  - M-06: MainShell reacts immediately to AppController isAdFree changes
//          without requiring a tab switch; BannerPlaceholder scopes strictly
//          to the idle Hub tab (never Dossier or Rig); bounded retry on
//          banner load failure preserves the fixed-height jump-free slot and
//          cancels pending retries on eligibility loss or dispose.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:second_witness/core/ad_service.dart';
import 'package:second_witness/core/game_state.dart';
import 'package:second_witness/core/leaderboard_service.dart';
import 'package:second_witness/core/run_engine.dart';
import 'package:second_witness/data/audit_delta.dart';
import 'package:second_witness/data/case_mode.dart';
import 'package:second_witness/main.dart';
import 'package:second_witness/screens/run_modals.dart';
import 'package:second_witness/screens/run_screen.dart';
import 'package:second_witness/state/app_controller.dart';
import 'package:second_witness/widgets/ui_helpers.dart';

class _SpyAdGateway extends NoOpAdGateway {
  int rewardedCalls = 0;
  int interstitialCalls = 0;
  bool rewardedResult = true;
  bool interstitialReadyFlag = true;

  @override
  bool get interstitialPreloaded => interstitialReadyFlag;

  @override
  Future<bool> showRewarded(RewardedSurface surface) async {
    rewardedCalls++;
    return rewardedResult;
  }

  @override
  Future<bool> showInterstitial() async {
    interstitialCalls++;
    return true;
  }
}

class _ReactiveController extends AppController {
  _ReactiveController({
    GameState state = const GameState(),
    AdGateway? ads,
  }) {
    testState = state;
    adGateway = ads ?? NoOpAdGateway();
    leaderboardGateway = NoOpLeaderboardGateway();
  }

  void setStateAndNotify(GameState next) {
    testState = next;
    notifyListeners();
  }
}

Future<void> _setSurface(WidgetTester tester,
    [Size size = const Size(420, 900)]) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });
}

Future<void> _drain(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

/// Plays [rounds] Audit Δ rounds deterministically so RunScreen enters
/// `showDebrief` with `shown == rounds` and `runsCompleted` incremented by 1.
Future<void> _playAuditToDebrief(
  WidgetTester tester,
  AppController controller, {
  required int seed,
  required int rounds,
}) async {
  final rng = math.Random(seed);
  final expectedRounds = [
    for (var i = 0; i < rounds; i++) generateAuditDeltaRound(rng),
  ];

  await tester.pumpWidget(
    MaterialApp(
      home: RunScreen(
        controller: controller,
        isCaseRun: false,
        caseMode: CaseMode.auditDelta,
        auditRandomSeed: seed,
        auditRoundCount: rounds,
      ),
    ),
  );

  for (var i = 0; i < rounds; i++) {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.text('WHAT CHANGED?'), findsOneWidget);
    await tester.tap(
      find.text(auditAttributeLabel(expectedRounds[i].changedAttribute)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
  }
  await tester.pump(const Duration(milliseconds: 400));
  expect(find.text('DEBRIEF — RUN COMPLETE'), findsOneWidget);
}

void main() {
  group('C-04: Double-XP flows never chain into a post-run interstitial', () {
    testWidgets(
        'rewarded Double-XP on an eligible 5th run suppresses post-run interstitial',
        (tester) async {
      await _setSurface(tester, const Size(800, 900));
      final ads = _SpyAdGateway();
      final controller = _ReactiveController(
        state: const GameState(
          runsCompleted: 4,
          hasSeenTraining: true,
          bestDepth: 50,
        ),
        ads: ads,
      );

      await _playAuditToDebrief(tester, controller, seed: 101, rounds: 5);
      expect(controller.state.runsCompleted, 5);

      await tester.tap(find.text('WATCH TO DOUBLE XP'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(ads.rewardedCalls, 1);
      expect(ads.interstitialCalls, 0);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'control: dismissing debrief without Double-XP on eligible 5th run shows interstitial',
        (tester) async {
      await _setSurface(tester, const Size(800, 900));
      final ads = _SpyAdGateway();
      final controller = _ReactiveController(
        state: const GameState(
          runsCompleted: 4,
          hasSeenTraining: true,
          bestDepth: 50,
        ),
        ads: ads,
      );

      await _playAuditToDebrief(tester, controller, seed: 101, rounds: 5);
      expect(controller.state.runsCompleted, 5);

      await tester.tap(find.text('BACK TO TUNNEL'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(ads.rewardedCalls, 0);
      expect(ads.interstitialCalls, 1);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Director free Double-XP signals onDoubleXpFlow and never shows interstitial',
        (tester) async {
      await _setSurface(tester, const Size(800, 900));
      final ads = _SpyAdGateway();
      final controller = _ReactiveController(
        state: const GameState(
          directorsAccess: true,
          runsCompleted: 5,
          hasSeenTraining: true,
        ),
        ads: ads,
      );
      var doubleXpFlowSignaled = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showDebrief(
                  context,
                  controller: controller,
                  result: const RunResult(
                    maxDepth: 5,
                    correct: 5,
                    shown: 5,
                    bestStreak: 5,
                    distance: 500,
                    xpEarned: 50,
                    zeroBlink: false,
                    caseCleared: false,
                    attributeOutcomes: {},
                  ),
                  runMultiplier: 1,
                  isCaseRun: false,
                  onDoubleXpFlow: () => doubleXpFlowSignaled++,
                ),
                child: const Text('OPEN'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('DOUBLE XP — FREE'));
      await tester.pumpAndSettle();

      expect(doubleXpFlowSignaled, 1);
      expect(ads.interstitialCalls, 0);
      expect(tester.takeException(), isNull);
    });
  });

  group('M-06: Banner reactivity, Hub-only scope & bounded retry', () {
    testWidgets(
        'MainShell hides banner immediately when isAdFree flips without a tab switch',
        (tester) async {
      await _setSurface(tester);
      final controller = _ReactiveController();

      await tester.pumpWidget(
        MaterialApp(home: MainShell(controller: controller)),
      );
      await tester.pump();

      final slot = find.byKey(const ValueKey('banner-placeholder-slot'));
      expect(slot, findsOneWidget);
      expect(tester.getSize(slot).height, bannerSlotHeight);

      // Grant remove_ads and notify without switching tabs.
      controller.setStateAndNotify(
        controller.state.copyWith(removeAds: true),
      );
      await tester.pump();

      expect(slot, findsNothing);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MainShell scopes banner strictly to idle Hub (not Dossier/Rig)',
        (tester) async {
      await _setSurface(tester);
      final controller = _ReactiveController();

      await tester.pumpWidget(
        MaterialApp(home: MainShell(controller: controller)),
      );
      await tester.pump();

      final slot = find.byKey(const ValueKey('banner-placeholder-slot'));
      expect(slot, findsOneWidget);
      expect(tester.getSize(slot).height, bannerSlotHeight);

      // Switch to DOSSIER: banner disappears.
      await tester.tap(find.text('DOSSIER'));
      await tester.pump();
      expect(slot, findsNothing);

      // Switch to RIG: banner stays hidden.
      await tester.tap(find.widgetWithText(NavigationDestination, 'RIG'));
      await tester.pump();
      expect(slot, findsNothing);

      // Return to HUB: fixed-height slot reappears.
      await tester.tap(find.text('HUB'));
      await tester.pump();
      expect(slot, findsOneWidget);
      expect(tester.getSize(slot).height, bannerSlotHeight);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'BannerPlaceholder retries bounded times on failure and keeps fixed height',
        (tester) async {
      var attempts = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: BannerPlaceholder(
              isAdFree: false,
              isIdleHubScreen: true,
              retryDelays: const [
                Duration(seconds: 1),
                Duration(seconds: 2),
                Duration(seconds: 3),
              ],
              bannerLoader: () async {
                attempts++;
                return false;
              },
            ),
          ),
        ),
      );
      await tester.pump();

      final slot = find.byKey(const ValueKey('banner-placeholder-slot'));
      expect(slot, findsOneWidget);
      expect(tester.getSize(slot).height, bannerSlotHeight);
      expect(attempts, 1);

      await tester.pump(const Duration(seconds: 1));
      expect(attempts, 2);
      expect(tester.getSize(slot).height, bannerSlotHeight);

      await tester.pump(const Duration(seconds: 2));
      expect(attempts, 3);
      expect(tester.getSize(slot).height, bannerSlotHeight);

      await tester.pump(const Duration(seconds: 3));
      expect(attempts, 4);
      expect(tester.getSize(slot).height, bannerSlotHeight);

      // Exhausted: no further retries scheduled.
      await tester.pump(const Duration(seconds: 30));
      expect(attempts, 4);
      expect(tester.getSize(slot).height, bannerSlotHeight);

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'BannerPlaceholder cancels pending retry on tab/ad-free transition and reloads on return',
        (tester) async {
      var attempts = 0;
      var shouldSucceed = false;
      final eligibleNotifier = ValueNotifier<bool>(true);
      addTearDown(eligibleNotifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: ValueListenableBuilder<bool>(
              valueListenable: eligibleNotifier,
              builder: (context, isHub, _) => BannerPlaceholder(
                isAdFree: false,
                isIdleHubScreen: isHub,
                retryDelays: const [Duration(seconds: 2)],
                bannerLoader: () async {
                  attempts++;
                  return shouldSucceed;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(attempts, 1);

      // Leave Hub before the 2s retry fires: timer must cancel cleanly.
      eligibleNotifier.value = false;
      await tester.pump();
      expect(find.byKey(const ValueKey('banner-placeholder-slot')),
          findsNothing);

      await tester.pump(const Duration(seconds: 5));
      expect(attempts, 1);

      // Return to Hub with loader succeeding: fresh load runs cleanly.
      shouldSucceed = true;
      eligibleNotifier.value = true;
      await tester.pump();
      expect(attempts, 2);
      expect(
        tester.getSize(find.byKey(const ValueKey('banner-placeholder-slot'))).height,
        bannerSlotHeight,
      );

      await _drain(tester);
      expect(tester.takeException(), isNull);
    });
  });
}
