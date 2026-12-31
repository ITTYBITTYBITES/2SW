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

/// Tracks one fullscreen ad presentation (interstitial or rewarded) so
/// callers resolve strictly on ad dismissal (or show failure / teardown),
/// never on show-start or early reward-earned (C-03).
class AdDismissalTracker {
  final bool isRewarded;
  final Completer<bool> _completer = Completer<bool>();
  bool _showed = false;
  bool _earned = false;

  AdDismissalTracker({required this.isRewarded});

  bool get isCompleted => _completer.isCompleted;
  bool get showed => _showed;
  bool get earned => _earned;
  Future<bool> get future => _completer.future;

  void markShowed() {
    _showed = true;
  }

  /// Record that the user earned the reward without resolving yet:
  /// resolution waits until [completeOnDismiss] so BGM stays ducked and
  /// no post-ad modal/round presents underneath an active end-card.
  void markEarned() {
    _earned = true;
  }

  void completeOnDismiss() {
    if (!_completer.isCompleted) {
      _completer.complete(isRewarded ? _earned : true);
    }
  }

  void completeFailed() {
    if (!_completer.isCompleted) {
      _completer.complete(false);
    }
  }
}

class AdMobGateway implements AdGateway {
  bool _disposed = false;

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

  final Set<AdDismissalTracker> _activePresentations = {};

  /// True while any fullscreen interstitial or rewarded presentation is
  /// currently awaiting dismissal.
  bool get isAdPresenting => _activePresentations.isNotEmpty;

  /// Resolves once every currently presenting fullscreen ad has dismissed
  /// or failed to show.
  Future<void> waitForAdDismissal() async {
    while (_activePresentations.isNotEmpty) {
      final snapshot = List<AdDismissalTracker>.of(_activePresentations);
      await Future.wait(snapshot.map((t) => t.future));
    }
  }

  AdDismissalTracker _trackPresentation({required bool isRewarded}) {
    final tracker = AdDismissalTracker(isRewarded: isRewarded);
    _activePresentations.add(tracker);
    tracker.future.whenComplete(() => _activePresentations.remove(tracker));
    return tracker;
  }

  static const int _maxPreloadRetries = 5;
  static const List<Duration> _retryDelays = [
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(seconds: 60),
    Duration(seconds: 60),
  ];

  @override
  bool get interstitialPreloaded =>
      !_disposed && _preloaded && _interstitialAd != null;

  bool get rewardedPreloaded =>
      !_disposed && _rewardedPreloaded && _rewardedAd != null;

  @override
  Future<void> initialize() async {
    if (kIsWeb || _disposed) return; // defence in depth: controller uses NoOp on web
    await MobileAds.instance.initialize();
    if (_disposed) return;
    await preloadInterstitial();
    if (_disposed) return;
    await preloadRewarded();
  }

  /// Release every held ad and cancel both retry timers. Called from
  /// `AppController.dispose()` (app shutdown / test teardown) — the
  /// gateway is otherwise app-lifetime, mirroring the audio and billing
  /// gateway disposal paths. Safe to call twice.
  Future<void> dispose() async {
    _disposed = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _rewardedRetryTimer?.cancel();
    _rewardedRetryTimer = null;
    _loadInFlight = false;
    _rewardedLoadInFlight = false;
    _preloaded = false;
    _rewardedPreloaded = false;

    for (final tracker in List<AdDismissalTracker>.of(_activePresentations)) {
      tracker.completeFailed();
    }
    _activePresentations.clear();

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
    if (_disposed) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryAttempts = 0;
    await _beginLoad();
  }

  Future<void> preloadRewarded() async {
    if (_disposed) return;
    _rewardedRetryTimer?.cancel();
    _rewardedRetryTimer = null;
    _rewardedRetryAttempts = 0;
    await _beginRewardedLoad();
  }

  /// Start a load unless one is already in flight or an ad is ready.
  /// Runs synchronously up to the load call, so back-to-back callers
  /// cannot both start a load.
  Future<void> _beginLoad() async {
    if (kIsWeb || _disposed || _loadInFlight || interstitialPreloaded) return;
    _loadInFlight = true;
    try {
      await InterstitialAd.load(
        adUnitId: AppConfig.interstitialAdUnitId,
        request: const AdRequest(),
        adLoadCallback: InterstitialAdLoadCallback(
          onAdLoaded: (ad) {
            _loadInFlight = false;
            if (_disposed) {
              ad.dispose().ignore();
              return;
            }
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
                if (identical(_interstitialAd, ad)) _interstitialAd = null;
                if (!_disposed) unawaited(preloadInterstitial());
              },
              onAdFailedToShowFullScreenContent: (ad, error) {
                ad.dispose();
                _preloaded = false;
                if (identical(_interstitialAd, ad)) _interstitialAd = null;
                if (!_disposed) unawaited(preloadInterstitial());
              },
            );
          },
          onAdFailedToLoad: (error) {
            _loadInFlight = false;
            _preloaded = false;
            if (_disposed) return;
            _schedulePreloadRetry();
          },
        ),
      );
    } catch (e) {
      // A throwing load must never surface as an unhandled async
      // error from the fire-and-forget callback reloads.
      _loadInFlight = false;
      _preloaded = false;
      if (_disposed) return;
      debugPrint('[AdMobGateway] interstitial load threw ($e); scheduling retry');
      _schedulePreloadRetry();
    }
  }

  void _schedulePreloadRetry() {
    if (_disposed) return;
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
      if (_disposed) return;
      unawaited(_beginLoad());
    });
  }

  Future<void> _beginRewardedLoad() async {
    if (kIsWeb || _disposed || _rewardedLoadInFlight || rewardedPreloaded) return;
    _rewardedLoadInFlight = true;
    try {
      await RewardedAd.load(
        adUnitId: AppConfig.rewardedAdUnitId,
        request: const AdRequest(),
        rewardedAdLoadCallback: RewardedAdLoadCallback(
          onAdLoaded: (ad) {
            _rewardedLoadInFlight = false;
            if (_disposed) {
              ad.dispose().ignore();
              return;
            }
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
                if (!_disposed) unawaited(preloadRewarded());
              },
              onAdFailedToShowFullScreenContent: (ad, error) {
                ad.dispose();
                _rewardedPreloaded = false;
                _rewardedAd = null;
                if (!_disposed) unawaited(preloadRewarded());
              },
            );
          },
          onAdFailedToLoad: (error) {
            _rewardedLoadInFlight = false;
            _rewardedPreloaded = false;
            _rewardedAd = null;
            if (_disposed) return;
            _scheduleRewardedPreloadRetry();
          },
        ),
      );
    } catch (e) {
      _rewardedLoadInFlight = false;
      _rewardedPreloaded = false;
      _rewardedAd = null;
      if (_disposed) return;
      debugPrint('[AdMobGateway] rewarded load threw ($e); scheduling retry');
      _scheduleRewardedPreloadRetry();
    }
  }

  void _scheduleRewardedPreloadRetry() {
    if (_disposed) return;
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
      if (_disposed) return;
      unawaited(_beginRewardedLoad());
    });
  }

  @override
  Future<bool> showInterstitial() async {
    if (_disposed || !interstitialPreloaded) return false;
    final ad = _interstitialAd!;
    // Claim synchronously before any await: a concurrent second
    // call sees no ad ready and returns false.
    _interstitialAd = null;
    _preloaded = false;

    // C-03: Resolve strictly on ad dismissal (or failed-to-show), not when
    // ad.show() begins presenting, so BGM stays ducked and post-run sheets
    // never present underneath a live fullscreen interstitial.
    final tracker = _trackPresentation(isRewarded: false);
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (_) => tracker.markShowed(),
      onAdDismissedFullScreenContent: (dismissedAd) {
        dismissedAd.dispose().ignore();
        _preloaded = false;
        tracker.completeOnDismiss();
        if (!_disposed) unawaited(preloadInterstitial());
      },
      onAdFailedToShowFullScreenContent: (failedAd, error) {
        failedAd.dispose().ignore();
        _preloaded = false;
        tracker.completeFailed();
        if (!_disposed) unawaited(preloadInterstitial());
      },
    );

    try {
      await ad.show();
    } catch (e) {
      // Fail-open: a throwing show must not abort the post-run flow
      // (gift sheet / navigation) that awaits the gate.
      debugPrint('[AdMobGateway] interstitial show threw ($e)');
      ad.dispose().ignore();
      tracker.completeFailed();
      if (!_disposed) unawaited(preloadInterstitial());
      return false;
    }
    return tracker.future;
  }

  @override
  Future<bool> showRewarded(RewardedSurface surface) async {
    if (kIsWeb || _disposed) return false;

    // If preloaded ad is ready, show immediately without waiting for load spinner.
    if (rewardedPreloaded) {
      final ad = _rewardedAd!;
      _rewardedAd = null;
      _rewardedPreloaded = false;

      // C-03: Record reward in onUserEarnedReward, but resolve ONLY on
      // onAdDismissedFullScreenContent (or failure) so BGM stays ducked and
      // Breach Repair / Double-XP continuations never fire behind an end-card.
      final tracker = _trackPresentation(isRewarded: true);
      ad.fullScreenContentCallback = FullScreenContentCallback(
        onAdShowedFullScreenContent: (_) => tracker.markShowed(),
        onAdDismissedFullScreenContent: (dismissedAd) {
          dismissedAd.dispose().ignore();
          tracker.completeOnDismiss();
          if (!_disposed) unawaited(preloadRewarded());
        },
        onAdFailedToShowFullScreenContent: (failedAd, error) {
          failedAd.dispose().ignore();
          tracker.completeFailed();
          if (!_disposed) unawaited(preloadRewarded());
        },
      );

      try {
        await ad.show(
          onUserEarnedReward: (ad, reward) {
            tracker.markEarned();
          },
        );
      } catch (e) {
        debugPrint('[AdMobGateway] preloaded rewarded show threw ($e)');
        ad.dispose().ignore();
        tracker.completeFailed();
        if (!_disposed) unawaited(preloadRewarded());
        return false;
      }
      return tracker.future;
    }

    // Fallback: load on-demand if not preloaded (with existing 45s timeout & modal spinner).
    final tracker = _trackPresentation(isRewarded: true);
    var expired = false;
    var adShown = false;
    unawaited(
      RewardedAd.load(
        adUnitId: AppConfig.rewardedAdUnitId,
        request: const AdRequest(),
        rewardedAdLoadCallback: RewardedAdLoadCallback(
          onAdLoaded: (ad) {
            if (expired || _disposed) {
              ad.dispose().ignore();
              tracker.completeFailed();
              return;
            }
            ad.fullScreenContentCallback = FullScreenContentCallback(
              onAdShowedFullScreenContent: (_) => tracker.markShowed(),
              onAdDismissedFullScreenContent: (dismissedAd) {
                dismissedAd.dispose().ignore();
                tracker.completeOnDismiss();
                if (!_disposed) unawaited(preloadRewarded());
              },
              onAdFailedToShowFullScreenContent: (failedAd, error) {
                failedAd.dispose().ignore();
                tracker.completeFailed();
                if (!_disposed) unawaited(preloadRewarded());
              },
            );
            adShown = true;
            try {
              unawaited(
                ad
                    .show(
                      onUserEarnedReward: (ad, reward) {
                        tracker.markEarned();
                      },
                    )
                    .catchError((Object e, StackTrace st) {
                  debugPrint('[AdMobGateway] on-demand rewarded show threw ($e)');
                  ad.dispose().ignore();
                  tracker.completeFailed();
                  if (!_disposed) unawaited(preloadRewarded());
                }),
              );
            } catch (e) {
              debugPrint('[AdMobGateway] on-demand rewarded show threw ($e)');
              ad.dispose().ignore();
              tracker.completeFailed();
              if (!_disposed) unawaited(preloadRewarded());
            }
          },
          onAdFailedToLoad: (error) {
            tracker.completeFailed();
            if (!_disposed) unawaited(preloadRewarded());
          },
        ),
      ).catchError((Object e, StackTrace st) {
        debugPrint('[AdMobGateway] on-demand rewarded load threw ($e)');
        tracker.completeFailed();
        if (!_disposed) unawaited(preloadRewarded());
      }),
    );
    return tracker.future.timeout(
      const Duration(seconds: 45),
      onTimeout: () async {
        // Load phase exceeded 45s: report unavailable and dispose
        // any late load. Once showing, playback completion is safe:
        // wait for the dismiss callback instead of failing a reward
        // the user is in the middle of earning.
        if (adShown && !_disposed) return tracker.future;
        expired = true;
        tracker.completeFailed();
        return false;
      },
    );
  }
}
