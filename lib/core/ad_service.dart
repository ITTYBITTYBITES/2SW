// Phase 1 core: ad eligibility gates. Pure Dart — no AdMob SDK yet.
// The SDK wiring lands in Phase 3; every rule below is testable now.
// Docs: 01_SCREENS_AND_MODALS.md §7, 04_MONETIZATION_AND_STATE.md §3-4.

const int interstitialEveryNRuns = 5;
const Duration interstitialCooldown = Duration(seconds: 90);

class InterstitialGate {
  final bool isAdFree;
  final bool isSeasonPassActive;
  final bool hasSeenTraining;
  final int runsCompleted;
  final DateTime? lastInterstitialAt;
  final int answeredThisRun;
  final bool interstitialReady;
  final DateTime now;

  const InterstitialGate({
    required this.isAdFree,
    required this.isSeasonPassActive,
    required this.hasSeenTraining,
    required this.runsCompleted,
    required this.lastInterstitialAt,
    required this.answeredThisRun,
    required this.interstitialReady,
    required this.now,
  });
}

/// Post-run only, every 5th completed run, 90s cooldown, fail-open.
/// Called only after the Debrief modal is dismissed.
bool shouldShowInterstitial(InterstitialGate gate) {
  if (gate.isAdFree || gate.isSeasonPassActive) return false;
  if (!gate.hasSeenTraining) return false;
  if (gate.runsCompleted == 0 ||
      gate.runsCompleted % interstitialEveryNRuns != 0) {
    return false;
  }
  if (gate.answeredThisRun < 5) return false;
  if (!gate.interstitialReady) return false; // fail-open: never stall
  final last = gate.lastInterstitialAt;
  if (last != null && gate.now.difference(last) < interstitialCooldown) {
    return false;
  }
  return true;
}

enum RewardedSurface { breach, crate, doubleXp }

/// Whether a rewarded surface should be offered as an ad, a free tap, or
/// hidden entirely. [runMultiplier] is the multiplier of the finished run.
class RewardedOffer {
  final bool show;
  final bool freeTap; // Director's Access: no ad
  const RewardedOffer({required this.show, required this.freeTap});
  const RewardedOffer.hidden()
      : show = false,
        freeTap = false;
}

RewardedOffer rewardedOffer({
  required RewardedSurface surface,
  required bool directorsAccess,
  required int runMultiplier,
  required bool isWeb,
}) {
  if (isWeb) return const RewardedOffer.hidden(); // no ads on web
  if (surface == RewardedSurface.doubleXp) {
    if (runMultiplier != 1) return const RewardedOffer.hidden(); // already ×2
    return RewardedOffer(show: true, freeTap: directorsAccess);
  }
  // Breach and Crate: only Director is free; remove_ads / season watch.
  return RewardedOffer(show: true, freeTap: directorsAccess);
}

/// Banner only on idle hub screens, hidden when isAdFree. Never on runs.
bool shouldShowBanner(
        {required bool isAdFree, required bool isIdleHubScreen}) =>
    !isAdFree && isIdleHubScreen;

/// Phase 3 adapter boundary (pure Dart, no SDK imports).
///
/// Phase 3 implements this with `google_mobile_ads` in a Flutter-layer
/// adapter (e.g. `lib/services/admob_gateway.dart`). The core never
/// imports the AdMob SDK, and UI never calls the SDK directly — it asks
/// [shouldShowInterstitial] / [rewardedOffer] / [shouldShowBanner]
/// first, then calls the gateway. That keeps `run_engine.dart` and
/// `game_state.dart` untouched when the SDK lands.
///
/// Banners are deliberately NOT part of this interface: a banner is a
/// Flutter widget, so Phase 3 exposes a banner factory in the Flutter
/// layer gated by [shouldShowBanner]. This interface covers only the
/// imperative surfaces (initialize / preload / show).
abstract class AdGateway {
  /// True when a preloaded interstitial is ready to show (fail-open
  /// gate input — see shouldShowInterstitial).
  bool get interstitialPreloaded;
  Future<void> initialize();
  Future<void> preloadInterstitial();

  /// Returns true only when an ad was actually shown and closed.
  Future<bool> showInterstitial();

  /// Returns true only when the user earned the reward.
  Future<bool> showRewarded(RewardedSurface surface);
}

/// Phase 1 implementation: never shows anything, never blocks.
/// Safe default for tests and for any platform without an ad adapter.
class NoOpAdGateway implements AdGateway {
  bool _preloaded = false;
  int preloadCalls = 0;

  @override
  bool get interstitialPreloaded => _preloaded;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> preloadInterstitial() async {
    preloadCalls++;
    _preloaded = true;
  }

  @override
  Future<bool> showInterstitial() async => false;

  @override
  Future<bool> showRewarded(RewardedSurface surface) async => false;
}
