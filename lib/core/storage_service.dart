// Phase 1 core: storage abstraction. Pure Dart.
// Android: FileStorageService over game_state.json.
// Web (Phase 4): a localStorage implementation behind the same interface
// (key `second_witness_state_v1`) — no dart:html here, by design.

import 'dart:io';

import 'game_state.dart';

abstract class StorageService {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class MemoryStorageService implements StorageService {
  final Map<String, String> _data = {};

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
  }
}

class FileStorageService implements StorageService {
  final String directoryPath;
  FileStorageService(this.directoryPath);

  File _file(String key) => File('$directoryPath/$key');

  @override
  Future<String?> read(String key) async {
    final file = _file(key);
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  @override
  Future<void> write(String key, String value) async {
    final dir = Directory(directoryPath);
    if (!await dir.exists()) await dir.create(recursive: true);
    await _file(key).writeAsString(value);
  }
}

const String gameStateKey = 'game_state.json';

Future<GameState> loadGameState(StorageService storage) async {
  try {
    final raw = await storage.read(gameStateKey);
    if (raw == null || raw.isEmpty) return const GameState();
    return GameState.decode(raw);
  } catch (_) {
    // Corrupt/truncated save (e.g. a non-atomic write interrupted
    // mid-flush): fall back to a fresh state instead of crashing
    // before first frame. The next successful save overwrites it.
    return const GameState();
  }
}

Future<void> saveGameState(StorageService storage, GameState state) =>
    storage.write(gameStateKey, state.encode());

/// One-time, tolerant import of the legacy Godot `progress.cfg`.
/// Returns a merged state (max values win) or null when no legacy file
/// exists. The caller must rename the legacy file afterwards (see
/// [markLegacyImported]) so it never re-imports. Docs/04 §7.
GameState? importLegacyProgressCfg(
  String? legacyContents, {
  GameState base = const GameState(),
}) {
  if (legacyContents == null || legacyContents.trim().isEmpty) return null;
  int? findInt(List<String> names) {
    for (final line in legacyContents.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.startsWith('#') || !trimmed.contains('=')) continue;
      final key = trimmed.split('=').first.trim().toLowerCase();
      if (names.contains(key)) {
        return int.tryParse(trimmed.split('=').last.trim());
      }
    }
    return null;
  }

  final xp = findInt(['xp', 'total_xp']);
  final correct = findInt(['total_correct', 'correct', 'totalcorrect']);
  final shown = findInt(['total_shown', 'shown', 'totalshown']);
  final bestDepth = findInt(['best_depth', 'bestdepth', 'max_depth']);
  final bestStreak = findInt(['best_streak', 'beststreak', 'max_streak']);
  final bestDistance = findInt(['best_distance', 'bestdistance', 'distance']);
  final runs = findInt(['runs', 'total_runs', 'runs_completed']);
  if (xp == null &&
      correct == null &&
      shown == null &&
      bestDepth == null &&
      bestStreak == null &&
      bestDistance == null &&
      runs == null) {
    return null;
  }
  return base.copyWith(
    xp: xp != null && xp > base.xp ? xp : base.xp,
    totalCorrect: correct != null && correct > base.totalCorrect
        ? correct
        : base.totalCorrect,
    totalShown:
        shown != null && shown > base.totalShown ? shown : base.totalShown,
    bestDepth: bestDepth != null && bestDepth > base.bestDepth
        ? bestDepth
        : base.bestDepth,
    bestStreak: bestStreak != null && bestStreak > base.bestStreak
        ? bestStreak
        : base.bestStreak,
    bestDistance: bestDistance != null && bestDistance > base.bestDistance
        ? bestDistance
        : base.bestDistance,
    runsCompleted:
        runs != null && runs > base.runsCompleted ? runs : base.runsCompleted,
  );
}

Future<bool> markLegacyImported(String legacyPath) async {
  final file = File(legacyPath);
  if (!await file.exists()) return false;
  await file.rename('$legacyPath.migrated');
  return true;
}
