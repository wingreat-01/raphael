import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../../../core/transfer.dart';
import 'speech_catalog.dart';
import 'speech_pack_store.dart';
import 'speech_web_cache.dart';

SpeechPackStore createSpeechPackStore() => WebSpeechPackStore();

/// Web: downloads each model file of a pack ([SpeechPack.web]) into Cache
/// Storage after checking its size and SHA-256. A per-pack marker entry is
/// written only once every file is stored. Interrupted downloads resume at
/// the first missing file.
class WebSpeechPackStore implements SpeechPackStore {
  @override
  bool get isSupported => SpeechWebCache.available;

  static String _marker(SpeechPack p) => 'raphael-speech/${p.id}.ready';

  @override
  Future<bool> isInstalled(SpeechPack pack) async =>
      isSupported && pack.web.isNotEmpty && await SpeechWebCache.isMarked(_marker(pack));

  /// Role -> cache URL. The web speech engine reads the files from there.
  @override
  Future<Map<String, String>?> paths(SpeechPack pack) async {
    if (!await isInstalled(pack)) return null;
    return {for (final e in pack.web.entries) e.key: e.value.url};
  }

  @override
  Stream<TransferProgress> download(
    SpeechPack pack,
    TransferCancelToken cancel,
  ) async* {
    if (!isSupported) {
      throw const DownloadException(
        'This browser cannot store speech models (needs https:// or localhost).',
      );
    }
    if (pack.web.isEmpty) {
      throw DownloadException('${pack.name} is not available in the web version.');
    }
    if (await isInstalled(pack)) {
      yield TransferProgress(TransferStage.done, 1, 1);
      return;
    }
    final total = pack.webBytes;
    var done = 0;
    yield TransferProgress(TransferStage.preparing, 0, total);

    for (final f in pack.web.values) {
      if (await SpeechWebCache.has(f.url)) {
        done += f.bytes;
        continue;
      }
      final web.Response resp;
      try {
        resp = await web.window.fetch(f.url.toJS).toDart;
      } catch (e) {
        throw const DownloadException(
          'Download failed. Check your internet connection and try again.',
        );
      }
      if (!resp.ok || resp.body == null) {
        throw DownloadException('Download failed (HTTP ${resp.status}).');
      }
      final reader = resp.body!.getReader() as web.ReadableStreamDefaultReader;
      final data = BytesBuilder(copy: false);
      var lastReport = 0;
      while (true) {
        if (cancel.isCancelled) {
          unawaited(reader.cancel().toDart.catchError((_) => null));
          throw const DownloadException('Download cancelled.');
        }
        final chunk = await reader.read().toDart;
        if (chunk.done) break;
        data.add((chunk.value! as JSUint8Array).toDart);
        if (data.length - lastReport >= 1 << 20) {
          lastReport = data.length;
          yield TransferProgress(TransferStage.transferring, done + data.length, total);
        }
      }
      final bytes = data.takeBytes();
      if (bytes.length != f.bytes) {
        throw DownloadException(
          'The downloaded file has the wrong size (${bytes.length} bytes, '
          'expected ${f.bytes}). Try again.',
        );
      }
      if (f.sha256 != null) {
        yield TransferProgress(TransferStage.verifying, done + bytes.length, total);
        final digest = await web.window.crypto.subtle
            .digest('SHA-256'.toJS, bytes.toJS)
            .toDart;
        final hex = (digest! as JSArrayBuffer).toDart
            .asUint8List()
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();
        if (hex != f.sha256) {
          throw const DownloadException(
            'The downloaded file is damaged (checksum mismatch). Try again.',
          );
        }
      }
      try {
        await SpeechWebCache.write(f.url, bytes);
      } catch (e) {
        throw const DownloadException(
          'The browser refused to store the file. Free some disk space or '
          'allow this site to store data, then try again.',
        );
      }
      done += f.bytes;
      yield TransferProgress(TransferStage.transferring, done, total);
    }

    await SpeechWebCache.mark(_marker(pack));
    yield TransferProgress(TransferStage.done, total, total);
  }

  @override
  Future<void> delete(SpeechPack pack) async {
    if (!isSupported) return;
    await SpeechWebCache.unmark(_marker(pack));
    // Each pack owns its files (no files are shared between packs).
    for (final f in pack.web.values) {
      await SpeechWebCache.delete(f.url);
    }
  }
}
