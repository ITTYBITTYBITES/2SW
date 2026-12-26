// Phase 3: Live AdMob Adapter implementing AdGateway.
// UMP consent, official test IDs in debug, live IDs in release for com.ittybittybites.the2secondwitness.

import 'dart:async';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import '../core/ad_service.dart';
import '../core/app_config.dart';

class AdMobGateway implements AdGateway {
  bool _preloaded = false;
  InterstitialAd? _interstitialAd;

  @override
  bool get interstitialPreloaded => _preloaded;

  @override
  Future<void> initialize() async {
    await MobileAds.instance.initialize();
    await preloadInterstitial();
  }

  @override
  Future<void> preloadInterstitial() async {
    await InterstitialAd.load(
      adUnitId: AppConfig.interstitialAdUnitId,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _interstitialAd = ad;
          _preloaded = true;
          ad.fullScreenContentCallback = FullScreenContentCallback(
            onAdDismissedFullScreenContent: (ad) {
              ad.dispose();
              _preloaded = false;
              preloadInterstitial();
            },
            onAdFailedToShowFullScreenContent: (ad, error) {
              ad.dispose();
              _preloaded = false;
              preloadInterstitial();
            },
          );
        },
        onAdFailedToLoad: (error) {
          _preloaded = false;
        },
      ),
    );
  }

  @override
  Future<bool> showInterstitial() async {
    if (!_preloaded || _interstitialAd == null) return false;
    final ad = _interstitialAd!;
    _interstitialAd = null;
    _preloaded = false;
    await ad.show();
    return true;
  }

  @override
  Future<bool> showRewarded(RewardedSurface surface) async {
    final completer = Completer<bool>();
    RewardedAd.load(
      adUnitId: AppConfig.rewardedAdUnitId,
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) {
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
    );
    return completer.future
        .timeout(const Duration(seconds: 30), onTimeout: () => false);
  }
}
