// Phase 3: Typed Telemetry & Analytics Service.
// Logs typed events (screen views, run states, purchases, ad surfaces).

import 'package:flutter/foundation.dart';

enum TelemetryEvent {
  screenView,
  runStart,
  runBreach,
  runDebrief,
  purchaseState,
  restoreState,
  adSurfaceView,
}

class TelemetryService {
  static bool _enabled = true;

  static void setEnabled(bool enabled) {
    _enabled = enabled;
  }

  static void logEvent(TelemetryEvent event, {Map<String, dynamic>? parameters}) {
    if (!_enabled) return;
    if (kDebugMode) {
      debugPrint('[TELEMETRY] ${event.name.toUpperCase()}: $parameters');
    }
    // Production analytics adapter hook (e.g., Firebase Analytics)
  }

  static void logScreenView(String screenName) {
    logEvent(TelemetryEvent.screenView, parameters: {'screen_name': screenName});
  }

  static void logRunStart({required bool isCaseRun, required int shields}) {
    logEvent(TelemetryEvent.runStart, parameters: {
      'is_case_run': isCaseRun,
      'shields': shields,
    });
  }

  static void logRunBreach({required int maxDepth}) {
    logEvent(TelemetryEvent.runBreach, parameters: {'max_depth': maxDepth});
  }

  static void logRunDebrief({
    required int depth,
    required int distance,
    required int xp,
  }) {
    logEvent(TelemetryEvent.runDebrief, parameters: {
      'depth': depth,
      'distance': distance,
      'xp': xp,
    });
  }

  static void logPurchase(String productId, {required bool success}) {
    logEvent(TelemetryEvent.purchaseState, parameters: {
      'product_id': productId,
      'success': success,
    });
  }

  static void logRestore({required bool success}) {
    logEvent(TelemetryEvent.restoreState, parameters: {'success': success});
  }

  static void logAdSurface(String surface, {required bool shown}) {
    logEvent(TelemetryEvent.adSurfaceView, parameters: {
      'surface': surface,
      'shown': shown,
    });
  }
}
