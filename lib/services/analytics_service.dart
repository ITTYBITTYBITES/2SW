// Phase 3: Firebase Analytics service wrapper.
// Safe no-op when kIsWeb or Firebase initialization was deferred / failed.

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/foundation.dart';
import 'crashlytics_service.dart';

class AnalyticsService {
  static bool get _canLog => !kIsWeb && CrashlyticsService.isInitialized;

  static Future<void> logRunStart(int depth) async {
    if (!_canLog) return;
    try {
      await FirebaseAnalytics.instance.logEvent(
        name: 'run_start',
        parameters: {'depth': depth},
      );
    } catch (e) {
      debugPrint('[AnalyticsService] logRunStart failed: $e');
    }
  }

  static Future<void> logRunFinish(int depth, int answers, double accuracy) async {
    if (!_canLog) return;
    try {
      await FirebaseAnalytics.instance.logEvent(
        name: 'run_finish',
        parameters: {
          'depth': depth,
          'answers': answers,
          'accuracy': double.parse(accuracy.toStringAsFixed(2)),
        },
      );
    } catch (e) {
      debugPrint('[AnalyticsService] logRunFinish failed: $e');
    }
  }

  static Future<void> logBreach(int depth) async {
    if (!_canLog) return;
    try {
      await FirebaseAnalytics.instance.logEvent(
        name: 'run_breach',
        parameters: {'depth': depth},
      );
    } catch (e) {
      debugPrint('[AnalyticsService] logBreach failed: $e');
    }
  }

  static Future<void> logRewardedEarned(String placement) async {
    if (!_canLog) return;
    try {
      await FirebaseAnalytics.instance.logEvent(
        name: 'rewarded_earned',
        parameters: {'placement': placement},
      );
    } catch (e) {
      debugPrint('[AnalyticsService] logRewardedEarned failed: $e');
    }
  }
}
