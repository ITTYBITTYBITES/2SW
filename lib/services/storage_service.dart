// PR-F: Non-core persistence serialization & atomic/backup-safe writes (H-07).
// Implements the protected core `StorageService` interface without editing
// `lib/core/storage_service.dart`.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/game_state.dart';
import '../core/storage_service.dart';

bool _isValidGameStateRaw(String raw) {
  if (raw.trim().isEmpty) return false;
  try {
    GameState.decode(raw);
    return true;
  } catch (_) {
    return false;
  }
}

/// File-backed [StorageService] with FIFO write serialization, temp-file
/// atomic replacement, `.bak` rotation, and corrupt/partial read recovery.
///
/// Write sequence for key `K`:
///  1. Write full payload to `K.tmp` with `flush: true`.
///  2. If existing `K` is readable and valid (for [gameStateKey], passes
///     `GameState.decode`), write it to `K.bak.tmp` (`flush: true`) and
///     replace `K.bak` so the last-good state survives mid-write crashes.
///  3. Replace `K` with `K.tmp` (atomic rename on POSIX; safe delete+rename
///     fallback on Windows while `K.bak` holds the intact previous copy).
///
/// Read sequence for key `K`:
///  1. Wait for any in-flight write to settle.
///  2. Read primary `K`; for [gameStateKey], validate via `GameState.decode`.
///  3. If primary is missing, unreadable, or corrupt, fall back to `K.bak`
///     (validated for [gameStateKey]) and best-effort restore primary.
class AtomicFileStorageService implements StorageService {
  final String directoryPath;
  Future<void> _writeTail = Future<void>.value();
  final Map<String, int> _keyWriteGen = {};

  AtomicFileStorageService(this.directoryPath);

  File _file(String key) => File('$directoryPath/$key');
  File _tmpFile(String key) => File('$directoryPath/$key.tmp');
  File _backupFile(String key) => File('$directoryPath/$key.bak');
  File _backupTmpFile(String key) => File('$directoryPath/$key.bak.tmp');

  /// Wait for all currently queued writes to finish (useful in tests and
  /// clean shutdowns).
  Future<void> flush() => _writeTail;

  Future<void> _enqueueWrite(Future<void> Function() task) {
    final next = _writeTail.then((_) => task());
    // Keep the queue alive even if one write fails; callers still get `next`.
    _writeTail = next.catchError((Object _, StackTrace __) {});
    return next;
  }

  Future<void> _replaceFile(File source, File destination) async {
    try {
      await source.rename(destination.path);
    } on FileSystemException {
      // Windows filesystems may reject renaming over an existing file.
      // Because `.bak` already holds the last-good copy, deleting before
      // renaming remains backup-safe.
      if (await destination.exists()) {
        await destination.delete();
      }
      await source.rename(destination.path);
    }
  }

  Future<String?> _readValidated(
    File file, {
    required bool validateGameState,
  }) async {
    try {
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (validateGameState) {
        return _isValidGameStateRaw(raw) ? raw : null;
      }
      return raw;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String?> read(String key) async {
    await _writeTail;
    final seenGen = _keyWriteGen[key] ?? 0;
    final validate = key == gameStateKey;
    final primary = await _readValidated(
      _file(key),
      validateGameState: validate,
    );
    if (primary != null) return primary;

    final backup = await _readValidated(
      _backupFile(key),
      validateGameState: validate,
    );
    if (backup != null) {
      debugPrint(
        '[AtomicFileStorageService] primary "$key" missing/corrupt; '
        'recovering last-good state from .bak',
      );
      // Best-effort heal primary inside the serialized queue, guarded by
      // per-key write generation + re-validation so a concurrent write()
      // can never be overwritten by an older .bak snapshot.
      try {
        await _enqueueWrite(() async {
          if ((_keyWriteGen[key] ?? 0) != seenGen) return;
          final currentPrimary = await _readValidated(
            _file(key),
            validateGameState: validate,
          );
          if (currentPrimary != null) return;
          final tmp = _tmpFile(key);
          try {
            await tmp.writeAsString(backup, flush: true);
            await _replaceFile(tmp, _file(key));
          } catch (_) {
            try {
              if (await tmp.exists()) await tmp.delete();
            } catch (_) {}
            rethrow;
          }
        });
      } catch (e) {
        debugPrint('[AtomicFileStorageService] primary heal skipped: $e');
      }
      return backup;
    }
    return null;
  }

  @override
  Future<void> write(String key, String value) {
    return _enqueueWrite(() async {
      _keyWriteGen[key] = (_keyWriteGen[key] ?? 0) + 1;
      final dir = Directory(directoryPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final target = _file(key);
      final tmp = _tmpFile(key);
      final backup = _backupFile(key);
      final backupTmp = _backupTmpFile(key);
      final validate = key == gameStateKey;

      try {
        // 1. Flush full new payload to temp file first.
        await tmp.writeAsString(value, flush: true);

        // 2. Preserve last-good primary into `.bak` before replacing it.
        final existing = await _readValidated(
          target,
          validateGameState: validate,
        );
        if (existing != null) {
          try {
            await backupTmp.writeAsString(existing, flush: true);
            await _replaceFile(backupTmp, backup);
          } catch (e) {
            debugPrint(
                '[AtomicFileStorageService] backup rotation failed for "$key": $e');
            try {
              if (await backupTmp.exists()) await backupTmp.delete();
            } catch (_) {}
          }
        }

        // 3. Atomically replace primary with the flushed temp file.
        await _replaceFile(tmp, target);
      } catch (_) {
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
        rethrow;
      }
    });
  }
}

/// Serializing & backup-aware wrapper around any [StorageService] (used for
/// web `localStorage` and memory/test backends so concurrent writes never
/// interleave and corrupt `game_state.json` payloads recover from `.bak`).
class SerializedStorageService implements StorageService {
  final StorageService _inner;
  Future<void> _writeTail = Future<void>.value();
  final Map<String, int> _keyWriteGen = {};
  String? _lastGoodGameState;

  SerializedStorageService(this._inner);

  static String _backupKey(String key) => '$key.bak';

  Future<void> flush() => _writeTail;

  Future<void> _enqueueWrite(Future<void> Function() task) {
    final next = _writeTail.then((_) => task());
    _writeTail = next.catchError((Object _, StackTrace __) {});
    return next;
  }

  @override
  Future<String?> read(String key) async {
    await _writeTail;
    final seenGen = _keyWriteGen[key] ?? 0;
    final validate = key == gameStateKey;
    try {
      final primary = await _inner.read(key);
      if (primary != null && (!validate || _isValidGameStateRaw(primary))) {
        if (validate) _lastGoodGameState = primary;
        return primary;
      }
    } catch (e) {
      debugPrint('[SerializedStorageService] primary read failed for "$key": $e');
    }

    if (validate) {
      try {
        final backup = await _inner.read(_backupKey(key));
        if (backup != null && _isValidGameStateRaw(backup)) {
          debugPrint(
            '[SerializedStorageService] primary "$key" corrupt/missing; '
            'recovering from backup key',
          );
          _lastGoodGameState = backup;
          // Best-effort heal primary inside the serialized queue, guarded
          // against concurrent writes so newer state is never overwritten.
          try {
            await _enqueueWrite(() async {
              if ((_keyWriteGen[key] ?? 0) != seenGen) return;
              final current = await _inner.read(key);
              if (current != null && _isValidGameStateRaw(current)) return;
              await _inner.write(key, backup);
            });
          } catch (e) {
            debugPrint(
                '[SerializedStorageService] primary heal skipped: $e');
          }
          return backup;
        }
      } catch (e) {
        debugPrint(
            '[SerializedStorageService] backup read failed for "$key": $e');
      }
      if (_lastGoodGameState != null) {
        return _lastGoodGameState;
      }
    }
    return null;
  }

  @override
  Future<void> write(String key, String value) {
    return _enqueueWrite(() async {
      _keyWriteGen[key] = (_keyWriteGen[key] ?? 0) + 1;
      if (key == gameStateKey) {
        // Rotate previous valid state to backup key before overwriting primary.
        String? previous;
        try {
          final existing = await _inner.read(key);
          if (existing != null && _isValidGameStateRaw(existing)) {
            previous = existing;
          }
        } catch (_) {}
        previous ??= _lastGoodGameState;
        if (previous != null) {
          try {
            await _inner.write(_backupKey(key), previous);
          } catch (e) {
            debugPrint(
                '[SerializedStorageService] backup write skipped for "$key": $e');
          }
        }
      }
      await _inner.write(key, value);
      if (key == gameStateKey && _isValidGameStateRaw(value)) {
        _lastGoodGameState = value;
      }
    });
  }
}
