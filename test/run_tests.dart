// Phase 1 core test runner — plain Dart, no package:test (the test
// package does not build under the Dart 3.14.5 SDK in this sandbox).
// Run: dart run test/run_tests.dart  (exit code != 0 on any failure)
//
// Covers: foil rules, monotonic depth, breach once-only, clearance /
// division / stamp derivation, pack drop / pity / Dust (incl. the
// 7-day streak bonus pack), and the post-run interstitial gate.

import 'dart:io';
import 'dart:math' as math;

import 'package:second_witness/core/ad_service.dart';
import 'package:second_witness/core/billing_service.dart';
import 'package:second_witness/core/game_state.dart';
import 'package:second_witness/core/pack_engine.dart';
import 'package:second_witness/core/roster_catalog.dart';
import 'package:second_witness/core/round_factory.dart';
import 'package:second_witness/core/run_engine.dart';
import 'package:second_witness/core/storage_service.dart';

int _passed = 0;
final List<String> _failures = [];

void check(String name, bool condition, [String detail = '']) {
  if (condition) {
    _passed++;
  } else {
    _failures.add('$name ${detail.isEmpty ? '' : '($detail)'}');
    print('FAIL: $name ${detail.isEmpty ? '' : '($detail)'}');
  }
}

void eq(String name, Object? actual, Object? expected) =>
    check(name, actual == expected, 'expected $expected, got $actual');

void group(String title, void Function() body) {
  print('== $title');
  body();
}

void roundFactoryTests() {
  const factory = RoundFactory();

  check(
      'stimulus pool is 6x6x4 = 144',
      StimulusColor.values.length == 6 &&
          StimulusShape.values.length == 6 &&
          StimulusDirection.values.length == 4 &&
          StimulusColor.values.length *
                  StimulusShape.values.length *
                  StimulusDirection.values.length ==
              144);

  check(
      'depth bands 1/1/2/3',
      RoundFactory.cardCountFor(1) == 1 &&
          RoundFactory.cardCountFor(10) == 1 &&
          RoundFactory.cardCountFor(11) == 2 &&
          RoundFactory.cardCountFor(25) == 2 &&
          RoundFactory.cardCountFor(26) == 3);

  var distinctOk = true;
  for (var seed = 0; seed < 100 && distinctOk; seed++) {
    for (final depth in [11, 26, 40]) {
      final r = factory.generate(
          depth: depth, rankSpeedOffset: 0.0, rng: math.Random(seed));
      if (r.stimuli.map((s) => s.color).toSet().length != r.stimuli.length ||
          r.stimuli.map((s) => s.shape).toSet().length != r.stimuli.length ||
          r.stimuli.map((s) => s.direction).toSet().length !=
              r.stimuli.length) {
        distinctOk = false;
      }
    }
  }
  check('shown cards have distinct attribute values', distinctOk);

  var choicesOk = true;
  for (var seed = 0; seed < 100 && choicesOk; seed++) {
    for (final depth in [1, 6, 10, 11, 25, 26, 33]) {
      final r = factory.generate(
          depth: depth, rankSpeedOffset: 0.0, rng: math.Random(seed));
      if (r.choices.length != (depth >= 26 ? 6 : 4)) choicesOk = false;
      if (r.choices[r.correctIndex].value != r.correctValue) choicesOk = false;
      if (r.choices.map((c) => c.value).toSet().length != r.choices.length) {
        choicesOk = false;
      }
    }
  }
  check('choice counts 4/6 and correctIndex is correct', choicesOk);

  var directionOnly = true;
  for (var seed = 0; seed < 50; seed++) {
    for (final depth in [6, 7, 10]) {
      final r = factory.generate(
          depth: depth, rankSpeedOffset: 0.0, rng: math.Random(seed));
      if (r.questionAttribute != Attribute.direction) directionOnly = false;
    }
  }
  check('depth 6-10 asks direction only', directionOnly);

  var noDirectionAt26 = true;
  for (var seed = 0; seed < 50; seed++) {
    for (final depth in [26, 30, 40]) {
      final r = factory.generate(
          depth: depth, rankSpeedOffset: 0.0, rng: math.Random(seed));
      if (r.questionAttribute == Attribute.direction) noDirectionAt26 = false;
    }
  }
  check(
      'depth 26+ never asks direction (only 4 values exist)', noDirectionAt26);

  var foil2 = true;
  for (var seed = 0; seed < 100; seed++) {
    final r = factory.generate(
        depth: 15, rankSpeedOffset: 0.0, rng: math.Random(seed));
    final other = r.stimuli[1 - r.targetIndex].valueFor(r.questionAttribute);
    if (!r.choices.map((c) => c.value).contains(other)) foil2 = false;
  }
  check('foil rule: 2-card choices include the other card value', foil2);

  var foil3 = true;
  for (var seed = 0; seed < 100; seed++) {
    final r = factory.generate(
        depth: 30, rankSpeedOffset: 0.0, rng: math.Random(seed));
    for (final s in r.stimuli) {
      if (!r.choices
          .map((c) => c.value)
          .contains(s.valueFor(r.questionAttribute))) {
        foil3 = false;
      }
    }
  }
  check('foil rule: 3-card choices include all three shown values', foil3);

  final fast =
      factory.generate(depth: 26, rankSpeedOffset: -0.30, rng: math.Random(1));
  eq('timing: 1.25 - 0.30 = 0.95', fast.memorizeSeconds, 0.95);
  final slow =
      factory.generate(depth: 1, rankSpeedOffset: 0.25, rng: math.Random(1));
  eq('timing: 2.00 + 0.25 = 2.25', slow.memorizeSeconds, 2.25);
  eq('answer window = memorize + 1.5', fast.answerWindowSeconds, 2.45);
}

RunEngine engine({int shields = 3, int multiplier = 1, int seed = 7}) =>
    RunEngine(
        rng: math.Random(seed),
        startingShields: shields,
        xpMultiplier: multiplier);

void answerCurrent(RunEngine e, bool correct) {
  e.showComplete();
  if (correct) {
    e.submitAnswer(e.currentRound!.correctIndex);
  } else {
    e.submitAnswer(
        (e.currentRound!.correctIndex + 1) % e.currentRound!.choices.length);
  }
}

void runEngineTests() {
  final e = engine();
  var round = e.start();
  eq('run starts at depth 1', round.depth, 1);
  answerCurrent(e, true);
  round = e.advanceAfterFeedback()!;
  eq('correct advances depth', round.depth, 2);
  eq('correct adds 100 distance', e.distance, 100);
  eq('correct adds 10 XP', e.xpEarned, 10);
  answerCurrent(e, false);
  eq('wrong costs a shield', e.shields, 2);
  round = e.advanceAfterFeedback()!;
  eq('wrong keeps depth (monotonic)', round.depth, 2);

  final e2 = engine(multiplier: 2);
  e2.start();
  answerCurrent(e2, true);
  eq('multiplier doubles XP only', e2.xpEarned, 20);

  final e3 = engine();
  e3.start();
  e3.showComplete();
  eq('timeout counts as wrong', e3.handleTimeout(), AnswerOutcome.timeout);
  eq('timeout costs a shield', e3.shields, 2);

  final e4 = engine(shields: 2);
  e4.start();
  answerCurrent(e4, false);
  e4.advanceAfterFeedback();
  answerCurrent(e4, false);
  e4.advanceAfterFeedback();
  eq('shields 0 offers breach', e4.state, RunState.breach);
  eq('breach continue restores 1 shield', e4.breachContinue(), true);
  eq('breach resume at same depth', e4.currentRound!.depth, 1);
  answerCurrent(e4, false);
  e4.advanceAfterFeedback();
  eq('second shield loss ends run (breach once-only)', e4.state, RunState.over);

  final e5 = engine(shields: 1);
  e5.start();
  check('breachContinue outside breach is false', !e5.breachContinue());
  answerCurrent(e5, false);
  e5.advanceAfterFeedback();
  e5.breachDecline();
  eq('breach decline ends run', e5.state, RunState.over);
  eq('result banks shown/correct', e5.result().shown, 1);

  final e6 = engine();
  e6.start();
  for (var i = 0; i < 15; i++) {
    answerCurrent(e6, true);
    if (i < 14) e6.advanceAfterFeedback();
  }
  e6.exitRun();
  check('zeroBlink: 15 clean answers', e6.result().zeroBlink);

  var guards = false;
  try {
    engine().submitAnswer(0);
  } on StateError {
    guards = true;
  }
  check('state guards reject out-of-order calls', guards);
}

void gameStateTests() {
  eq('RECRUIT at 0', clearanceForXp(0).clearance.id, 'recruit');
  eq('WITNESS at 500', clearanceForXp(500).clearance.id, 'witness');
  eq('OPERATIVE at 1000', clearanceForXp(1000).clearance.id, 'operative');
  eq('GHOST at 2500', clearanceForXp(2500).clearance.id, 'ghost');
  eq('PRIME at 5000', clearanceForXp(5000).clearance.id, 'prime');
  eq('ECHELON VIII at 84000', clearanceForXp(84000).clearance.id, 'echelon_8');
  eq('division I below 1/3', clearanceForXp(1100).division, 'I');
  eq('division II in middle', clearanceForXp(1600).division, 'II');
  eq('division III above 2/3', clearanceForXp(2200).division, 'III');
  eq('division fraction rule (1278 -> I, not mockup II)',
      clearanceForXp(1278).division, 'I');
  eq('speed offset caps at PRIME', clearanceForXp(100000).clearance.speedOffset,
      -0.30);
  eq('prestige at 100k', clearanceForXp(100000).prestigeStars, 1);
  check('prestige does not reset clearance',
      clearanceForXp(100000).clearance.id != 'recruit');

  check(
      'isAdFree = directors || removeAds',
      !const GameState().isAdFree &&
          const GameState(removeAds: true).isAdFree &&
          const GameState(directorsAccess: true).isAdFree);
  check(
      'shieldCount 4 only for directors',
      const GameState().shieldCount == 3 &&
          const GameState(removeAds: true).shieldCount == 3 &&
          const GameState(directorsAccess: true).shieldCount == 4);

  final now = DateTime.utc(2026, 1, 1);
  check(
      'season active only before expiry',
      GameState(
                  seasonPassExpiry:
                      now.add(const Duration(days: 1)).toIso8601String())
              .isSeasonPassActive(now) &&
          GameState(
                      seasonPassExpiry: now
                          .subtract(const Duration(days: 1))
                          .toIso8601String())
                  .isSeasonPassActive(now) ==
              false);

  final stamps = const GameState(totalCorrect: 17, totalShown: 20).stamps;
  check('SHARP EYE derived',
      stamps.firstWhere((s) => s.id == StampId.sharpEye).earned);
  final attrStamps = GameState(byAttribute: const {
    'color': AttributeStats(shown: 30, correct: 26),
    'shape': AttributeStats(shown: 30, correct: 24),
    'direction': AttributeStats(shown: 29, correct: 29),
  }).stamps;
  final byId = {for (final s in attrStamps) s.id: s.earned};
  check(
      'attribute stamps need >=30 shown at >=85%',
      byId[StampId.colourWatch] == true &&
          byId[StampId.shapeEye] == false &&
          byId[StampId.directionSense] == false);

  final after =
      const GameState(xp: 100, totalCorrect: 2, totalShown: 3).bankRun(
    xpEarned: 50,
    correct: 5,
    shown: 6,
    maxDepth: 12,
    runBestStreak: 4,
    runDistance: 500,
    zeroBlink: false,
    caseCleared: true,
    now: DateTime.utc(2026, 1, 2),
    attributeOutcomes: {
      'color': [true, false],
      'shape': [true],
    },
  );
  eq('bankRun adds XP + 250 case reward', after.xp, 400);
  eq('bankRun tracks cases', after.casesCleared, 1);
  eq('bankRun arms next-run double', after.dailyDoubleNextRun, true);
  eq('bankRun attributes', after.byAttribute['color']!.shown, 2);

  final decoded = GameState.decode(GameState(
    xp: 1400,
    removeAds: true,
    byAttribute: const {
      'color': AttributeStats(shown: 10, correct: 9),
      'shape': AttributeStats(shown: 8, correct: 7),
      'direction': AttributeStats(shown: 5, correct: 4),
    },
    ownedOutfitIds: const ['volt_starter'],
    punchcard: const {'season': '2026-01', 'stamps': 3},
  ).encode());
  check(
      'JSON round-trip',
      decoded.xp == 1400 &&
          decoded.isAdFree &&
          decoded.byAttribute['color']!.correct == 9 &&
          decoded.punchcard['stamps'] == 3);

  var state = const GameState();
  check('can sell remove_ads first', state.canSell('remove_ads'));
  state = applyPurchase(state, 'remove_ads', now);
  check(
      'remove_ads owned, season still sellable',
      state.removeAds &&
          state.canSell('season_pass') &&
          !state.canSell('remove_ads'));
  state = applyPurchase(state, 'directors_access', now);
  check(
      'directors supersedes everything',
      state.directorsAccess &&
          !state.canSell('remove_ads') &&
          !state.canSell('season_pass'));
  final restored = applyRestore(const GameState(), ['directors_access'], now);
  check('restore keeps existing 7.99 buyers', restored.directorsAccess);
  check('exactly three locked SKUs',
      BillingCatalog.products.map((p) => p.id).toSet().length == 3);

  // Tolerant legacy import.
  final merged = importLegacyProgressCfg('xp=1800\nbest_depth=27\n');
  check('legacy progress.cfg merges max values',
      merged != null && merged.xp == 1800 && merged.bestDepth == 27);
  check(
      'empty legacy import returns null', importLegacyProgressCfg('') == null);
}

void packTests() {
  PackEngine eng(int seed) =>
      PackEngine(catalog: RosterCatalog.starter, rng: math.Random(seed));

  var state = const GameState();
  var coinShopDropped = false;
  for (var i = 0; i < 200; i++) {
    final r = eng(42).openPack(state, PackSource.daily);
    if (r.outfit.coinShop) coinShopDropped = true;
    state = eng(42).applyPackResult(state, r);
  }
  check('coin-shop outfits never drop from packs', !coinShopDropped);

  // Duplicate -> Dust (seeded loop guarantees duplicates eventually).
  var dupSeen = false;
  var s2 = const GameState();
  for (var i = 0; i < 120 && !dupSeen; i++) {
    final r = eng(1).openPack(s2, PackSource.daily);
    if (r.wasDuplicate) {
      dupSeen = true;
      check('duplicate converts to Dust', r.dustGained > 0);
      check('duplicate Dust matches rarity',
          r.dustGained == PackEngine.dustValueFor(r.outfit.rarity));
    }
    s2 = eng(1).applyPackResult(s2, r);
  }
  check('duplicates occur in 120 opens', dupSeen);

  var pityOk = true;
  for (var i = 0; i < 20; i++) {
    final r =
        eng(3).openPack(const GameState(pityNoEpic: 25), PackSource.daily);
    if (r.outfit.rarity.rank < Rarity.epic.rank || r.pityNoEpicAfter != 0) {
      pityOk = false;
    }
  }
  check('pity: 25 without EPIC forces EPIC+', pityOk);
  eq('PITY_EPIC_THRESHOLD locked at 25', pityEpicThreshold, 25);

  var rareOk = true;
  for (var i = 0; i < 20; i++) {
    final r =
        eng(4).openPack(const GameState(pityNoRare: 10), PackSource.daily);
    if (r.outfit.rarity.rank < Rarity.rare.rank) rareOk = false;
  }
  check('pity: 10 without RARE forces RARE+', rareOk);

  final streakPack = eng(9).openPack(const GameState(), PackSource.streak7);
  check(
      '7-day streak bonus pack is a live source',
      streakPack.source == PackSource.streak7 &&
          !streakPack.outfit.coinShop &&
          streakPack.coinsGained > 0);

  check(
      'set completion',
      RosterCatalog.starter.isSetComplete(
              const GameState(ownedOutfitIds: ['volt_starter', 'cyan_halo']),
              'operative_01') &&
          !RosterCatalog.starter.isSetComplete(
              const GameState(ownedOutfitIds: ['volt_starter']),
              'operative_01'));

  check('forge needs Dust',
      eng(5).forge(const GameState(dust: 0), Rarity.common) == null);
  final forged = eng(5).forge(const GameState(dust: 500), Rarity.common);
  check('forge returns unowned piece of chosen rarity',
      forged != null && forged.rarity == Rarity.common);
}

InterstitialGate gate({
  bool isAdFree = false,
  bool isSeasonPassActive = false,
  bool hasSeenTraining = true,
  int runsCompleted = 5,
  DateTime? lastInterstitialAt,
  int answeredThisRun = 8,
  bool interstitialReady = true,
  DateTime? now,
}) =>
    InterstitialGate(
      isAdFree: isAdFree,
      isSeasonPassActive: isSeasonPassActive,
      hasSeenTraining: hasSeenTraining,
      runsCompleted: runsCompleted,
      lastInterstitialAt: lastInterstitialAt,
      answeredThisRun: answeredThisRun,
      interstitialReady: interstitialReady,
      now: now ?? DateTime.utc(2026, 1, 1, 12),
    );

void adTests() {
  check(
      'interstitial eligible on 5th run',
      shouldShowInterstitial(gate()) &&
          shouldShowInterstitial(gate(runsCompleted: 10)));
  check(
      'not eligible on non-5th runs',
      !shouldShowInterstitial(gate(runsCompleted: 4)) &&
          !shouldShowInterstitial(gate(runsCompleted: 6)));
  check(
      'suppressed for ad-free / season',
      !shouldShowInterstitial(gate(isAdFree: true)) &&
          !shouldShowInterstitial(gate(isSeasonPassActive: true)));
  check('suppressed on first run',
      !shouldShowInterstitial(gate(hasSeenTraining: false)));
  check(
      'requires >= 5 answered',
      !shouldShowInterstitial(gate(answeredThisRun: 4)) &&
          shouldShowInterstitial(gate(answeredThisRun: 5)));
  final now = DateTime.utc(2026, 1, 1, 12);
  check(
      '90s cooldown',
      !shouldShowInterstitial(gate(
              now: now,
              lastInterstitialAt: now.subtract(const Duration(seconds: 89)))) &&
          shouldShowInterstitial(gate(
              now: now,
              lastInterstitialAt: now.subtract(const Duration(seconds: 90)))));
  check('fail-open when not preloaded',
      !shouldShowInterstitial(gate(interstitialReady: false)));
  check(
      'banner only idle + not ad-free',
      shouldShowBanner(isAdFree: false, isIdleHubScreen: true) &&
          !shouldShowBanner(isAdFree: false, isIdleHubScreen: false) &&
          !shouldShowBanner(isAdFree: true, isIdleHubScreen: true));
  check(
      'rewarded: director free, others watch, ×2 hides double-XP',
      rewardedOffer(
                  surface: RewardedSurface.breach,
                  directorsAccess: true,
                  runMultiplier: 1,
                  isWeb: false)
              .freeTap &&
          !rewardedOffer(
                  surface: RewardedSurface.breach,
                  directorsAccess: false,
                  runMultiplier: 1,
                  isWeb: false)
              .freeTap &&
          !rewardedOffer(
                  surface: RewardedSurface.doubleXp,
                  directorsAccess: false,
                  runMultiplier: 2,
                  isWeb: false)
              .show &&
          !rewardedOffer(
                  surface: RewardedSurface.breach,
                  directorsAccess: false,
                  runMultiplier: 1,
                  isWeb: true)
              .show);
}

Future<void> gatewayTests() async {
  // Ad gateway: NoOp never shows anything, tracks preloads.
  final ads = NoOpAdGateway();
  await ads.initialize();
  check('NoOpAdGateway starts unpreloaded', !ads.interstitialPreloaded);
  await ads.preloadInterstitial();
  check('NoOpAdGateway tracks preload',
      ads.interstitialPreloaded && ads.preloadCalls == 1);
  check('NoOp never shows interstitial', !await ads.showInterstitial());
  check('NoOp never grants reward',
      !await ads.showRewarded(RewardedSurface.breach));

  // Billing gateway: NoOp reports no products (prices come from Play),
  // and records purchase intent without applying state itself.
  final billing = NoOpBillingGateway();
  await billing.initialize();
  check('NoOpBillingGateway has no products',
      (await billing.queryProducts()).isEmpty);
  await billing.purchase('directors_access');
  check('NoOpBillingGateway records purchase intent',
      billing.requestedPurchases.contains('directors_access'));
  // The pure hook — not the gateway — applies state.
  final applied = applyPurchase(
      const GameState(), 'directors_access', DateTime.utc(2026, 1, 1));
  check('applyPurchase hook still applies state', applied.directorsAccess);
  await billing.restorePurchases();
  check('NoOpBillingGateway records restore', billing.restoreRequested);
  final details = StoreProductDetails(
    product: BillingCatalog.products.firstWhere((p) => p.id == 'remove_ads'),
    priceLabel:
        '\$3.99', // example runtime-fetched price, never hardcoded in lib/
  );
  check('StoreProductDetails carries runtime price',
      details.id == 'remove_ads' && details.priceLabel.isNotEmpty);
}

Future<void> main() async {
  await gatewayTests();
  print('== gateways (Phase 3 adapter boundary)');
  group('round_factory (foil, bands, timing)', roundFactoryTests);
  group('run_engine (monotonic, breach)', runEngineTests);
  group('game_state (clearance, stamps, banking)', gameStateTests);
  group('pack_engine (pity, Dust, streak-7)', packTests);
  group('ad_service (interstitial gate)', adTests);
  print('');
  print('$_passed passed, ${_failures.length} failed');
  if (_failures.isNotEmpty) {
    for (final f in _failures) {
      print('  - $f');
    }
    exit(1);
  }
}
