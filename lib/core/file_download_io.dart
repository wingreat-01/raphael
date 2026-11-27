import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

import 'transfer.dart';

/// Downloads [url] to [dest] with resume (HTTP Range) and optional SHA-256
/// verification. Writes to `<dest>.part` and renames only when verified.
Stream<TransferProgress> downloadFile({
  required String url,
  required File dest,
  required int expectedBytes,
  String? sha256Hex,
  required TransferCancelToken cancel,
  Future<void> Function(int bytesNeeded)? ensureSpace,
}) async* {
  final part = File('${dest.path}.part');
  if (dest.existsSync()) {
    yield TransferProgress(TransferStage.done, expectedBytes, expectedBytes);
    return;
  }
  var offset = part.existsSync() ? part.lengthSync() : 0;
  if (offset > expectedBytes) {
    await part.delete();
    offset = 0;
  }
  await ensureSpace?.call(expectedBytes - offset);
  yield TransferProgress(TransferStage.preparing, offset, expectedBytes);

  if (offset < expectedBytes) {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    IOSink? sink;
    try {
      final req = await client.getUrl(Uri.parse(url));
      if (offset > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
      final res = await req.close();
      if (res.statusCode == HttpStatus.ok) {
        offset = 0; // server ignored the range: restart
      } else if (res.statusCode != HttpStatus.partialContent) {
        throw DownloadException('Download failed (HTTP ${res.statusCode}).');
      }
      sink = part.openWrite(mode: offset > 0 ? FileMode.append : FileMode.write);
      var received = offset;
      var lastEmit = DateTime.now();
      await for (final chunk in res) {
        if (cancel.isCancelled) {
          throw const DownloadException('Download cancelled.');
        }
        sink.add(chunk);
        received += chunk.length;
        if (DateTime.now().difference(lastEmit).inMilliseconds > 200) {
          lastEmit = DateTime.now();
          yield TransferProgress(TransferStage.transferring, received, expectedBytes);
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
    } on SocketException {
      throw const DownloadException(
        'No internet connection. Downloads need internet; '
        'the partial file is kept and will resume.',
      );
    } on HttpException catch (e) {
      throw DownloadException('Download interrupted: ${e.message}');
    } finally {
      await sink?.close();
      client.close(force: true);
    }
  }

  if (part.lengthSync() != expectedBytes) {
    await part.delete();
    throw const DownloadException(
      'Downloaded file has the wrong size and was removed. Please retry.',
    );
  }
  if (sha256Hex != null) {
    yield TransferProgress(TransferStage.verifying, expectedBytes, expectedBytes);
    if (await sha256OfFile(part.path) != sha256Hex) {
      await part.delete();
      throw const DownloadException(
        'Checksum mismatch: the downloaded file is corrupt and was removed.',
      );
    }
  }
  await part.rename(dest.path);
  yield TransferProgress(TransferStage.done, expectedBytes, expectedBytes);
}

/// Hashes in a background isolate so the UI stays smooth.
Future<String> sha256OfFile(String path) => Isolate.run(
      () async => (await sha256.bind(File(path).openRead()).first).toString(),
    );
