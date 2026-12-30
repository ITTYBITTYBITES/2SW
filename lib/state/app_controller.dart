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
import '../data/gear_catalog.dart';
import '../data/operatives.dart';
import '../widgets/gift_sheet.dart';

import '../services/ad_service.dart' as live_ads;
import '../services/analytics_service.dart';
import '../services/audio_service.dart' as live_audio;
import '../services/billing_service.dart' as live_billing;
import '../services/leaderboard_service.dart' as live_lb;
import '../services/web_storage.dart';

class AppController extends ChangeNotifier {
  GameState _state = const GameState();
  bool _loaded = false;
  String? _startupNotice;

  @visibleForTesting
  set testState(GameState state) => _state = state;

  /// Non-fatal startup problem (gateway init / save load) worth
  /// surfacing once; the app always starts regardless.
  String? get startupNotice => _startupNotice;

  /// Phase 3: Live AdMob, Play Billing, Leaderboard, and Audio adapters (fallback to NoOp on web).
  /// Non-final so a gateway whose initialize() throws at startup can
  /// be swapped for its NoOp counterpart instead of blocking launch.
  AdGateway adGateway = kIsWeb ? NoOpAdGateway() : live_ads.AdMobGateway();
  BillingGateway billingGateway =
      (kIsWeb || !kReleaseMode) ? NoOpBillingGateway() : live_billing.PlayBillingGateway();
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

  // Controller-side persisted day markers (no GameState schema change):
  // last completed-run day (return streak / comeback), daily-pack day,
  // and per-theme trial grant days.
  static const String _activityKey = 'last_activity_day.txt';
  String? _lastActivityDay;
  static const String _dailyPackKey = 'daily_pack_day.txt';
  String? _dailyPackDay;

  /// Daily pack (docs/02 §3): once per UTC day from the Hub.
  bool get dailyPackAvailableToday =>
      _dailyPackDay != utcDayKey(DateTime.now());

  static const String _trialDaysKey = 'trial_days.txt';
  final Map<String, String> _trialDays = {};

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
        // localStorage-backed web storage (conditional import; the
        // factory falls back to MemoryStorageService if localStorage
        // is unavailable, so web launch never bricks).
        _storage = createWebStorage();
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
      final storedActivity = await _storage!.read(_activityKey);
      if (storedActivity != null && storedActivity.trim().isNotEmpty) {
        _lastActivityDay = storedActivity.trim();
      }
      final storedDailyPack = await _storage!.read(_dailyPackKey);
      if (storedDailyPack != null && storedDailyPack.trim().isNotEmpty) {
        _dailyPackDay = storedDailyPack.trim();
      }
      final storedTrialDays = await _storage!.read(_trialDaysKey);
      if (storedTrialDays != null && storedTrialDays.trim().isNotEmpty) {
        for (final part in storedTrialDays.split(',')) {
          final kv = part.split('=');
          if (kv.length == 2 && kv[0].isNotEmpty) {
            _trialDays[kv[0].trim()] = kv[1].trim();
          }
        }
      }
      // Welcome gift (docs/03 §4): first launch +100 XP and the
      // FIRST WITNESS frame, claimed exactly once.
      if (!_state.welcomeGiftClaimed) {
        final claimed = [..._state.claimedMilestoneIds];
        if (!claimed.contains('welcome')) claimed.add('welcome');
        _state = _state.copyWith(
          xp: _state.xp + 100,
          welcomeGiftClaimed: true,
          activeFrameId: 'first_witness',
          claimedMilestoneIds: claimed,
        );
        await _storage!.write(gameStateKey, _state.encode());
      }
      final logsRaw = await _storage?.read(_unlockedLogsKey);
      if (logsRaw != null && logsRaw.trim().isNotEmpty) {
        _unlockedLogIds.addAll(logsRaw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty));
      }
      final gearRaw = await _storage?.read(_unlockedGearKey);
      if (gearRaw != null && gearRaw.trim().isNotEmpty) {
        _unlockedGearIds.addAll(gearRaw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty));
      }
      final equippedRaw = await _storage?.read(_equippedGearKey);
      if (equippedRaw != null && equippedRaw.trim().isNotEmpty) {
        for (final part in equippedRaw.split(',')) {
          final kv = part.split('=');
          if (kv.length == 2 && kv[0].isNotEmpty && kv[1].isNotEmpty) {
            _equippedGear[kv[0].trim()] = kv[1].trim();
          }
        }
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

  /// Persist + notify. A failed write (disk full, revoked storage,
  /// transient platform error) is logged instead of escaping as an
  /// unhandled async error: every caller fires this unawaited or
  /// without a try/catch, and a save failure must never take the UI
  /// down mid-flow. The in-memory state is already authoritative for
  /// the session.
  Future<void> _save() async {
    try {
      await _storage?.write(gameStateKey, _state.encode());
    } catch (e, st) {
      debugPrint('[Save] state write failed: $e\n$st');
    }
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
    final ads = adGateway;
    if (ads is live_ads.AdMobGateway) {
      unawaited(ads.dispose());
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
  /// Also grants (docs/02 §6, docs/03 §3-5): per-run Star Beans, milestone XP
  /// (rank-up / depth tier / streak / prestige), comeback + return-streak
  /// cadence rewards, and one ad-punchcard stamp for the day.
  Future<GiftSheetData?> finishRun(RunResult result,
      {int bonusCoins = 0}) async {
    final beforeBestDepth = _state.bestDepth;
    final beforeClearance = _state.clearance.id;
    final beforeBestStreak = _state.bestStreak;
    final beforePrestige = _state.clearanceInfo.prestigeStars;
    // Exact Star Bean balance before ANY grant this banking pass (run beans,
    // cadence, pack bonuses, punchcard completion). The gift sheet
    // displays this delta verbatim, so display can never drift from
    // the real balance change.
    final coinsBeforeRun = _state.coins;
    final now = DateTime.now();
    final today = utcDayKey(now);
    final lastActivity = _lastActivityDay;
    final comeback =
        lastActivity != null && _daysBetween(lastActivity, today) >= 3;

    var next = _state.bankRun(
      xpEarned: result.xpEarned,
      correct: result.correct,
      shown: result.shown,
      maxDepth: result.maxDepth,
      runBestStreak: result.bestStreak,
      runDistance: result.distance,
      zeroBlink: result.zeroBlink,
      caseCleared: result.caseCleared,
      now: now,
      attributeOutcomes: result.attributeOutcomes,
    );
    _state = next;
    final clearanceAfterBank = _state.clearance.id;
    final prestigeAfterBank = _state.clearanceInfo.prestigeStars;

    // Star Beans (docs/02 §6): +10/run, +20 new best depth, +50 case
    // clear, plus any UI-layer burst bonus (Stroop Gauntlet).
    final newBestDepth = result.maxDepth > beforeBestDepth;
    final coinsGranted = 10 +
        (newBestDepth ? 20 : 0) +
        (result.caseCleared ? 50 : 0) +
        bonusCoins;
    _state = _state.copyWith(coins: _state.coins + coinsGranted);

    // Return streak (docs/03 §3): consecutive UTC days with a completed run.
    final int streakDays;
    if (lastActivity == today) {
      streakDays = _state.dailyStreakDays < 1 ? 1 : _state.dailyStreakDays;
    } else if (lastActivity != null &&
        _daysBetween(lastActivity, today) == 1) {
      streakDays = _state.dailyStreakDays + 1;
    } else {
      streakDays = 1;
    }
    _state = _state.copyWith(dailyStreakDays: streakDays);
    _lastActivityDay = today;
    await _storage?.write(_activityKey, today);

    final claimed = [..._state.claimedMilestoneIds];
    var milestoneXp = 0;
    var cadenceGranted = false;

    // Return-streak cadence (docs/03 §3 table), once per streak cycle.
    const cadence = {
      3: [150, 50],
      7: [300, 150],
      14: [500, 300],
      30: [1000, 500],
    };
    final cadenceReward = cadence[streakDays];
    if (cadenceReward != null) {
      final cycleStart = _shiftDay(today, -(streakDays - 1));
      final id = 'return_$streakDays' '_$cycleStart';
      if (!claimed.contains(id)) {
        claimed.add(id);
        cadenceGranted = true;
        milestoneXp += cadenceReward[0];
        _state = _state.copyWith(
          coins: _state.coins + cadenceReward[1],
          activePaletteId:
          streakDays == 7 ? 'return_signal' : _state.activePaletteId,
          activeFrameId: streakDays == 14
              ? 'seven_day'
              : (streakDays == 30 ? 'thirty_day' : _state.activeFrameId),
        );
      }
    }

    // Milestone XP (docs/03 §4), each claimed id granted exactly once.
    final crossedTiers = _tiersBetween(beforeBestDepth, result.maxDepth);
    for (final tier in crossedTiers) {
      final id = 'depth_$tier';
      if (!claimed.contains(id)) {
        claimed.add(id);
        milestoneXp += 50;
      }
    }
    for (final t in [6, 10, 15, 20, 25]) {
      if (beforeBestStreak < t && _state.bestStreak >= t) {
        final id = 'streak_$t';
        if (!claimed.contains(id)) {
          claimed.add(id);
          milestoneXp += 25;
        }
      }
    }
    if (clearanceAfterBank != beforeClearance) {
      final id = 'rank_$clearanceAfterBank';
      if (!claimed.contains(id)) {
        claimed.add(id);
        milestoneXp += 100;
      }
    }
    for (var star = beforePrestige + 1; star <= prestigeAfterBank; star++) {
      final id = 'prestige_$star';
      if (!claimed.contains(id)) {
        claimed.add(id);
        milestoneXp += 500;
      }
    }
    if (comeback) milestoneXp += 100; // comeback envelope (docs/03 §3)
    _state = _state.copyWith(
      xp: _state.xp + milestoneXp,
      claimedMilestoneIds: claimed,
    );

    // Packs: EVERY earned pack opens and applies (case / depth tier /
    // 7-day streak / comeback can coincide in one run — earlier code
    // used `pack ??= openOne(...)`, which silently dropped every pack
    // after the first). `pack` keeps the highest-priority one for the
    // sheet; Star Bean display below uses the exact balance delta, so
    // multi-pack bean totals are reported correctly either way.
    // F1: openOne RETURNS the PackResult and `pack` is assigned here
    // in finishRun() scope (not captured/assigned inside the local
    // function), so Dart preserves type promotion on `pack` below.
    // Every earned pack is opened first; `pack ??= opened` then only
    // guards the assignment, never the opening.
    PackResult? pack;
    PackResult openOne(PackSource source) {
      final opened = _packEngine.openPack(_state, source);
      _state = _packEngine.applyPackResult(_state, opened);
      return opened;
    }

    if (result.caseCleared) {
      pack = openOne(PackSource.casePack);
    }
    if (crossedTiers.isNotEmpty) {
      final opened = openOne(PackSource.depth);
      pack ??= opened;
    }
    if (cadenceGranted && streakDays == 7) {
      final opened = openOne(PackSource.streak7);
      pack ??= opened;
    }
    if (comeback) {
      final opened = openOne(PackSource.comeback);
      pack ??= opened;
    }

    // One punchcard stamp per UTC day for completing a run (docs/03 §5).
    _state = _stampPunchcard(_state, todayKey: today);

    await _save();
    await leaderboardGateway.submitScore(
      depth: result.maxDepth,
      distance: result.distance,
      xp: result.xpEarned,
    );

    final rankedUp = _state.clearance.id != beforeClearance;
    final earnedGift = result.caseCleared ||
        rankedUp ||
        pack != null ||
        cadenceGranted ||
        comeback;
    if (!earnedGift) return null;

    if (pack != null && pack.wasDuplicate) {
      _state = _state.copyWith(coins: _state.coins + 50);
      await _save();
    }

    final packedOp = pack == null
        ? null
        : RosterCatalog.starter.operativeById(pack.outfit.operativeId);
    final setCompletionAfter = pack == null
        ? null
        : RosterCatalog.starter.setCompletion(_state, pack.outfit.operativeId);

    return GiftSheetData(
      title: result.caseCleared
          ? '${todaysCase.id} CLEARED'
          : (rankedUp
          ? '${_state.clearance.name} REACHED'
          : (comeback ? 'WELCOME BACK' : 'PACK EARNED')),
      subtitle: result.caseCleared
          ? 'Daily case complete. Next run: 2× XP.'
          : (rankedUp
          ? 'Clearance: ${_state.clearance.name} · ${_state.clearanceInfo.division}'
          : (comeback
          ? 'Comeback gift: pack + 100 XP. Return streak: $streakDays days.'
          : (cadenceGranted
          ? 'Return streak: $streakDays days.'
          : 'Depth tier reached.'))),
      headerLabel: pack != null ? 'REWARD BRIEFCASE' : 'CLASSIFIED ENVELOPE',
      artworkKey: pack != null ? 'crate_reward' : 'envelope_classified',
      categoryLabel: result.caseCleared
          ? 'DAILY CASE'
          : (pack != null
          ? pack.source.name.toUpperCase()
          : (comeback
          ? 'COMEBACK'
          : (cadenceGranted ? 'RETURN STREAK' : 'RANK UP'))),
      xpReward:
      result.xpEarned + (result.caseCleared ? 250 : 0) + milestoneXp,
      nextRunDoubleArmed: result.caseCleared,
      // CASE ACE seal is earned at 7 clears (core stamp rule) — only
      // show it then, not on every case clear.
      stampName: (result.caseCleared && _state.casesCleared >= 7)
          ? 'CASE ACE'
          : (cadenceGranted && streakDays == 3 ? 'RETURNING WITNESS' : null),
      frameName: cadenceGranted && streakDays == 14
          ? 'SEVEN-DAY WITNESS'
          : (cadenceGranted && streakDays == 30 ? 'THIRTY-DAY WITNESS' : null),
      paletteName:
      cadenceGranted && streakDays == 7 ? 'RETURN SIGNAL' : null,
      pack: pack,
      // Exact delta incl. run coins + cadence + ALL pack bonuses +
      // punchcard completion bonus (if the 5th stamp landed this run).
      // `coinsGranted` alone under-reported by the pack/punchcard coins.
      coinsEarned: _state.coins - coinsBeforeRun,
      // Updated total so the briefcase can read "+X Star Beans ·
      // balance Y" instead of an internal delta.
      beanBalanceAfter: _state.coins,
      setName: packedOp?.name,
      setCompletionAfter: setCompletionAfter,
      nextUnlockHint: nextGearUnlock != null
          ? 'Next gear unlock: ${nextGearUnlock!.name} (${nextGearUnlock!.starBeanPrice} Star Beans)'
          : null,
    );
  }

  List<int> _tiersBetween(int before, int after) {
    const tiers = [10, 15, 20, 25, 30, 40, 50];
    return tiers.where((t) => before < t && after >= t).toList();
  }

  DateTime _dayUtc(String dayKey) => DateTime.parse('${dayKey}T00:00:00Z');

  int _daysBetween(String fromDay, String toDay) =>
      _dayUtc(toDay).difference(_dayUtc(fromDay)).inDays;

  String _shiftDay(String dayKey, int days) =>
      utcDayKey(_dayUtc(dayKey).add(Duration(days: days)));

  /// Ad-punchcard (docs/03 §5): one stamp per UTC day (by run or by
  /// rewarded ad), 5 stamps in a season grants the starter outfit
  /// (guaranteed) + 200 Star Beans. Returns the updated state; callers save.
  GameState _stampPunchcard(GameState state, {String? todayKey}) {
    final today = todayKey ?? utcDayKey(DateTime.now());
    final nowUtc = DateTime.now().toUtc();
    final season =
        '${nowUtc.year}-${nowUtc.month.toString().padLeft(2, '0')}';
    var card = Map<String, dynamic>.from(state.punchcard);
    if (card['season'] != season) {
      card = <String, dynamic>{
        'season': season,
        'stamps': 0,
        'lastStampDay': null,
        'claimed': false,
      };
    }
    if (card['claimed'] == true || card['lastStampDay'] == today) {
      return state.copyWith(punchcard: card);
    }
    final stamps = ((card['stamps'] as num?)?.toInt() ?? 0) + 1;
    card['stamps'] = stamps;
    card['lastStampDay'] = today;
    var coins = state.coins;
    var owned = state.ownedOutfitIds;
    if (stamps >= 5) {
      card['claimed'] = true;
      coins += 200;
      if (!owned.contains('volt_starter')) {
        owned = [...owned, 'volt_starter'];
      }
    }
    return state.copyWith(punchcard: card, coins: coins, ownedOutfitIds: owned);
  }

  /// Returns the punchcard coins landed by this call's stamp
  /// (+200 when the stamp completes the card, else 0) so callers
  /// can surface the bonus instead of granting it silently (F9).
  Future<int> applyDoubleXp(int runXpEarned) async {
    if (runXpEarned <= 0) return 0;
    _state = _state.copyWith(xp: _state.xp + runXpEarned);
    final coinsBeforeStamp = _state.coins;
    _state = _stampPunchcard(_state);
    final punchcardCoins = _state.coins - coinsBeforeStamp;
    await _save();
    return punchcardCoins;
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
        _state = _stampPunchcard(_state, todayKey: today);
        await _save();
        return true;
      }
      final earned = await withBgmDuckedForAd(
          () => adGateway.showRewarded(RewardedSurface.crate));
      if (!earned) return false;
      AnalyticsService.logRewardedEarned('crate');
      _state = _state.copyWith(xp: _state.xp + 250, lastCrateClaim: today);
      _state = _stampPunchcard(_state, todayKey: today);
      await _save();
      return true;
    } finally {
      _crateClaiming = false;
    }
  }

  /// Run an ad show with the BGM bed ducked (paused) for its
  /// duration, resumed afterwards. No-op for non-live gateways
  /// (web/NoOp). Always restores, even if the show throws.
  Future<T> withBgmDuckedForAd<T>(Future<T> Function() action) async {
    final gateway = audioGateway;
    final live = gateway is live_audio.LiveAudioGateway ? gateway : null;
    if (live != null) await live.duckBgmForAd();
    try {
      return await action();
    } finally {
      if (live != null) await live.restoreBgmAfterAd();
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

  /// Daily pack from the Hub (docs/02 §3: once per UTC day).
  /// Returns null when today's daily pack was already opened.
  Future<GiftSheetData?> openDailyPack() async {
    if (!dailyPackAvailableToday) return null;
    final pack = _packEngine.openPack(_state, PackSource.daily);
    _state = _packEngine.applyPackResult(_state, pack);
    _dailyPackDay = utcDayKey(DateTime.now());
    await _storage?.write(_dailyPackKey, _dailyPackDay!);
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
      beanBalanceAfter: _state.coins,
      setName: op?.name,
      setCompletionAfter:
      RosterCatalog.starter.setCompletion(_state, pack.outfit.operativeId),
    );
  }

  /// Coin-shop purchase (docs/02 §6): coinShop pieces only, never pack
  /// pieces. Returns false when unowned-check / balance fails.
  Future<bool> purchaseCoinOutfit(String outfitId) async {
    final outfit = RosterCatalog.starter.outfitById(outfitId);
    if (outfit == null || !outfit.coinShop || _state.ownsOutfit(outfitId)) {
      return false;
    }
    if (_state.coins < outfit.coinCost) return false;
    _state = _state.copyWith(
      coins: _state.coins - outfit.coinCost,
      ownedOutfitIds: [..._state.ownedOutfitIds, outfitId],
    );
    await _save();
    return true;
  }

  /// Dust forge (docs/02 §4): random unowned piece of the chosen
  /// rarity via PackEngine.forge + applyForge. Null when unaffordable
  /// or nothing unowned of that rarity remains.
  Future<Outfit?> forgeOutfit(Rarity rarity) async {
    final forged = _packEngine.forge(_state, rarity);
    if (forged == null) return null;
    _state = _packEngine.applyForge(_state, forged);
    await _save();
    return forged;
  }

  bool _trialInFlight = false;

  Future<(bool, int)> grantTrial(String themeId) async {
    if (_trialInFlight) return (false, 0);
    _trialInFlight = true;
    try {
      // No rewarded ads on web (and no trials as a knock-on).
      if (kIsWeb) return (false, 0);
      final today = utcDayKey(DateTime.now());
      // Once per optic per UTC day (docs/02 §5), and never while a
      // trial for this theme is already active.
      if (_trialDays[themeId] == today) return (false, 0);
      if (_state.isTrialActiveFor(themeId, DateTime.now())) return (false, 0);
      // Dedicated trial surface: the core RewardedSurface enum has no
      // themeTrial value and core edits beyond the two Pass-1 fixes
      // are out of scope, so the trial goes through the rewarded
      // gateway labelled themeTrial (the AdMob adapter ignores the
      // surface value; only the reward outcome matters).
      debugPrint('[Trial] themeTrial rewarded surface for $themeId');
      final earned = await withBgmDuckedForAd(
          () => adGateway.showRewarded(RewardedSurface.doubleXp));
      if (!earned) return (false, 0);
      AnalyticsService.logRewardedEarned('theme_trial');
      final now = DateTime.now().toUtc();
      final expiry = now.add(const Duration(hours: 24)).toIso8601String();
      _state = _state.copyWith(
        trials: {..._state.trials, themeId: expiry},
      );
      final coinsBeforeStamp = _state.coins;
      _state = _stampPunchcard(_state, todayKey: today);
      final punchcardCoins = _state.coins - coinsBeforeStamp;
      _trialDays[themeId] = today;
      await _storage?.write(
        _trialDaysKey,
        _trialDays.entries.map((e) => '${e.key}=${e.value}').join(','),
      );
      await _save();
      return (true, punchcardCoins);
    } finally {
      _trialInFlight = false;
    }
  }

  // Phase 2: Operative lore logs & 3-slot gear loadout state
  final Set<String> _unlockedLogIds = {};
  Set<String> get unlockedLogIds => Set.unmodifiable(_unlockedLogIds);

  final Set<String> _unlockedGearIds = {
    'gear_optic_tac_glasses',
    'gear_rig_comms_harness',
    'gear_tag_field_jacket',
  };
  Set<String> get unlockedGearIds => Set.unmodifiable(_unlockedGearIds);

  final Map<String, String> _equippedGear = {
    'optics': 'gear_optic_tac_glasses',
    'rig': 'gear_rig_comms_harness',
    'fieldTag': 'gear_tag_field_jacket',
  };
  Map<String, String> get equippedGear => Map.unmodifiable(_equippedGear);

  static const String _unlockedLogsKey = 'unlocked_logs.txt';
  static const String _unlockedGearKey = 'unlocked_gear.txt';
  static const String _equippedGearKey = 'equipped_gear.txt';

  GearItem? get nextGearUnlock {
    try {
      return GearCatalog.seeded.items.firstWhere((i) => !_unlockedGearIds.contains(i.id));
    } catch (_) {
      return null;
    }
  }

  bool isLogUnlocked(String logId) => _unlockedLogIds.contains(logId);
  bool isGearUnlocked(String gearId) => _unlockedGearIds.contains(gearId);
  String? equippedGearIdForSlot(String slot) => _equippedGear[slot];

  Future<(bool, String)> declassifyLog(String logId, int costBeans) async {
    if (_unlockedLogIds.contains(logId)) return (true, 'Already declassified.');
    if (_state.coins < costBeans) {
      return (false, 'Insufficient Star Beans (need $costBeans, have ${_state.coins}).');
    }
    _state = _state.copyWith(coins: _state.coins - costBeans);
    _unlockedLogIds.add(logId);
    await _storage?.write(_unlockedLogsKey, _unlockedLogIds.join(','));
    await _save();
    notifyListeners();
    return (true, 'Log declassified successfully!');
  }

  /// Phase 4c Dead Drop: completing a sequence declassifies the
  /// next dossier log (in profile order) whose milestone depth the
  /// player has already reached — free, no bean cost. Returns the
  /// newly unlocked entry (for the debrief callout), or null when
  /// no eligible locked log remains.
  OperativeLoreEntry? unlockNextLogFromDeadDrop(OperativeProfile profile) {
    OperativeLoreEntry? next;
    for (final entry in profile.logEntries) {
      if (!_unlockedLogIds.contains(entry.id) &&
          _state.bestDepth >= entry.milestoneDepth) {
        next = entry;
        break;
      }
    }
    if (next == null) return null;
    _unlockedLogIds.add(next.id);
    final pending =
        _storage?.write(_unlockedLogsKey, _unlockedLogIds.join(','));
    if (pending != null) unawaited(pending);
    unawaited(_save());
    notifyListeners();
    return next;
  }

  Future<(bool, String)> unlockAndEquipGear(GearItem item) async {
    final isUnlocked = _unlockedGearIds.contains(item.id);
    if (!isUnlocked) {
      if (_state.coins < item.starBeanPrice) {
        return (false, 'Insufficient Star Beans (need ${item.starBeanPrice}, have ${_state.coins}).');
      }
      _state = _state.copyWith(coins: _state.coins - item.starBeanPrice);
      _unlockedGearIds.add(item.id);
      await _storage?.write(_unlockedGearKey, _unlockedGearIds.join(','));
    }
    _equippedGear[item.slot] = item.id;
    final equippedStr = _equippedGear.entries.map((e) => '${e.key}=${e.value}').join(',');
    await _storage?.write(_equippedGearKey, equippedStr);
    await _save();
    notifyListeners();
    return (true, isUnlocked ? 'Equipped ${item.name}!' : 'Unlocked and equipped ${item.name} for ${item.starBeanPrice} Star Beans!');
  }
}
