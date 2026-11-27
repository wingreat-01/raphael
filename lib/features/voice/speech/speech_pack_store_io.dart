import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/file_download_io.dart';
import '../../../core/transfer.dart';
import 'speech_catalog.dart';
import 'speech_pack_store.dart';

SpeechPackStore createSpeechPackStore() => IoSpeechPackStore();

/// Stores speech models in `<app support>/speech/<pack id>/`.
/// A `.ready` marker is written only after a complete, verified install.
class IoSpeechPackStore implements SpeechPackStore {
  IoSpeechPackStore({Future<Directory> Function()? baseDir})
      : _baseDir = baseDir ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _baseDir;
  static String get _sep => Platform.pathSeparator;

  @override
  bool get isSupported => true;

  Future<Directory> _packDir(SpeechPack p) async =>
      Directory('${(await _baseDir()).path}${_sep}speech$_sep${p.id}');

  @override
  Future<bool> isInstalled(SpeechPack pack) async =>
      File('${(await _packDir(pack)).path}$_sep.ready').existsSync();

  @override
  Future<Map<String, String>?> paths(SpeechPack pack) async {
    if (!await isInstalled(pack)) return null;
    final dir = (await _packDir(pack)).path;
    return {
      'dir': dir,
      for (final e in pack.files.entries) e.key: '$dir$_sep${e.value}',
      for (final d in pack.keepDirs) d: '$dir$_sep$d',
    };
  }

  @override
  Stream<TransferProgress> download(
    SpeechPack pack,
    TransferCancelToken cancel,
  ) async* {
    if (await isInstalled(pack)) {
      yield TransferProgress(TransferStage.done, 1, 1);
      return;
    }
    final dir = await _packDir(pack);
    await dir.create(recursive: true);
    final fileName = pack.url.split('/').last;
    final download = File('${dir.path}$_sep$fileName');

    yield* downloadFile(
      url: pack.url,
      dest: download,
      expectedBytes: pack.downloadBytes,
      sha256Hex: pack.sha256,
      cancel: cancel,
    );

    if (pack.isArchive) {
      yield TransferProgress(TransferStage.extracting, 0, null);
      try {
        final root = pack.archiveRoot;
        final wanted = pack.files.values.toSet();
        final keep = pack.keepDirs;
        final archivePath = download.path;
        final outDir = dir.path;
        await Isolate.run(() => _extract(archivePath, outDir, root, wanted, keep));
      } catch (e) {
        await _wipe(dir);
        throw DownloadException('Could not unpack ${pack.name}: $e');
      } finally {
        if (download.existsSync()) await download.delete();
      }
    }

    // Every required file must exist before the pack counts as installed.
    for (final rel in pack.files.values) {
      if (!File('${dir.path}$_sep$rel').existsSync()) {
        await _wipe(dir);
        throw DownloadException('${pack.name} is missing "$rel" after install.');
      }
    }
    await File('${dir.path}$_sep.ready').writeAsString('ok');
    yield TransferProgress(TransferStage.done, 1, 1);
  }

  /// bz2 -> temporary .tar -> only the wanted files. Runs in an isolate.
  static void _extract(String archivePath, String outDir, String? root,
      Set<String> wanted, List<String> keepDirs) {
    final sep = Platform.pathSeparator;
    final tarPath = '$archivePath.tar';
    final input = InputFileStream(archivePath);
    final tarOut = OutputFileStream(tarPath);
    try {
      BZip2Decoder().decodeStream(input, tarOut, verify: true);
    } finally {
      input.closeSync();
      tarOut.closeSync();
    }
    final tarIn = InputFileStream(tarPath);
    try {
      final archive = TarDecoder().decodeStream(tarIn);
      for (final f in archive.files) {
        if (!f.isFile) continue;
        var name = f.name.replaceAll('\\', '/');
        if (root != null && name.startsWith('$root/')) {
          name = name.substring(root.length + 1);
        }
        final keep = wanted.contains(name) ||
            keepDirs.any((d) => name.startsWith('$d/'));
        if (!keep || name.contains('..')) continue;
        final out = File('$outDir$sep${name.replaceAll('/', sep)}');
        out.parent.createSync(recursive: true);
        final os = OutputFileStream(out.path);
        try {
          f.writeContent(os);
        } finally {
          os.closeSync();
        }
      }
    } finally {
      tarIn.closeSync();
      final t = File(tarPath);
      if (t.existsSync()) t.deleteSync();
    }
  }

  @override
  Future<void> delete(SpeechPack pack) async => _wipe(await _packDir(pack));

  static Future<void> _wipe(Directory d) async {
    if (d.existsSync()) await d.delete(recursive: true);
  }
}
