// Web implementation (selected by conditional import in
// web_storage.dart only when dart.library.html is available).
// Backs StorageService with window.localStorage via package:web
// (F4: the legacy HTML library is deprecated; package:web replaces it) so
// web saves survive reloads. Any failure (private browsing, quota,
// disabled storage) falls back to a MemoryStorageService mirror so
// web launch never bricks and no write is silently dropped (F6).

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

import '../core/storage_service.dart';

class LocalStorageService implements StorageService {
  final web.Storage _localStorage;

  /// In-memory mirror of every write. A failed localStorage write
  /// (quota exceeded / storage revoked mid-session) lands here
  /// instead of being dropped, and a failed read falls back to it,
  /// so the current session keeps working with its last save.
  final MemoryStorageService _mirror = MemoryStorageService();

  LocalStorageService(this._localStorage);

  @override
  Future<String?> read(String key) async {
    try {
      final value = _localStorage.getItem(key);
      if (value != null) return value;
    } catch (e) {
      debugPrint('[WebStorage] read($key) failed, falling back to mirror: $e');
    }
    return _mirror.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      _localStorage.setItem(key, value);
    } catch (e) {
      // Quota exceeded / storage revoked mid-session: mirror the
      // write instead of dropping it, so it stays readable (in
      // memory) for the rest of this session.
      debugPrint('[WebStorage] write($key) failed, mirroring to memory: $e');
    }
    await _mirror.write(key, value);
  }
}

/// Probe-proven localStorage, or in-memory fallback. The probe write
/// catches private-browsing/disabled storage up front (launch time),
/// where a lazy failure would otherwise brick the first save load.
StorageService createWebStorage() {
  try {
    final storage = web.window.localStorage;
    const probeKey = '__second_witness_storage_probe__';
    storage.setItem(probeKey, '1');
    storage.removeItem(probeKey);
    return LocalStorageService(storage);
  } catch (e) {
    debugPrint(
      '[WebStorage] localStorage unavailable ($e); using in-memory storage',
    );
    return MemoryStorageService();
  }
}
