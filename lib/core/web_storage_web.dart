import 'dart:js_interop';

import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

Future<bool?> requestPersistentStorage() async {
  try {
    final storage = web.window.navigator.storage;
    if ((await storage.persisted().toDart).toDart) return true;
    return (await storage.persist().toDart).toDart;
  } catch (_) {
    return false;
  }
}

Future<bool?> isStoragePersistent() async {
  try {
    return (await web.window.navigator.storage.persisted().toDart).toDart;
  } catch (_) {
    return false;
  }
}

Future<({int usage, int quota})?> storageEstimate() async {
  try {
    final e = await web.window.navigator.storage.estimate().toDart;
    return (usage: e.usage.toInt(), quota: e.quota.toInt());
  } catch (_) {
    return null;
  }
}

bool hasWebGpu() => web.window.navigator.has('gpu');
