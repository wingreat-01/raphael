import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Browser Cache Storage holding downloaded speech model files, keyed by
/// their source URL. Survives reloads and works offline.
///
/// Files are stored as parts of at most [partBytes]: browsers may reject
/// single entries of a few hundred MB (seen at 200 MB in Chrome on a nearly
/// full disk).
abstract final class SpeechWebCache {
  static const name = 'raphael-speech-v2';
  static const partBytes = 32 * 1024 * 1024;

  static bool get available =>
      globalContext.has('caches') && web.window.isSecureContext;

  static Future<web.Cache> open() => web.window.caches.open(name).toDart;

  /// Absolute URL used as the cache key for [url].
  static String key(String url) => Uri.base.resolve(url).toString();

  static String _part(String url, int i) => '${key(url)}?raphael-part=$i';
  static String _meta(String url) => '${key(url)}?raphael-parts';

  static Future<bool> has(String url) async =>
      (await (await open()).match(_meta(url).toJS).toDart) != null;

  /// Stores [bytes] for [url]; the file counts as present only once every
  /// part is written.
  static Future<void> write(String url, Uint8List bytes) async {
    final cache = await open();
    final parts = (bytes.length + partBytes - 1) ~/ partBytes;
    for (var i = 0; i < parts; i++) {
      final end = (i + 1) * partBytes > bytes.length ? bytes.length : (i + 1) * partBytes;
      final slice = Uint8List.sublistView(bytes, i * partBytes, end);
      await cache.put(_part(url, i).toJS, web.Response(slice.toJS)).toDart;
    }
    await cache.put(_meta(url).toJS, web.Response('$parts'.toJS)).toDart;
  }

  /// File bytes, or null when the file is not cached.
  static Future<Uint8List?> read(String url) async {
    final cache = await open();
    final meta = await cache.match(_meta(url).toJS).toDart;
    if (meta == null) return null;
    final parts = int.parse((await meta.text().toDart).toDart);
    final out = BytesBuilder(copy: false);
    for (var i = 0; i < parts; i++) {
      final r = await cache.match(_part(url, i).toJS).toDart;
      if (r == null) return null;
      out.add((await r.arrayBuffer().toDart).toDart.asUint8List());
    }
    return out.takeBytes();
  }

  static Future<void> delete(String url) async {
    final cache = await open();
    final meta = await cache.match(_meta(url).toJS).toDart;
    final parts = meta == null ? 0 : int.tryParse((await meta.text().toDart).toDart) ?? 0;
    await cache.delete(_meta(url).toJS).toDart;
    for (var i = 0; i < parts; i++) {
      await cache.delete(_part(url, i).toJS).toDart;
    }
  }

  /// Small marker entries (e.g. "pack installed").
  static Future<void> mark(String id) async =>
      (await open()).put(key(id).toJS, web.Response('ok'.toJS)).toDart;
  static Future<bool> isMarked(String id) async =>
      (await (await open()).match(key(id).toJS).toDart) != null;
  static Future<void> unmark(String id) async =>
      (await open()).delete(key(id).toJS).toDart;
}
