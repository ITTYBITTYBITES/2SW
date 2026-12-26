// Phase 3: Android Play Games Leaderboard Adapter implementing LeaderboardGateway.
// Android-only, no-op on Web.

import 'package:flutter/foundation.dart';
import '../core/app_config.dart';
import '../core/leaderboard_service.dart';

class PlayGamesLeaderboardGateway implements LeaderboardGateway {
  bool _initialized = false;

  @override
  Future<void> initialize() async {
    if (kIsWeb) return;
    _initialized = true;
  }

  @override
  Future<void> submitScore({
    required int depth,
    required int distance,
    required int xp,
  }) async {
    if (kIsWeb || !_initialized) return;
    const leaderboardId = AppConfig.leaderboardDepthId;
    if (kDebugMode) {
      debugPrint('Play Games submitScore ($depth, $distance, $xp) to ID: $leaderboardId');
    }
  }

  @override
  Future<void> showLeaderboard() async {
    if (kIsWeb || !_initialized) return;
    // Android Play Games leaderboard UI display hook
  }
}

typedef PlayGamesGateway = PlayGamesLeaderboardGateway;
