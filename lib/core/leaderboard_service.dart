// Phase 3: Leaderboard Gateway interface & NoOp default stub.
// Pure Dart interface matching AdGateway / BillingGateway pattern.

abstract class LeaderboardGateway {
  Future<void> initialize();
  Future<void> submitScore({
    required int depth,
    required int distance,
    required int xp,
  });
  Future<void> showLeaderboard();
}

class NoOpLeaderboardGateway implements LeaderboardGateway {
  int lastSubmittedDepth = 0;
  int lastSubmittedDistance = 0;
  int lastSubmittedXp = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> submitScore({
    required int depth,
    required int distance,
    required int xp,
  }) async {
    lastSubmittedDepth = depth;
    lastSubmittedDistance = distance;
    lastSubmittedXp = xp;
  }

  @override
  Future<void> showLeaderboard() async {}
}
