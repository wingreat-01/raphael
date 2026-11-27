import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../ai_settings.dart';

/// Where API keys are kept. Android: encrypted with the Android Keystore.
/// Web: encrypted in browser storage (weaker; fine for personal use).
abstract interface class KeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureKeyStore implements KeyStore {
  static const _storage = FlutterSecureStorage();
  @override
  Future<String?> read(String key) => _storage.read(key: key);
  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// The user's own API keys, one per service. Never bundled with the app.
class AiKeys extends ChangeNotifier {
  AiKeys({KeyStore? store}) : _store = store ?? SecureKeyStore();

  final KeyStore _store;
  final Map<AiProviderId, String> _keys = {};

  static String _name(AiProviderId id) => 'apikey.${id.name}';

  Future<void> load() async {
    for (final id in AiProviderId.values) {
      try {
        final k = await _store.read(_name(id));
        if (k != null && k.trim().isNotEmpty) _keys[id] = k.trim();
      } catch (_) {
        // Unreadable (e.g. restored backup on another device): ask again.
      }
    }
    try {
      final k = await _store.read(_searchName);
      if (k != null && k.trim().isNotEmpty) _search = k.trim();
    } catch (_) {}
    try {
      final k = await _store.read(_mapsName);
      if (k != null && k.trim().isNotEmpty) _maps = k.trim();
    } catch (_) {}
    notifyListeners();
  }

  String? keyFor(AiProviderId id) => _keys[id];

  // Web search (Tavily) key, stored the same way.
  static const _searchName = 'apikey.tavily';
  String? _search;
  String? get searchKey => _search;

  Future<void> setSearchKey(String? key) async {
    final k = key?.trim() ?? '';
    if (k.isEmpty) {
      _search = null;
      await _store.delete(_searchName);
    } else {
      _search = k;
      await _store.write(_searchName, k);
    }
    notifyListeners();
  }

  // Google Maps (Routes API) key for travel times, stored the same way.
  static const _mapsName = 'apikey.googlemaps';
  String? _maps;
  String? get mapsKey => _maps;

  Future<void> setMapsKey(String? key) async {
    final k = key?.trim() ?? '';
    if (k.isEmpty) {
      _maps = null;
      await _store.delete(_mapsName);
    } else {
      _maps = k;
      await _store.write(_mapsName, k);
    }
    notifyListeners();
  }

  bool has(AiProviderId id) => _keys.containsKey(id);
  bool get any => _keys.isNotEmpty;

  Future<void> set(AiProviderId id, String? key) async {
    final k = key?.trim() ?? '';
    if (k.isEmpty) {
      _keys.remove(id);
      await _store.delete(_name(id));
    } else {
      _keys[id] = k;
      await _store.write(_name(id), k);
    }
    notifyListeners();
  }

  /// Shown in the UI instead of the key itself.
  static String mask(String key) =>
      key.length <= 8 ? '••••' : '${key.substring(0, 4)}••••${key.substring(key.length - 4)}';
}
