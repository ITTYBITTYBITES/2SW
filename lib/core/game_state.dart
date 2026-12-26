// Phase 1 core: the single source of truth for The 2-Second Witness.
//
// Pure Dart. Rank, division, stamps, shield count, theme eligibility and
// isAdFree are all DERIVED from stored counters — never stored themselves.
// Schema mirrors docs/04_MONETIZATION_AND_STATE.md §6 (plus `zeroBlinkRuns`,
// the smallest counter needed to make the ZERO BLINK stamp derivable).

import 'dart:convert';

enum Affinity { color, shape, direction }

class AttributeStats {
  final int shown;
  final int correct;
  const AttributeStats({this.shown = 0, this.correct = 0});

  double get accuracy => shown == 0 ? 0.0 : correct / shown;

  AttributeStats add(bool wasCorrect) => AttributeStats(
        shown: shown + 1,
        correct: correct + (wasCorrect ? 1 : 0),
      );

  Map<String, dynamic> toJson() => {'shown': shown, 'correct': correct};

  factory AttributeStats.fromJson(Map<String, dynamic> json) => AttributeStats(
        shown: (json['shown'] as num?)?.toInt() ?? 0,
        correct: (json['correct'] as num?)?.toInt() ?? 0,
      );
}

class AppSettings {
  final bool soundFx;
  final bool music;
  final double sfxVolume;
  final double musicVolume;
  final bool vibration;

  const AppSettings({
    this.soundFx = true,
    this.music = true,
    this.sfxVolume = 0.6,
    this.musicVolume = 0.7,
    this.vibration = true,
  });

  Map<String, dynamic> toJson() => {
        'soundFx': soundFx,
        'music': music,
        'sfxVolume': sfxVolume,
        'musicVolume': musicVolume,
        'vibration': vibration,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
        soundFx: json['soundFx'] as bool? ?? true,
        music: json['music'] as bool? ?? true,
        sfxVolume: (json['sfxVolume'] as num?)?.toDouble() ?? 0.6,
        musicVolume: (json['musicVolume'] as num?)?.toDouble() ?? 0.7,
        vibration: json['vibration'] as bool? ?? true,
      );
}

/// Clearance tiers from docs/03_PROGRESSION_AND_SEASONAL.md §1.
/// Beyond ECHELON_VIII the next threshold is previous × 1.25 (rounded
/// to the nearest 1000), computed in [clearanceForXp].
class Clearance {
  final String id;
  final String name;
  final int threshold;
  const Clearance(this.id, this.name, this.threshold);

  static const recruit = Clearance('recruit', 'RECRUIT', 0);
  static const witness = Clearance('witness', 'WITNESS', 500);
  static const operative = Clearance('operative', 'OPERATIVE', 1000);
  static const ghost = Clearance('ghost', 'GHOST', 2500);
  static const prime = Clearance('prime', 'PRIME', 5000);
  static const echelon1 = Clearance('echelon_1', 'ECHELON I', 8000);
  static const echelon2 = Clearance('echelon_2', 'ECHELON II', 12000);
  static const echelon3 = Clearance('echelon_3', 'ECHELON III', 18000);
  static const echelon4 = Clearance('echelon_4', 'ECHELON IV', 26000);
  static const echelon5 = Clearance('echelon_5', 'ECHELON V', 36000);
  static const echelon6 = Clearance('echelon_6', 'ECHELON VI', 48000);
  static const echelon7 = Clearance('echelon_7', 'ECHELON VII', 64000);
  static const echelon8 = Clearance('echelon_8', 'ECHELON VIII', 84000);

  static const List<Clearance> base = [
    recruit,
    witness,
    operative,
    ghost,
    prime,
    echelon1,
    echelon2,
    echelon3,
    echelon4,
    echelon5,
    echelon6,
    echelon7,
    echelon8,
  ];

  /// Speed offset in seconds added to base exposure (docs/01 §1).
  /// Capped at PRIME's offset; Echelon/Prestige never go faster.
  double get speedOffset {
    switch (id) {
      case 'recruit':
        return 0.25;
      case 'witness':
        return 0.10;
      case 'operative':
        return 0.0;
      case 'ghost':
        return -0.15;
      default:
        return -0.30;
    }
  }
}

class ClearanceInfo {
  final Clearance clearance;
  final int nextThreshold; // exclusive upper bound of this band
  final String division; // I, II, III, or MAX for the top band
  final int prestigeStars; // floor(xp / 100000)

  const ClearanceInfo({
    required this.clearance,
    required this.nextThreshold,
    required this.division,
    required this.prestigeStars,
  });

  int get xpToNext => nextThreshold - 0; // caller subtracts xp
}

ClearanceInfo clearanceForXp(int xp) {
  final prestigeStars = xp < 0 ? 0 : xp ~/ 100000;
  Clearance current = Clearance.base.first;
  int next = Clearance.base[1].threshold;
  for (var i = 0; i < Clearance.base.length; i++) {
    final c = Clearance.base[i];
    final int upper;
    if (i + 1 < Clearance.base.length) {
      upper = Clearance.base[i + 1].threshold;
    } else {
      // Beyond ECHELON VIII: ×1.25 rounded to nearest 1000, repeatedly.
      int t = Clearance.base.last.threshold;
      while (t <= xp) {
        t = ((t * 1.25).roundToDouble() / 1000).round() * 1000;
      }
      upper = t;
    }
    if (xp < upper) {
      current = c;
      next = upper;
      break;
    }
    if (i == Clearance.base.length - 1) {
      // xp >= last base threshold; loop above already computed upper.
      current = c;
      next = upper;
    }
  }
  final fraction = (xp - current.threshold) / (next - current.threshold);
  final division =
      fraction < (1 / 3) ? 'I' : (fraction < (2 / 3) ? 'II' : 'III');
  return ClearanceInfo(
    clearance: current,
    nextThreshold: next,
    division: division,
    prestigeStars: prestigeStars,
  );
}

enum StampId {
  sharpEye,
  streakKeeper,
  deepDiver,
  zeroBlink,
  colourWatch,
  shapeEye,
  directionSense,
  multiCardMaster,
  caseAce,
  veteran,
  prestigeStar,
}

class Stamp {
  final StampId id;
  final String name;
  final bool earned;
  const Stamp(this.id, this.name, this.earned);
}

class GameState {
  final int schemaVersion;
  final int xp;
  final int totalCorrect;
  final int totalShown;
  final int runsCompleted;
  final int bestDistance;
  final int bestStreak;
  final int bestDepth;
  final int zeroBlinkRuns;
  final Map<String, AttributeStats> byAttribute;
  final int casesCleared;
  final String? lastDailyClaim;
  final String? lastCrateClaim;
  final String? lastInterstitialAt; // ISO-8601 UTC or null
  final int dailyStreakDays;
  final bool dailyDoubleNextRun;
  final bool welcomeGiftClaimed;
  final List<String> claimedMilestoneIds;
  final String callsign;
  final Affinity affinity;
  final int coins;
  final int dust;
  final List<String> ownedOutfitIds;
  final Map<String, String> equippedOutfitByOperative;
  final String activeThemeId;
  final String activePaletteId;
  final String activeFrameId;
  final Map<String, String> trials; // themeId -> ISO-8601 expiry
  final int pityNoRare;
  final int pityNoEpic;
  final Map<String, dynamic> punchcard; // season + stamps
  final bool directorsAccess;
  final bool removeAds;
  final String? seasonPassExpiry; // ISO-8601 UTC or null
  final bool hasSeenTraining;
  final AppSettings settings;

  const GameState({
    this.schemaVersion = 1,
    this.xp = 0,
    this.totalCorrect = 0,
    this.totalShown = 0,
    this.runsCompleted = 0,
    this.bestDistance = 0,
    this.bestStreak = 0,
    this.bestDepth = 0,
    this.zeroBlinkRuns = 0,
    this.byAttribute = const {
      'color': AttributeStats(),
      'shape': AttributeStats(),
      'direction': AttributeStats(),
    },
    this.casesCleared = 0,
    this.lastDailyClaim,
    this.lastCrateClaim,
    this.lastInterstitialAt,
    this.dailyStreakDays = 0,
    this.dailyDoubleNextRun = false,
    this.welcomeGiftClaimed = false,
    this.claimedMilestoneIds = const [],
    this.callsign = 'WITNESS_07',
    this.affinity = Affinity.direction,
    this.coins = 0,
    this.dust = 0,
    this.ownedOutfitIds = const [],
    this.equippedOutfitByOperative = const {},
    this.activeThemeId = 'volt',
    this.activePaletteId = 'grid',
    this.activeFrameId = 'first_witness',
    this.trials = const {},
    this.pityNoRare = 0,
    this.pityNoEpic = 0,
    this.punchcard = const {'season': '2026-01', 'stamps': 0},
    this.directorsAccess = false,
    this.removeAds = false,
    this.seasonPassExpiry,
    this.hasSeenTraining = false,
    this.settings = const AppSettings(),
  });

  // --- Derived entitlements (docs/04 §2) ---------------------------------
  bool get isAdFree => directorsAccess || removeAds;

  bool isSeasonPassActive(DateTime now) =>
      seasonPassExpiry != null &&
      DateTime.parse(seasonPassExpiry!).toUtc().isAfter(now.toUtc());

  int get shieldCount => directorsAccess ? 4 : 3;
  bool get hasAllThemes => directorsAccess;

  // --- Derived progression (docs/03 §1-2) -------------------------------
  ClearanceInfo get clearanceInfo => clearanceForXp(xp);
  Clearance get clearance => clearanceInfo.clearance;
  int get xpToNext => clearanceInfo.nextThreshold - xp;
  double get speedOffset => clearance.speedOffset;

  double get accuracy => totalShown == 0 ? 0.0 : totalCorrect / totalShown;

  double attributeAccuracy(String key) => byAttribute[key]?.accuracy ?? 0.0;

  bool isTrialActiveFor(String themeId, DateTime now) {
    final expiry = trials[themeId];
    return expiry != null &&
        DateTime.parse(expiry).toUtc().isAfter(now.toUtc());
  }

  /// All 11 stamps, derived from stored counters only.
  List<Stamp> get stamps => [
        Stamp(StampId.sharpEye, 'SHARP EYE',
            accuracy >= 0.85 && totalShown >= 20),
        Stamp(StampId.streakKeeper, 'STREAK KEEPER', bestStreak >= 15),
        Stamp(StampId.deepDiver, 'DEEP DIVER', bestDepth >= 30),
        Stamp(StampId.zeroBlink, 'ZERO BLINK', zeroBlinkRuns >= 1),
        Stamp(
            StampId.colourWatch,
            'COLOUR WATCH',
            attributeAccuracy('color') >= 0.85 &&
                (byAttribute['color']?.shown ?? 0) >= 30),
        Stamp(
            StampId.shapeEye,
            'SHAPE EYE',
            attributeAccuracy('shape') >= 0.85 &&
                (byAttribute['shape']?.shown ?? 0) >= 30),
        Stamp(
            StampId.directionSense,
            'DIRECTION SENSE',
            attributeAccuracy('direction') >= 0.85 &&
                (byAttribute['direction']?.shown ?? 0) >= 30),
        Stamp(StampId.multiCardMaster, 'MULTI-CARD MASTER', bestDepth >= 26),
        Stamp(StampId.caseAce, 'CASE ACE', casesCleared >= 7),
        Stamp(StampId.veteran, 'VETERAN', runsCompleted >= 100),
        Stamp(StampId.prestigeStar, 'PRESTIGE STAR',
            clearanceInfo.prestigeStars >= 1),
      ];

  bool ownsOutfit(String id) => ownedOutfitIds.contains(id);

  // --- Purchases (applied by BillingService, kept here as pure state) ----
  GameState purchaseDirectorsAccess() => copyWith(directorsAccess: true);
  GameState purchaseRemoveAds() => copyWith(removeAds: true);
  GameState purchaseSeasonPass(DateTime now) => copyWith(
        seasonPassExpiry:
            now.toUtc().add(const Duration(days: 92)).toIso8601String(),
      );

  /// Supersession: never sell remove_ads after directors_access.
  bool canSell(String productId) {
    switch (productId) {
      case 'directors_access':
        return !directorsAccess;
      case 'remove_ads':
        return !directorsAccess && !removeAds;
      case 'season_pass':
        return !directorsAccess;
      default:
        return false;
    }
  }

  // --- Banking a finished run (see run_engine.RunResult) -----------------
  GameState bankRun({
    required int xpEarned,
    required int correct,
    required int shown,
    required int maxDepth,
    required int runBestStreak,
    required int runDistance,
    required bool zeroBlink,
    required bool caseCleared,
    required DateTime now,
    required Map<String, List<bool>> attributeOutcomes,
  }) {
    final updatedByAttribute = Map<String, AttributeStats>.from(byAttribute);
    for (final entry in attributeOutcomes.entries) {
      final current = updatedByAttribute[entry.key] ?? const AttributeStats();
      var next = current;
      for (final wasCorrect in entry.value) {
        next = next.add(wasCorrect);
      }
      updatedByAttribute[entry.key] = next;
    }
    return copyWith(
      xp: xp + xpEarned + (caseCleared ? 250 : 0),
      totalCorrect: totalCorrect + correct,
      totalShown: totalShown + shown,
      runsCompleted: runsCompleted + 1,
      bestDistance: runDistance > bestDistance ? runDistance : bestDistance,
      bestStreak: runBestStreak > bestStreak ? runBestStreak : bestStreak,
      bestDepth: maxDepth > bestDepth ? maxDepth : bestDepth,
      zeroBlinkRuns: zeroBlink ? zeroBlinkRuns + 1 : zeroBlinkRuns,
      byAttribute: updatedByAttribute,
      casesCleared: caseCleared ? casesCleared + 1 : casesCleared,
      lastDailyClaim: caseCleared
          ? now.toUtc().toIso8601String().substring(0, 10)
          : lastDailyClaim,
      dailyDoubleNextRun: caseCleared ? true : dailyDoubleNextRun,
    );
  }

  GameState copyWith({
    int? schemaVersion,
    int? xp,
    int? totalCorrect,
    int? totalShown,
    int? runsCompleted,
    int? bestDistance,
    int? bestStreak,
    int? bestDepth,
    int? zeroBlinkRuns,
    Map<String, AttributeStats>? byAttribute,
    int? casesCleared,
    String? lastDailyClaim,
    String? lastCrateClaim,
    String? lastInterstitialAt,
    int? dailyStreakDays,
    bool? dailyDoubleNextRun,
    bool? welcomeGiftClaimed,
    List<String>? claimedMilestoneIds,
    String? callsign,
    Affinity? affinity,
    int? coins,
    int? dust,
    List<String>? ownedOutfitIds,
    Map<String, String>? equippedOutfitByOperative,
    String? activeThemeId,
    String? activePaletteId,
    String? activeFrameId,
    Map<String, String>? trials,
    int? pityNoRare,
    int? pityNoEpic,
    Map<String, dynamic>? punchcard,
    bool? directorsAccess,
    bool? removeAds,
    String? seasonPassExpiry,
    bool? hasSeenTraining,
    AppSettings? settings,
  }) {
    return GameState(
      schemaVersion: schemaVersion ?? this.schemaVersion,
      xp: xp ?? this.xp,
      totalCorrect: totalCorrect ?? this.totalCorrect,
      totalShown: totalShown ?? this.totalShown,
      runsCompleted: runsCompleted ?? this.runsCompleted,
      bestDistance: bestDistance ?? this.bestDistance,
      bestStreak: bestStreak ?? this.bestStreak,
      bestDepth: bestDepth ?? this.bestDepth,
      zeroBlinkRuns: zeroBlinkRuns ?? this.zeroBlinkRuns,
      byAttribute: byAttribute ?? this.byAttribute,
      casesCleared: casesCleared ?? this.casesCleared,
      lastDailyClaim: lastDailyClaim ?? this.lastDailyClaim,
      lastCrateClaim: lastCrateClaim ?? this.lastCrateClaim,
      lastInterstitialAt: lastInterstitialAt ?? this.lastInterstitialAt,
      dailyStreakDays: dailyStreakDays ?? this.dailyStreakDays,
      dailyDoubleNextRun: dailyDoubleNextRun ?? this.dailyDoubleNextRun,
      welcomeGiftClaimed: welcomeGiftClaimed ?? this.welcomeGiftClaimed,
      claimedMilestoneIds: claimedMilestoneIds ?? this.claimedMilestoneIds,
      callsign: callsign ?? this.callsign,
      affinity: affinity ?? this.affinity,
      coins: coins ?? this.coins,
      dust: dust ?? this.dust,
      ownedOutfitIds: ownedOutfitIds ?? this.ownedOutfitIds,
      equippedOutfitByOperative:
          equippedOutfitByOperative ?? this.equippedOutfitByOperative,
      activeThemeId: activeThemeId ?? this.activeThemeId,
      activePaletteId: activePaletteId ?? this.activePaletteId,
      activeFrameId: activeFrameId ?? this.activeFrameId,
      trials: trials ?? this.trials,
      pityNoRare: pityNoRare ?? this.pityNoRare,
      pityNoEpic: pityNoEpic ?? this.pityNoEpic,
      punchcard: punchcard ?? this.punchcard,
      directorsAccess: directorsAccess ?? this.directorsAccess,
      removeAds: removeAds ?? this.removeAds,
      seasonPassExpiry: seasonPassExpiry ?? this.seasonPassExpiry,
      hasSeenTraining: hasSeenTraining ?? this.hasSeenTraining,
      settings: settings ?? this.settings,
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'xp': xp,
        'totalCorrect': totalCorrect,
        'totalShown': totalShown,
        'runsCompleted': runsCompleted,
        'bestDistance': bestDistance,
        'bestStreak': bestStreak,
        'bestDepth': bestDepth,
        'zeroBlinkRuns': zeroBlinkRuns,
        'byAttribute': byAttribute.map((k, v) => MapEntry(k, v.toJson())),
        'casesCleared': casesCleared,
        'lastDailyClaim': lastDailyClaim,
        'lastCrateClaim': lastCrateClaim,
        'lastInterstitialAt': lastInterstitialAt,
        'dailyStreakDays': dailyStreakDays,
        'dailyDoubleNextRun': dailyDoubleNextRun,
        'welcomeGiftClaimed': welcomeGiftClaimed,
        'claimedMilestoneIds': claimedMilestoneIds,
        'callsign': callsign,
        'affinity': affinity.name,
        'coins': coins,
        'dust': dust,
        'ownedOutfitIds': ownedOutfitIds,
        'equippedOutfitByOperative': equippedOutfitByOperative,
        'activeThemeId': activeThemeId,
        'activePaletteId': activePaletteId,
        'activeFrameId': activeFrameId,
        'trials': trials,
        'pityNoRare': pityNoRare,
        'pityNoEpic': pityNoEpic,
        'punchcard': punchcard,
        'directorsAccess': directorsAccess,
        'removeAds': removeAds,
        'seasonPassExpiry': seasonPassExpiry,
        'hasSeenTraining': hasSeenTraining,
        'settings': settings.toJson(),
      };

  factory GameState.fromJson(Map<String, dynamic> json) {
    Map<String, AttributeStats> parseAttributes(dynamic raw) {
      if (raw is! Map) {
        return const {
          'color': AttributeStats(),
          'shape': AttributeStats(),
          'direction': AttributeStats(),
        };
      }
      return raw.map(
        (k, v) => MapEntry(
          k.toString(),
          v is Map
              ? AttributeStats.fromJson(Map<String, dynamic>.from(v))
              : const AttributeStats(),
        ),
      );
    }

    return GameState(
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
      xp: (json['xp'] as num?)?.toInt() ?? 0,
      totalCorrect: (json['totalCorrect'] as num?)?.toInt() ?? 0,
      totalShown: (json['totalShown'] as num?)?.toInt() ?? 0,
      runsCompleted: (json['runsCompleted'] as num?)?.toInt() ?? 0,
      bestDistance: (json['bestDistance'] as num?)?.toInt() ?? 0,
      bestStreak: (json['bestStreak'] as num?)?.toInt() ?? 0,
      bestDepth: (json['bestDepth'] as num?)?.toInt() ?? 0,
      zeroBlinkRuns: (json['zeroBlinkRuns'] as num?)?.toInt() ?? 0,
      byAttribute: parseAttributes(json['byAttribute']),
      casesCleared: (json['casesCleared'] as num?)?.toInt() ?? 0,
      lastDailyClaim: json['lastDailyClaim'] as String?,
      lastCrateClaim: json['lastCrateClaim'] as String?,
      lastInterstitialAt: json['lastInterstitialAt'] as String?,
      dailyStreakDays: (json['dailyStreakDays'] as num?)?.toInt() ?? 0,
      dailyDoubleNextRun: json['dailyDoubleNextRun'] as bool? ?? false,
      welcomeGiftClaimed: json['welcomeGiftClaimed'] as bool? ?? false,
      claimedMilestoneIds: (json['claimedMilestoneIds'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      callsign: json['callsign'] as String? ?? 'WITNESS_07',
      affinity: Affinity.values.firstWhere(
        (a) => a.name == json['affinity'],
        orElse: () => Affinity.direction,
      ),
      coins: (json['coins'] as num?)?.toInt() ?? 0,
      dust: (json['dust'] as num?)?.toInt() ?? 0,
      ownedOutfitIds: (json['ownedOutfitIds'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      equippedOutfitByOperative: Map<String, String>.from(
          json['equippedOutfitByOperative'] as Map? ?? const {}),
      activeThemeId: json['activeThemeId'] as String? ?? 'volt',
      activePaletteId: json['activePaletteId'] as String? ?? 'grid',
      activeFrameId: json['activeFrameId'] as String? ?? 'first_witness',
      trials: Map<String, String>.from(json['trials'] as Map? ?? const {}),
      pityNoRare: (json['pityNoRare'] as num?)?.toInt() ?? 0,
      pityNoEpic: (json['pityNoEpic'] as num?)?.toInt() ?? 0,
      punchcard: Map<String, dynamic>.from(json['punchcard'] as Map? ??
          const {'season': '2026-01', 'stamps': 0}),
      directorsAccess: json['directorsAccess'] as bool? ?? false,
      removeAds: json['removeAds'] as bool? ?? false,
      seasonPassExpiry: json['seasonPassExpiry'] as String?,
      hasSeenTraining: json['hasSeenTraining'] as bool? ?? false,
      settings: AppSettings.fromJson(
          Map<String, dynamic>.from(json['settings'] as Map? ?? const {})),
    );
  }

  String encode() => jsonEncode(toJson());
  factory GameState.decode(String source) =>
      GameState.fromJson(jsonDecode(source) as Map<String, dynamic>);
}
