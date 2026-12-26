// Phase 1 core: the run state machine. Pure Dart.
// Docs: 01_SCREENS_AND_MODALS.md §1, §4 (Breach, once per run).

import 'dart:math' as math;

import 'round_factory.dart';

enum RunState { idle, showing, question, feedback, breach, over }

enum AnswerOutcome { correct, wrong, timeout }

class RunResult {
  final int maxDepth;
  final int correct;
  final int shown;
  final int bestStreak;
  final int distance;
  final int xpEarned;
  final bool zeroBlink; // >= 15 answers and no shield lost
  final bool caseCleared;
  final Map<String, List<bool>> attributeOutcomes; // key: color|shape|direction

  const RunResult({
    required this.maxDepth,
    required this.correct,
    required this.shown,
    required this.bestStreak,
    required this.distance,
    required this.xpEarned,
    required this.zeroBlink,
    required this.caseCleared,
    required this.attributeOutcomes,
  });
}

/// Pure run logic. The UI drives it: start → showComplete → answer →
/// advanceAfterFeedback → … → result. No timers live here.
class RunEngine {
  final RoundFactory _factory;
  final math.Random _rng;
  final int startingShields;
  final int xpMultiplier;
  final double rankSpeedOffset;
  final bool isCaseRun;
  final bool Function(RunSnapshot)? _caseCheck;

  RunEngine({
    RoundFactory factory = const RoundFactory(),
    math.Random? rng,
    this.startingShields = 3,
    this.xpMultiplier = 1,
    this.rankSpeedOffset = 0.0,
    this.isCaseRun = false,
    bool Function(RunSnapshot)? caseCheck,
  })  : _factory = factory,
        _rng = rng ?? math.Random(),
        _caseCheck = caseCheck;

  RunState state = RunState.idle;
  int depth = 1;
  int shields = 0;
  int streak = 0;
  int bestStreakThisRun = 0;
  int correctThisRun = 0;
  int shownThisRun = 0;
  int distance = 0;
  int xpEarned = 0;
  bool continuedThisRun = false;
  int shieldsLost = 0;
  Round? currentRound;
  final Map<String, List<bool>> _attributeOutcomes = {};

  Round start() {
    depth = 1;
    shields = startingShields;
    streak = 0;
    bestStreakThisRun = 0;
    correctThisRun = 0;
    shownThisRun = 0;
    distance = 0;
    xpEarned = 0;
    continuedThisRun = false;
    shieldsLost = 0;
    _lastWasCorrect = false;
    _maxDepthSeen = 1;
    _attributeOutcomes.clear();
    currentRound = _nextRound(1);
    state = RunState.showing;
    return currentRound!;
  }

  Round _nextRound(int atDepth) => _factory.generate(
        depth: atDepth,
        rankSpeedOffset: rankSpeedOffset,
        rng: _rng,
      );

  /// Memorize phase finished → question phase.
  void showComplete() {
    if (state != RunState.showing) {
      throw StateError('showComplete() requires RunState.showing, got $state');
    }
    state = RunState.question;
  }

  AnswerOutcome submitAnswer(int choiceIndex) {
    if (state != RunState.question) {
      throw StateError('submitAnswer() requires RunState.question, got $state');
    }
    final round = currentRound!;
    final wasCorrect = choiceIndex == round.correctIndex;
    return _recordAnswer(
      wasCorrect,
      wasCorrect ? AnswerOutcome.correct : AnswerOutcome.wrong,
    );
  }

  AnswerOutcome handleTimeout() {
    if (state != RunState.question) {
      throw StateError(
          'handleTimeout() requires RunState.question, got $state');
    }
    return _recordAnswer(false, AnswerOutcome.timeout);
  }

  AnswerOutcome _recordAnswer(bool wasCorrect, AnswerOutcome outcome) {
    _lastWasCorrect = wasCorrect;
    final round = currentRound!;
    shownThisRun++;
    _attributeOutcomes.putIfAbsent(round.questionAttribute.name, () => []);
    _attributeOutcomes[round.questionAttribute.name]!.add(wasCorrect);
    if (wasCorrect) {
      streak++;
      bestStreakThisRun = math.max(bestStreakThisRun, streak);
      correctThisRun++;
      distance += 100;
      xpEarned += 10 * xpMultiplier;
    } else {
      streak = 0;
      shields--;
      shieldsLost++;
    }
    state = RunState.feedback;
    return wasCorrect ? AnswerOutcome.correct : outcome;
  }

  /// After the 650 ms feedback: next round, Breach, or game over.
  /// Returns the next [Round], or null when the run ended (breach/over).
  Round? advanceAfterFeedback() {
    if (state != RunState.feedback) {
      throw StateError(
          'advanceAfterFeedback() requires RunState.feedback, got $state');
    }
    if (shields <= 0) {
      if (!continuedThisRun) {
        state = RunState.breach;
        return null;
      }
      state = RunState.over;
      return null;
    }
    // Monotonic depth: correct advances, wrong stays at the same depth.
    final nextDepth = currentRound!.depth + (_lastWasCorrect ? 1 : 0);
    depth = nextDepth;
    if (nextDepth > _maxDepthSeen) _maxDepthSeen = nextDepth;
    currentRound = _nextRound(nextDepth);
    state = RunState.showing;
    return currentRound;
  }

  bool _lastWasCorrect = false;

  /// Breach continue (docs/01 §4): once per run, restore 1 shield and
  /// resume at the SAME depth. Returns false when already continued
  /// or not in breach state.
  bool breachContinue() {
    if (state != RunState.breach || continuedThisRun) return false;
    continuedThisRun = true;
    shields = 1;
    currentRound = _nextRound(depth);
    state = RunState.showing;
    return true;
  }

  /// Decline the Breach offer (or web: no ad) → run over.
  void breachDecline() {
    if (state != RunState.breach) {
      throw StateError('breachDecline() requires RunState.breach, got $state');
    }
    state = RunState.over;
  }

  /// EXIT from the HUD: ends the run immediately, banking stats.
  void exitRun() {
    if (state == RunState.idle || state == RunState.over) return;
    state = RunState.over;
  }

  RunSnapshot snapshot() => RunSnapshot(
        depth: depth,
        maxDepth: _maxDepthSeen,
        shields: shields,
        streak: streak,
        bestStreak: bestStreakThisRun,
        correct: correctThisRun,
        shown: shownThisRun,
        distance: distance,
        xpEarned: xpEarned,
        shieldsLost: shieldsLost,
      );

  int _maxDepthSeen = 1;

  RunResult result() {
    if (state != RunState.over) {
      throw StateError('result() requires RunState.over, got $state');
    }
    final check = _caseCheck;
    final caseCleared = isCaseRun && check != null && check(snapshot());
    return RunResult(
      maxDepth: _maxDepthSeen,
      correct: correctThisRun,
      shown: shownThisRun,
      bestStreak: bestStreakThisRun,
      distance: distance,
      xpEarned: xpEarned,
      zeroBlink: shownThisRun >= 15 && shieldsLost == 0,
      caseCleared: caseCleared,
      attributeOutcomes: Map<String, List<bool>>.from(_attributeOutcomes),
    );
  }
}

class RunSnapshot {
  final int depth;
  final int maxDepth;
  final int shields;
  final int streak;
  final int bestStreak;
  final int correct;
  final int shown;
  final int distance;
  final int xpEarned;
  final int shieldsLost;

  const RunSnapshot({
    required this.depth,
    required this.maxDepth,
    required this.shields,
    required this.streak,
    required this.bestStreak,
    required this.correct,
    required this.shown,
    required this.distance,
    required this.xpEarned,
    required this.shieldsLost,
  });
}
