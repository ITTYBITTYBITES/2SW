// Web implementation (selected by conditional import in
// web_storage.dart only when dart.library.html is available).
// Backs StorageService with window.localStorage so web saves survive
// reloads. Any failure (private browsing, quota, disabled storage)
// falls back to MemoryStorageService so web launch never bricks.

import 'dart:html' as html;

import 'package:flutter/foundation.dart';

import '../core/storage_service.dart';

class LocalStorageService implements StorageService {
  final html.Storage _localStorage;

  LocalStorageService(this._localStorage);

  @override
  Future<String?> read(String key) async {
    try {
      return _localStorage[key];
    } catch (e) {
      debugPrint('[WebStorage] read($key) failed, treating as missing: $e');
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      _localStorage[key] = value;
    } catch (e) {
      // Quota exceeded / storage revoked mid-session: drop the write
      // instead of crashing the caller (saves are best-effort here).
      debugPrint('[WebStorage] write($key) failed, dropping save: $e');
    }
  }
}

/// Probe-proven localStorage, or in-memory fallback. The probe write
/// catches private-browsing/disabled storage up front (launch time),
/// where a lazy failure would otherwise brick the first save load.
StorageService createWebStorage() {
  try {
    final storage = html.window.localStorage;
    const probeKey = '__second_witness_storage_probe__';
    storage[probeKey] = '1';
    storage.remove(probeKey);
    return LocalStorageService(storage);
  } catch (e) {
    debugPrint(
      '[WebStorage] localStorage unavailable ($e); using in-memory storage',
    );
    return MemoryStorageService();
  }
}
