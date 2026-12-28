// Conditional-import factory: web builds get the localStorage-backed
// StorageService; every other platform gets the in-memory stub and
// the dart:html implementation is never compiled in.

import 'web_storage_stub.dart'
    if (dart.library.html) 'web_storage_web.dart' as impl;

import '../core/storage_service.dart';

/// Web storage for AppController (call only under kIsWeb). Falls back
/// to MemoryStorageService internally if localStorage throws, so web
/// launch can never brick on storage availability.
StorageService createWebStorage() => impl.createWebStorage();
