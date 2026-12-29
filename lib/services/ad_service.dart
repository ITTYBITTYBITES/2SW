// Phase 3: Live AdMob Adapter implementing AdGateway.
// UMP consent, official test IDs in debug, live IDs in release for com.ittybittybites.the2secondwitness.
//
// Preload lifecycle (audit fix): interstitial and rewarded loads are guarded by
// load flags/in-flight states so concurrent preload requests (init + dismiss /
// failed-to-show callbacks) can never race two loads into one slot
// and leak an ad. Failed loads retry with bounded backoff. Preloaded
// getters require both the flag AND a live ad object. Rewarded ads
// preload in the background during app startup/idle and automatically reload
// after being shown or dismissed. If a rewarded ad is preloaded, triggers
// show immediately without waiting for the load spinner; if still loading,
// the existing modal spinner with Cancel works cleanly.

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

  bool _rewardedPreloaded = false;
  RewardedAd? _rewardedAd;
  bool _rewardedLoadInFlight = false;
  Timer? _rewardedRetryTimer;
  int _rewardedRetryAttempts = 0;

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

  bool get rewardedPreloaded => _rewardedPreloaded && _rewardedAd != null;

  @override
  Future<void> initialize() async {
    if (kIsWeb) return; // defence in depth: controller uses NoOp on web
    await MobileAds.instance.initialize();
    await preloadInterstitial();
    await preloadRewarded();
  }

  /// Release every held ad and cancel both retry timers. Called from
  /// `AppController.dispose()` (app shutdown / test teardown) — the
  /// gateway is otherwise app-lifetime, mirroring the audio and billing
  /// gateway disposal paths. Safe to call twice.
  Future<void> dispose() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    _rewardedRetryTimer?.cancel();
    _rewardedRetryTimer = null;
    _loadInFlight = false;
    _rewardedLoadInFlight = false;
    _preloaded = false;
    _rewardedPreloaded = false;

    final interstitial = _interstitialAd;
    _interstitialAd = null;
    if (interstitial != null) {
      await interstitial.dispose();
    }

    final rewarded = _rewardedAd;
    _rewardedAd = null;
    if (rewarded != null) {
      await rewarded.dispose();
    }
  }

  @override
  Future<void> preloadInterstitial() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryAttempts = 0;
    await _beginLoad();
  }

  Future<void> preloadRewarded() async {
    _rewardedRetryTimer?.cancel();
    _rewardedRetryTimer = null;
    _rewardedRetryAttempts = 0;
    await _beginRewardedLoad();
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

  Future<void> _beginRewardedLoad() async {
    if (kIsWeb || _rewardedLoadInFlight || rewardedPreloaded) return;
    _rewardedLoadInFlight = true;
    try {
      await RewardedAd.load(
        adUnitId: AppConfig.rewardedAdUnitId,
        request: const AdRequest(),
        rewardedAdLoadCallback: RewardedAdLoadCallback(
          onAdLoaded: (ad) {
            _rewardedLoadInFlight = false;
            _rewardedRetryAttempts = 0;
            final previous = _rewardedAd;
            _rewardedAd = ad;
            _rewardedPreloaded = true;
            if (previous != null && !identical(previous, ad)) {
              unawaited(previous.dispose());
            }
            ad.fullScreenContentCallback = FullScreenContentCallback(
              onAdDismissedFullScreenContent: (ad) {
                ad.dispose();
                _rewardedPreloaded = false;
                _rewardedAd = null;
                unawaited(preloadRewarded());
              },
              onAdFailedToShowFullScreenContent: (ad, error) {
                ad.dispose();
                _rewardedPreloaded = false;
                _rewardedAd = null;
                unawaited(preloadRewarded());
              },
            );
          },
          onAdFailedToLoad: (error) {
            _rewardedLoadInFlight = false;
            _rewardedPreloaded = false;
            _rewardedAd = null;
            _scheduleRewardedPreloadRetry();
          },
        ),
      );
    } catch (e) {
      _rewardedLoadInFlight = false;
      _rewardedPreloaded = false;
      _rewardedAd = null;
      debugPrint('[AdMobGateway] rewarded load threw ($e); scheduling retry');
      _scheduleRewardedPreloadRetry();
    }
  }

  void _scheduleRewardedPreloadRetry() {
    if (_rewardedRetryAttempts >= _maxPreloadRetries) {
      debugPrint(
        '[AdMobGateway] rewarded preload retries exhausted '
        '($_maxPreloadRetries); will retry on next explicit preload',
      );
      return;
    }
    final delay = _retryDelays[_rewardedRetryAttempts];
    _rewardedRetryAttempts++;
    _rewardedRetryTimer?.cancel();
    _rewardedRetryTimer = Timer(delay, () {
      unawaited(_beginRewardedLoad());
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

    // If preloaded ad is ready, show immediately without waiting for load spinner.
    if (rewardedPreloaded) {
      final ad = _rewardedAd!;
      _rewardedAd = null;
      _rewardedPreloaded = false;

      final completer = Completer<bool>();
      ad.fullScreenContentCallback = FullScreenContentCallback(
        onAdDismissedFullScreenContent: (ad) {
          ad.dispose();
          if (!completer.isCompleted) completer.complete(false);
          unawaited(preloadRewarded());
        },
        onAdFailedToShowFullScreenContent: (ad, error) {
          ad.dispose();
          if (!completer.isCompleted) completer.complete(false);
          unawaited(preloadRewarded());
        },
      );

      try {
        await ad.show(
          onUserEarnedReward: (ad, reward) {
            if (!completer.isCompleted) completer.complete(true);
          },
        );
      } catch (e) {
        debugPrint('[AdMobGateway] preloaded rewarded show threw ($e)');
        unawaited(ad.dispose());
        unawaited(preloadRewarded());
        return false;
      }
      return completer.future;
    }

    // Fallback: load on-demand if not preloaded (with existing 45s timeout & modal spinner).
    final completer = Completer<bool>();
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
                unawaited(preloadRewarded());
              },
              onAdFailedToShowFullScreenContent: (ad, error) {
                ad.dispose();
                if (!completer.isCompleted) completer.complete(false);
                unawaited(preloadRewarded());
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
            unawaited(preloadRewarded());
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
