// Phase 2 glue: connects lib/core (pure Dart) to the Flutter UI.
// All rank / badge / division / entitlement math stays in lib/core —
// this controller only loads, banks, and reports.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../core/ad_service.dart';
import '../core/audio_service.dart';
import '../core/billing_service.dart';
import '../core/daily_case.dart';
import '../core/game_state.dart';
import '../core/leaderboard_service.dart';
import '../core/pack_engine.dart';
import '../core/roster_catalog.dart';
import '../core/run_engine.dart';
import '../core/storage_service.dart';
import '../widgets/gift_sheet.dart';

import '../services/ad_service.dart' as live_ads;
import '../services/audio_service.dart' as live_audio;
import '../services/billing_service.dart' as live_billing;
import '../services/leaderboard_service.dart' as live_lb;

class AppController extends ChangeNotifier {
  GameState _state = const GameState();
  bool _loaded = false;
  String? _startupNotice;

  /// Non-fatal startup problem (gateway init / save load) worth
  /// surfacing once; the app always starts regardless.
  String? get startupNotice => _startupNotice;

  /// Phase 3: Live AdMob, Play Billing, Leaderboard, and Audio adapters (fallback to NoOp on web).
  /// Non-final so a gateway whose initialize() throws at startup can
  /// be swapped for its NoOp counterpart instead of blocking launch.
  AdGateway adGateway = kIsWeb ? NoOpAdGateway() : live_ads.AdMobGateway();
  BillingGateway billingGateway =
      kIsWeb ? NoOpBillingGateway() : live_billing.PlayBillingGateway();
  LeaderboardGateway leaderboardGateway =
      kIsWeb ? NoOpLeaderboardGateway() : live_lb.PlayGamesLeaderboardGateway();
  final AudioGateway audioGateway =
      kIsWeb ? NoOpAudioGateway() : live_audio.LiveAudioGateway();

  final PackEngine _packEngine = PackEngine(catalog: RosterCatalog.starter);
  StorageService? _storage;
  static const String _avatarKey = 'avatar_id.txt';
  String _avatarId = 'op_01';
  static const String _callsignKey = 'callsign_changed_day.txt';
  String? _callsignChangedDay;

  /// True once the callsign was changed today (UTC) — docs/02 §1
  /// allows one callsign change per UTC day.
  bool get callsignChangedToday =>
      _callsignChangedDay != null &&
      _callsignChangedDay == utcDayKey(DateTime.now());

  GameState get state => _state;
  bool get loaded => _loaded;

  /// Active optic after expiry reversion: an expired trial/season
  /// theme renders as the always-owned 'volt' instead of leaking.
  String get effectiveThemeId =>
      _themeIsEligible(_state.activeThemeId) ? _state.activeThemeId : 'volt';
  String get avatarId => _avatarId;
  DailyCase get todaysCase => dailyCaseFor(DateTime.now());
  bool get dailyAvailable =>
      isDailyAvailable(_state.lastDailyClaim, DateTime.now());

  Future<void> load() async {
    // Wire Play purchase confirmations into state BEFORE initialize()
    // subscribes to purchaseStream, so no confirmed purchase is lost.
    final liveBilling = billingGateway;
    if (liveBilling is live_billing.PlayBillingGateway) {
      liveBilling.onPurchaseConfirmed = (productId) {
        unawaited(_applyConfirmedPurchase(productId));
      };
      liveBilling.onPurchasesRestored = (productIds) {
        unawaited(_applyConfirmedRestore(productIds));
      };
    }
    // Each gateway init is guarded: a throwing AdMob/IAP/Play Games
    // init must never block launch (fall back to NoOp + notice).
    try {
      await adGateway.initialize();
    } catch (e, st) {
      debugPrint('[AdGateway Init FAILED] $e\n$st');
      adGateway = NoOpAdGateway();
      _startupNotice ??= 'Ads unavailable this session.';
    }
    try {
      await billingGateway.initialize();
    } catch (e, st) {
      debugPrint('[BillingGateway Init FAILED] $e\n$st');
      billingGateway = NoOpBillingGateway();
      _startupNotice ??= 'Store unavailable this session.';
    }
    try {
      await leaderboardGateway.initialize();
    } catch (e, st) {
      debugPrint('[LeaderboardGateway Init FAILED] $e\n$st');
      leaderboardGateway = NoOpLeaderboardGateway();
      _startupNotice ??= 'Leaderboard unavailable this session.';
    }
    try {
      await audioGateway.initialize();
    } catch (e, st) {
      debugPrint('[AudioGateway Init FAILED] $e\n$st');
    }
    try {
      if (kIsWeb) {
        _storage = MemoryStorageService(); // localStorage adapter: Phase 4
      } else {
        final dir = await getApplicationDocumentsDirectory();
        _storage = FileStorageService(dir.path);
        // One-time tolerant legacy import (docs/04 §7).
        final legacy = FileStorageService(dir.path);
        // FileStorageService has no raw read by path other than key; the
        // legacy file lives beside game_state.json under the same key.
        final raw = await legacy.read('progress.cfg');
        if (raw != null) {
          final merged = importLegacyProgressCfg(raw, base: const GameState());
          if (merged != null) {
            _state = merged;
            await _storage!.write(gameStateKey, _state.encode());
            try {
              final legacyFile = File('${dir.path}/progress.cfg');
              if (await legacyFile.exists()) {
                final retired = File('${dir.path}/progress.cfg.migrated');
                if (await retired.exists()) {
                  await retired.delete();
                }
                await legacyFile.rename(retired.path);
              }
            } catch (e) {
              debugPrint('[LegacyImport] Failed to retire progress.cfg: $e');
            }
          }
        }
      }
      _state = await loadGameState(_storage!);
      final storedAvatar = await _storage!.read(_avatarKey);
      if (storedAvatar != null && storedAvatar.trim().isNotEmpty) {
        _avatarId = storedAvatar.trim();
      }
      final storedCallsignDay = await _storage!.read(_callsignKey);
      if (storedCallsignDay != null && storedCallsignDay.trim().isNotEmpty) {
        _callsignChangedDay = storedCallsignDay.trim();
      }
    } catch (e, st) {
      // Corrupt/unreadable save must not brick launch: start fresh for
      // this session and surface a non-fatal notice.
      debugPrint('[LoadGameState FAILED] $e\n$st');
      _state = const GameState();
      _storage ??= MemoryStorageService();
      _startupNotice ??=
          'Saved progress could not be loaded. Starting fresh this session.';
    }
    // Expired trial/season themes revert to the owned default (volt).
    _revertIneligibleTheme();
    try {
      audioGateway.updateSettings(_state.settings);
    } catch (e, st) {
      debugPrint('[AudioGateway Settings FAILED] $e\n$st');
    }
    _loaded = true;
    notifyListeners();
    // Auto-restore on launch so a reinstall / cleared-data purchase is
    // re-applied from Play even before the user taps Restore. Held
    // unawaited: restore batches arrive async on purchaseStream.
    // (Theme-expiry reversion on load is included here because it
    // must run before first frame; see _revertIneligibleTheme.)
    if (!kIsWeb) {
      unawaited(restorePurchases());
    }
  }

  /// If the active optic is a trial/season theme whose entitlement has
  /// expired, revert to 'volt' (always owned) and persist.
  void _revertIneligibleTheme() {
    final activeId = _state.activeThemeId;
    if (activeId == 'volt' || _themeIsEligible(activeId)) return;
    _state = _state.copyWith(activeThemeId: 'volt');
    unawaited(_save());
  }

  bool _themeIsEligible(String themeId) {
    if (_state.hasAllThemes) return true;
    final now = DateTime.now();
    if (_state.isTrialActiveFor(themeId, now)) return true;
    switch (themeId) {
      case 'volt':
      case 'cyan':
      case 'gold':
      case 'violet':
      case 'crimson':
        final unlockXp = const {
          'volt': 0,
          'cyan': 500,
          'gold': 1000,
          'violet': 2500,
          'crimson': 5000,
        }[themeId];
        return unlockXp != null && _state.xp >= unlockXp;
      case 'solaris':
      case 'chronos':
        return _state.isSeasonPassActive(now);
      case 'ice':
        return false; // trial-only (trial check above already ran)
      default:
        return false;
    }
  }

  Future<void> _applyConfirmedPurchase(String productId) async {
    _state = applyPurchase(_state, productId, DateTime.now().toUtc());
    await _save();
  }

  Future<void> _applyConfirmedRestore(List<String> productIds) async {
    if (productIds.isEmpty) return;
    _state = applyRestore(_state, productIds, DateTime.now());
    await _save();
  }

  Future<void> _save() async {
    await _storage?.write(gameStateKey, _state.encode());
    notifyListeners();
  }

  /// Docs/02 §1: 3–16 chars, letters/digits/underscore only, once per
  /// UTC day. Returns false (no state change) when any rule fails.
  Future<bool> updateCallsign(String value) async {
    final trimmed = value.trim().toUpperCase();
    if (trimmed.length < 3 || trimmed.length > 16) return false;
    if (!RegExp(r'^[A-Z0-9_]+$').hasMatch(trimmed)) return false;
    if (callsignChangedToday) return false;
    final today = utcDayKey(DateTime.now());
    _state = _state.copyWith(callsign: trimmed);
    _callsignChangedDay = today;
    await _storage?.write(_callsignKey, today);
    await _save();
    return true;
  }

  Future<void> updateAffinity(Affinity affinity) async {
    _state = _state.copyWith(affinity: affinity);
    await _save();
  }

  Future<void> updateAvatar(String avatarId) async {
    final trimmed = avatarId.trim();
    if (trimmed.isEmpty) return;
    _avatarId = trimmed;
    await _storage?.write(_avatarKey, _avatarId);
    notifyListeners();
  }

  Future<void> markTrainingSeen() async {
    if (_state.hasSeenTraining) return;
    _state = _state.copyWith(hasSeenTraining: true);
    await _save();
  }

  void triggerHapticLight() {
    if (!_state.settings.vibration) return;
    debugPrint('[Haptic] lightImpact');
    unawaited(HapticFeedback.lightImpact());
  }

  void triggerHapticMedium() {
    if (!_state.settings.vibration) return;
    debugPrint('[Haptic] mediumImpact');
    unawaited(HapticFeedback.mediumImpact());
  }

  void triggerHapticHeavy() {
    if (!_state.settings.vibration) return;
    debugPrint('[Haptic] heavyImpact');
    unawaited(HapticFeedback.heavyImpact());
  }

  @override
  void dispose() {
    final gw = audioGateway;
    if (gw is live_audio.LiveAudioGateway) {
      unawaited(gw.dispose());
    }
    final bg = billingGateway;
    if (bg is live_billing.PlayBillingGateway) {
      unawaited(bg.dispose());
    }
    super.dispose();
  }

  Future<void> updateSettings(AppSettings settings) async {
    _state = _state.copyWith(settings: settings);
    audioGateway.updateSettings(settings);
    await _save();
  }

  Future<void> selectTheme(String themeId) async {
    _state = _state.copyWith(activeThemeId: themeId);
    await _save();
  }

  Future<void> equipOutfit(String operativeId, String outfitId) async {
    _state = _state.copyWith(
      equippedOutfitByOperative: {
        ..._state.equippedOutfitByOperative,
        operativeId: outfitId,
      },
    );
    await _save();
  }

  /// Config for a new RunEngine. Case runs evaluate the daily case.
  ({
    int shields,
    int multiplier,
    double speedOffset,
    bool isCaseRun,
    bool Function(RunSnapshot)? caseCheck
  }) runConfig({required bool isCaseRun}) {
    final daily = isCaseRun ? todaysCase : null;
    // Consume the one-shot daily double when a run actually starts
    // with it (this method is called once per run start, including
    // RUN AGAIN replays), so it can never become a permanent 2x.
    final armedDouble = _state.dailyDoubleNextRun;
    if (armedDouble) {
      _state = _state.copyWith(dailyDoubleNextRun: false);
      unawaited(_save());
    }
    return (
      shields: _state.shieldCount,
      multiplier: (_state.isSeasonPassActive(DateTime.now()) || armedDouble)
          ? 2
          : 1,
      speedOffset: _state.speedOffset,
      isCaseRun: isCaseRun,
      caseCheck: daily?.evaluate,
    );
  }

  /// Bank a finished run. Returns a gift sheet payload when the run
  /// earned a case reward / rank-up / pack drop, else null.
  /// Case-clear and new-best-depth-tier packs open here, once.
  Future<GiftSheetData?> finishRun(RunResult result) async {
    final beforeBestDepth = _state.bestDepth;
    final beforeClearance = _state.clearance.id;

    var next = _state.bankRun(
      xpEarned: result.xpEarned,
      correct: result.correct,
      shown: result.shown,
      maxDepth: result.maxDepth,
      runBestStreak: result.bestStreak,
      runDistance: result.distance,
      zeroBlink: result.zeroBlink,
      caseCleared: result.caseCleared,
      now: DateTime.now(),
      attributeOutcomes: result.attributeOutcomes,
    );
    _state = next;

    PackResult? pack;
    if (result.caseCleared) {
      pack = _packEngine.openPack(_state, PackSource.casePack);
      _state = _packEngine.applyPackResult(_state, pack);
    } else if (_crossedDepthTier(beforeBestDepth, result.maxDepth)) {
      pack = _packEngine.openPack(_state, PackSource.depth);
      _state = _packEngine.applyPackResult(_state, pack);
    }

    await _save();
    await leaderboardGateway.submitScore(
      depth: result.maxDepth,
      distance: result.distance,
      xp: result.xpEarned,
    );

    final rankedUp = _state.clearance.id != beforeClearance;
    final earnedGift = result.caseCleared || rankedUp || pack != null;
    if (!earnedGift) return null;

    final packedOp = pack == null
        ? null
        : RosterCatalog.starter.operativeById(pack.outfit.operativeId);
    final setCompletionAfter = pack == null
        ? null
        : RosterCatalog.starter.setCompletion(_state, pack.outfit.operativeId);

    return GiftSheetData(
      title: result.caseCleared
          ? '${todaysCase.id} CLEARED'
          : (rankedUp ? '${_state.clearance.name} REACHED' : 'PACK EARNED'),
      subtitle: result.caseCleared
          ? 'Daily case complete. Next run: 2× XP.'
          : (rankedUp
              ? 'Clearance: ${_state.clearance.name} · ${_state.clearanceInfo.division}'
              : 'Depth tier reached.'),
      headerLabel: pack != null ? 'REWARD BRIEFCASE' : 'CLASSIFIED ENVELOPE',
      artworkKey: pack != null ? 'crate_reward' : 'envelope_classified',
      categoryLabel: result.caseCleared
          ? 'DAILY CASE'
          : (pack != null ? pack.source.name.toUpperCase() : 'RANK UP'),
      xpReward: result.xpEarned + (result.caseCleared ? 250 : 0),
      nextRunDoubleArmed: result.caseCleared,
      // CASE ACE seal is earned at 7 clears (core stamp rule) — only
      // show it then, not on every case clear.
      stampName:
          (result.caseCleared && _state.casesCleared >= 7) ? 'CASE ACE' : null,
      pack: pack,
      coinsEarned: pack?.coinsGained ?? 0,
      setName: packedOp?.name,
      setCompletionAfter: setCompletionAfter,
    );
  }

  bool _crossedDepthTier(int before, int after) {
    const tiers = [10, 15, 20, 25, 30, 40, 50];
    return tiers.any((t) => before < t && after >= t);
  }

  Future<void> applyDoubleXp(int runXpEarned) async {
    if (runXpEarned <= 0) return;
    _state = _state.copyWith(xp: _state.xp + runXpEarned);
    await _save();
  }

  bool _crateClaiming = false;

  /// Reward Crate: Director free once/day; everyone else via gateway
  /// (Phase 2 NoOp returns false, so the crate stays locked).
  /// In-flight guard: lastCrateClaim is only stamped after the awaited
  /// ad, so a double-tap could otherwise double-grant.
  Future<bool> claimCrate() async {
    if (_crateClaiming) return false;
    _crateClaiming = true;
    try {
      final today = utcDayKey(DateTime.now());
      if (_state.lastCrateClaim == today) return false;
      if (_state.directorsAccess) {
        _state = _state.copyWith(
          xp: _state.xp + 250,
          lastCrateClaim: today,
        );
        await _save();
        return true;
      }
      final earned = await adGateway.showRewarded(RewardedSurface.crate);
      if (!earned) return false;
      _state = _state.copyWith(xp: _state.xp + 250, lastCrateClaim: today);
      await _save();
      return true;
    } finally {
      _crateClaiming = false;
    }
  }

  /// Record a shown interstitial (only ever called after a true show).
  Future<void> recordInterstitialShown(DateTime now) async {
    _state = _state.copyWith(lastInterstitialAt: now.toUtc().toIso8601String());
    await _save();
  }

  bool _purchaseInFlight = false;

  /// Start a Play purchase. In release the entitlement is applied when
  /// Play confirms via purchaseStream (see _applyConfirmedPurchase,
  /// wired in load()); the debug fallback below keeps local testing
  /// working where IAP is unavailable.
  Future<void> purchase(String productId) async {
    if (_purchaseInFlight) return;
    _purchaseInFlight = true;
    try {
      await billingGateway.purchase(productId);
      if (kDebugMode) {
        final now = DateTime.now().toUtc();
        _state = applyPurchase(_state, productId, now);
        await _save();
      }
    } finally {
      _purchaseInFlight = false;
    }
  }

  /// Restore: re-apply everything Play reports as owned, unioned with
  /// locally-known entitlements (idempotent; NoOp/web reports nothing
  /// new, so local flags simply re-apply).
  Future<void> restorePurchases() async {
    final local = <String>{
      if (_state.directorsAccess) 'directors_access',
      if (_state.removeAds) 'remove_ads',
      if (_state.seasonPassExpiry != null &&
          _state.isSeasonPassActive(DateTime.now()))
        'season_pass',
    };
    await billingGateway.restorePurchases();
    final active = <String>{...local};
    final gateway = billingGateway;
    if (gateway is live_billing.PlayBillingGateway) {
      active.addAll(gateway.restoredProductIds);
    }
    _state = applyRestore(_state, active, DateTime.now());
    await _save();
  }

  /// Daily pack from the Hub (once per UTC day — tracked by caller UI
  /// via lastDailyClaim is NOT used here; daily pack availability is
  /// surfaced on the Rig/Dossier in Phase 3. Phase 2: open one pack
  /// on demand from the Hub crate row only if the crate is not the
  /// pack source. Kept here for Phase 3 wiring.
  Future<GiftSheetData?> openDailyPack() async {
    final pack = _packEngine.openPack(_state, PackSource.daily);
    _state = _packEngine.applyPackResult(_state, pack);
    await _save();
    final op = RosterCatalog.starter.operativeById(pack.outfit.operativeId);
    return GiftSheetData(
      title: 'DAILY PACK OPENED',
      subtitle: 'Supply briefcase decrypted.',
      headerLabel: 'REWARD BRIEFCASE',
      artworkKey: 'crate_reward',
      categoryLabel: 'DAILY PACK',
      pack: pack,
      coinsEarned: pack.coinsGained,
      setName: op?.name,
      setCompletionAfter:
          RosterCatalog.starter.setCompletion(_state, pack.outfit.operativeId),
    );
  }

  bool _trialInFlight = false;

  Future<bool> grantTrial(String themeId) async {
    if (_trialInFlight) return false;
    _trialInFlight = true;
    try {
      // No rewarded ads on web (and no trials as a knock-on).
      if (kIsWeb) return false;
      final earned = await adGateway.showRewarded(RewardedSurface.doubleXp);
      if (!earned) return false;
      final now = DateTime.now().toUtc();
      final expiry = now.add(const Duration(hours: 24)).toIso8601String();
      _state = _state.copyWith(
        trials: {..._state.trials, themeId: expiry},
      );
      await _save();
      return true;
    } finally {
      _trialInFlight = false;
    }
  }
}
