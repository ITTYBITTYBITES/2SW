// Phase 3: Firebase Core & Crashlytics error boundary.
// Hooks FlutterError.onError and PlatformDispatcher.instance.onError.

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';

class CrashlyticsService {
  static bool _isInitialized = false;
  static bool get isInitialized => _isInitialized;
  static Object? _initError;
  static Object? get initError => _initError;

  static Future<void> initialize() async {
    if (kIsWeb) return;
    try {
      await Firebase.initializeApp();
      await FirebaseCrashlytics.instance
          .setCrashlyticsCollectionEnabled(!kDebugMode);

      FlutterError.onError = (details) {
        FirebaseCrashlytics.instance.recordFlutterFatalError(details);
      };
      PlatformDispatcher.instance.onError = (error, stack) {
        FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
        return true;
      };
      _isInitialized = true;
      _initError = null;
    } catch (e) {
      _isInitialized = false;
      _initError = e;
      debugPrint('Crashlytics init deferred (google-services.json check): $e');
    }
  }
}
