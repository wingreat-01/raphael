import 'web_storage_stub.dart'
    if (dart.library.js_interop) 'web_storage_web.dart' as impl;

/// Asks the browser to keep RAPHAEL's data (chats, memories, cached models)
/// instead of evicting it under storage pressure. Returns whether storage is
/// persistent; null outside the browser.
Future<bool?> requestPersistentStorage() => impl.requestPersistentStorage();

/// Whether browser storage is already persistent (null outside the browser).
Future<bool?> isStoragePersistent() => impl.isStoragePersistent();

/// Browser storage used and allowed, in bytes (null outside the browser).
Future<({int usage, int quota})?> storageEstimate() => impl.storageEstimate();

/// Whether the browser exposes WebGPU (false outside the browser).
bool hasWebGpu() => impl.hasWebGpu();
