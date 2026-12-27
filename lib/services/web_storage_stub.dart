// Stub for non-web platforms (selected by conditional import in
// web_storage.dart). Non-web builds never call this — Android uses
// FileStorageService — but the factory must resolve/link everywhere.

import '../core/storage_service.dart';

StorageService createWebStorage() => MemoryStorageService();
