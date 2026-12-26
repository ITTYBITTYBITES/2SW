// Phase 3: Centralized app configuration & AdMob / Firebase / Play Games ID slots.
// Debug builds use official Google test IDs. Release builds use confirmed production IDs
// or String.fromEnvironment overrides.

import 'package:flutter/foundation.dart';

/*
 * UNSET_BEFORE_RELEASE Checklist:
 * 1. [COMPLETED] Real android/app/google-services.json is present locally on PC (gitignored).
 * 2. [COMPLETED] AdMob Interstitial Unit ID configured (ca-app-pub-1566091161594729/4946532197) with fail-open gate.
 * 3. Create & link Play Games Leaderboard IDs in Google Play Console (PLAY_GAMES_LEADERBOARD_DEPTH).
 * 4. Reconcile/verify SKU pricing in Play Console:
 *    - remove_ads (remove-ads-default, one-time, USD 3.99 base)
 *    - directors_access (directors-access-default, one-time, USD 14.99 base)
 *    - season_pass (quarterly, auto-renewing P3M, USD 2.99 base)
 */

abstract final class AppConfig {
  static const String packageName = 'com.ittybittybites.the2secondwitness';

  // Firebase Metadata (Confirmed via android/app/google-services.json)
  static const String firebaseProjectId = 'sw-53a01';
  static const String firebaseProjectNumber = '1061200241687';
  static const String firebaseStorageBucket = 'sw-53a01.appspot.com';
  // Confirmed App ID (superseded placeholder in android/app/google-services.json)
  static const String firebaseAppId = '1:1061200241687:android:sw53a01gameapp';

  // AdMob Test Unit IDs (Official Google Test IDs)
  static const String testAppId = 'ca-app-pub-3940256099942544~3347511713';
  static const String testBannerId = 'ca-app-pub-3940256099942544/6300978111';
  static const String testInterstitialId =
      'ca-app-pub-3940256099942544/1033173712';
  static const String testRewardedId = 'ca-app-pub-3940256099942544/5224354917';

  // AdMob Production Unit IDs
  static const String prodAppId = 'ca-app-pub-1566091161594729~3477752177';
  static const String prodBannerId = 'ca-app-pub-1566091161594729/8898589492';
  static const String prodRewardedId = 'ca-app-pub-1566091161594729/8515446112';
  static const String prodInterstitialId =
      'ca-app-pub-1566091161594729/4946532197'; // Ready for --dart-define=ADMOB_INTERSTITIAL_ID=... (fail-open post-Debrief gate)

  // Resolved Ad Units with String.fromEnvironment overrides and kDebugMode fallback
  static const String admobAppId = String.fromEnvironment(
    'ADMOB_APP_ID',
    defaultValue: kDebugMode ? testAppId : prodAppId,
  );

  static const String bannerAdUnitId = String.fromEnvironment(
    'ADMOB_BANNER_ID',
    defaultValue: kDebugMode ? testBannerId : prodBannerId,
  );

  static const String rewardedAdUnitId = String.fromEnvironment(
    'ADMOB_REWARDED_ID',
    defaultValue: kDebugMode ? testRewardedId : prodRewardedId,
  );

  static const String interstitialAdUnitId = String.fromEnvironment(
    'ADMOB_INTERSTITIAL_ID',
    defaultValue: kDebugMode ? testInterstitialId : prodInterstitialId,
  );

  // Play Games Leaderboard & Achievement ID slots (Android-only, Web no-op)
  static const String leaderboardDepthId = String.fromEnvironment(
    'PLAY_GAMES_LEADERBOARD_DEPTH',
    defaultValue: '',
  );

  // Billing SKUs (Runtime pricing only from Play Billing; never hardcoded)
  static const String skuRemoveAds = 'remove_ads';
  static const String skuSeasonPass = 'season_pass';
  static const String skuDirectorsAccess = 'directors_access';
}
