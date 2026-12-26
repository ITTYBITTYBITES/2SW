// Pure Dart: Daily Case challenges. Docs/01 §5, docs/03 §3.
// One case per UTC day, deterministic from day-of-year mod 5.
// Tapping the Hub card starts a tagged run immediately — there is
// no case screen. Evaluation happens on the run snapshot.

import 'run_engine.dart';

enum DailyChallengeKind {
  reachDepth12,
  streak6,
  reachDepth15,
  accuracy10,
  cleanDepth10
}

class DailyCase {
  final String id; // e.g. CASE #2025122
  final DailyChallengeKind kind;
  final String title;
  final String description;

  const DailyCase({
    required this.id,
    required this.kind,
    required this.title,
    required this.description,
  });

  bool evaluate(RunSnapshot snapshot) => switch (kind) {
        DailyChallengeKind.reachDepth12 => snapshot.maxDepth >= 12,
        DailyChallengeKind.reachDepth15 => snapshot.maxDepth >= 15,
        DailyChallengeKind.streak6 => snapshot.bestStreak >= 6,
        DailyChallengeKind.accuracy10 =>
          snapshot.shown >= 10 && snapshot.correct / snapshot.shown >= 0.80,
        DailyChallengeKind.cleanDepth10 =>
          snapshot.maxDepth >= 10 && snapshot.shieldsLost == 0,
      };
}

int dayOfYear(DateTime utc) {
  final start = DateTime.utc(utc.year, 1, 1);
  return utc.difference(start).inDays + 1;
}

/// Deterministic case for a UTC date (docs/03 §3, table order 0-4).
DailyCase dailyCaseFor(DateTime date) {
  final utc = date.toUtc();
  final id = 'CASE #${utc.year}${dayOfYear(utc).toString().padLeft(3, '0')}';
  switch (dayOfYear(utc) % 5) {
    case 0:
      return DailyCase(
        id: id,
        kind: DailyChallengeKind.reachDepth12,
        title: 'REACH DEPTH 12',
        description: 'Reach depth 12 in one run.',
      );
    case 1:
      return DailyCase(
        id: id,
        kind: DailyChallengeKind.streak6,
        title: 'STREAK OF 6',
        description: 'Answer 6 questions in a row correctly.',
      );
    case 2:
      return DailyCase(
        id: id,
        kind: DailyChallengeKind.reachDepth15,
        title: 'REACH DEPTH 15',
        description: 'Reach depth 15 in one run.',
      );
    case 3:
      return DailyCase(
        id: id,
        kind: DailyChallengeKind.accuracy10,
        title: '10 ANSWERS · 80%+',
        description: 'Answer at least 10 questions at 80% or better.',
      );
    default:
      return DailyCase(
        id: id,
        kind: DailyChallengeKind.cleanDepth10,
        title: 'DEPTH 10 · ALL SHIELDS',
        description: 'Reach depth 10 without losing a shield.',
      );
  }
}

String utcDayKey(DateTime date) =>
    date.toUtc().toIso8601String().substring(0, 10);

bool isDailyAvailable(String? lastDailyClaim, DateTime now) =>
    lastDailyClaim != utcDayKey(now);
