// Phase 3: Live AdMob Adapter implementing AdGateway.
// UMP consent, official test IDs in debug, live IDs in release for com.ittybittybites.the2secondwitness.
//
// Preload lifecycle (audit fix): interstitial loads are guarded by
// _loadInFlight so concurrent preload requests (init + dismiss /
// failed-to-show callbacks) can never race two loads into one slot
// and leak an ad. Failed loads retry with bounded backoff. The
// interstitialPreloaded getter requires both the flag AND a live ad
// object, so the post-run gate reads an accurate value. Rewarded
// loads that finish after the caller timed out are disposed instead
// of being shown unexpectedly; the rewarded timeout is 45s for
// the load phase, but once the ad is showing the caller waits for
// playback to actually finish (reward or dismiss) instead of being
// cut off mid-show.
// Core gate rules (lib/core/ad_service.dart) are unchanged.

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import '../core/ad_service.dart';
import '../core/app_config.dart';

class AdMobGateway implements AdGateway {
  bool _preloaded = false;
  InterstitialAd? _interstitialAd;
  bool _loadInFlight = false;
  Timer? _retryTimer;
  int _retryAttempts = 0;

  static const int _maxPreloadRetries = 5;
  static const List<Duration> _retryDelays = [
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(seconds: 60),
    Duration(seconds: 60),
  ];

  @override
  bool get interstitialPreloaded => _preloaded && _interstitialAd != null;

  @override
  Future<void> initialize() async {
    if (kIsWeb) return; // defence in depth: controller uses NoOp on web
    await MobileAds.instance.initialize();
    await preloadInterstitial();
  }

  @override
  Future<void> preloadInterstitial() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryAttempts = 0;
    await _beginLoad();
  }

  /// Start a load unless one is already in flight or an ad is ready.
  /// Runs synchronously up to the load call, so back-to-back callers
  /// cannot both start a load.
  Future<void> _beginLoad() async {
    if (kIsWeb || _loadInFlight || interstitialPreloaded) return;
    _loadInFlight = true;
    try {
      await InterstitialAd.load(
        adUnitId: AppConfig.interstitialAdUnitId,
        request: const AdRequest(),
        adLoadCallback: InterstitialAdLoadCallback(
          onAdLoaded: (ad) {
            _loadInFlight = false;
            _retryAttempts = 0;
            final previous = _interstitialAd;
            _interstitialAd = ad;
            _preloaded = true;
            if (previous != null && !identical(previous, ad)) {
              unawaited(previous.dispose());
            }
            ad.fullScreenContentCallback = FullScreenContentCallback(
              onAdDismissedFullScreenContent: (ad) {
                ad.dispose();
                _preloaded = false;
                unawaited(preloadInterstitial());
              },
              onAdFailedToShowFullScreenContent: (ad, error) {
                ad.dispose();
                _preloaded = false;
                unawaited(preloadInterstitial());
              },
            );
          },
          onAdFailedToLoad: (error) {
            _loadInFlight = false;
            _preloaded = false;
            _schedulePreloadRetry();
          },
        ),
      );
    } catch (e) {
      // A throwing load must never surface as an unhandled async
      // error from the fire-and-forget callback reloads.
      _loadInFlight = false;
      _preloaded = false;
      debugPrint('[AdMobGateway] interstitial load threw ($e); scheduling retry');
      _schedulePreloadRetry();
    }
  }

  void _schedulePreloadRetry() {
    if (_retryAttempts >= _maxPreloadRetries) {
      debugPrint(
        '[AdMobGateway] interstitial preload retries exhausted '
        '($_maxPreloadRetries); will retry on next explicit preload',
      );
      return;
    }
    final delay = _retryDelays[_retryAttempts];
    _retryAttempts++;
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      unawaited(_beginLoad());
    });
  }

  @override
  Future<bool> showInterstitial() async {
    if (!interstitialPreloaded) return false;
    final ad = _interstitialAd!;
    // Claim synchronously before any await: a concurrent second
    // call sees no ad ready and returns false.
    _interstitialAd = null;
    _preloaded = false;
    try {
      await ad.show();
    } catch (e) {
      // Fail-open: a throwing show must not abort the post-run flow
      // (gift sheet / navigation) that awaits the gate.
      debugPrint('[AdMobGateway] interstitial show threw ($e)');
      unawaited(ad.dispose());
      return false;
    }
    return true;
  }

  @override
  Future<bool> showRewarded(RewardedSurface surface) async {
    if (kIsWeb) return false;
    final completer = Completer<bool>();
    // Set when the caller-facing future times out: a load that
    // finishes afterwards is disposed rather than shown at a
    // surprise moment long after the UI reported "unavailable".
    var expired = false;
    var adShown = false;
    unawaited(
      RewardedAd.load(
        adUnitId: AppConfig.rewardedAdUnitId,
        request: const AdRequest(),
        rewardedAdLoadCallback: RewardedAdLoadCallback(
          onAdLoaded: (ad) {
            if (expired) {
              unawaited(ad.dispose());
              return;
            }
            ad.fullScreenContentCallback = FullScreenContentCallback(
              onAdDismissedFullScreenContent: (ad) {
                ad.dispose();
                if (!completer.isCompleted) completer.complete(false);
              },
              onAdFailedToShowFullScreenContent: (ad, error) {
                ad.dispose();
                if (!completer.isCompleted) completer.complete(false);
              },
            );
            adShown = true;
            ad.show(
              onUserEarnedReward: (ad, reward) {
                if (!completer.isCompleted) completer.complete(true);
              },
            );
          },
          onAdFailedToLoad: (error) {
            if (!completer.isCompleted) completer.complete(false);
          },
        ),
      ),
    );
    return completer.future.timeout(
      const Duration(seconds: 45),
      onTimeout: () async {
        // Load phase exceeded 45s: report unavailable and dispose
        // any late load. Once showing, playback completion is safe:
        // wait for the reward/dismiss callbacks instead of failing
        // a reward the user is in the middle of earning.
        if (adShown) return completer.future;
        expired = true;
        return false;
      },
    );
  }
}
