// Real offline voice tests (sherpa-onnx Piper voice; speech recognition is
// the phone's built-in recognizer and is tested on the device).
//
// Run with the downloaded release files in one folder:
//   RAPHAEL_SPEECH_DIR=<folder with vits-piper-en_GB-jenny_dioco-medium.tar.bz2
//                       and lexicon-en-us.txt>
//   SHERPA_ONNX_LIB_DIR=<pub cache>/sherpa_onnx_windows-2.0.1/windows/x64
//   flutter test test/integration/speech_offline_test.dart
//
// All Dart HTTP is blocked: installing comes from the local files and
// speaking runs offline.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raphael/core/transfer.dart';
import 'package:raphael/features/voice/audio/audio_utils.dart';
import 'package:raphael/features/voice/speech/speech_catalog.dart';
import 'package:raphael/features/voice/speech/speech_engine_native.dart';
import 'package:raphael/features/voice/speech/speech_pack_store_io.dart';

class _NoNetwork extends HttpOverrides {
  int attempts = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    attempts++;
    throw const SocketException('Network blocked by offline test');
  }
}

void main() {
  final src = Platform.environment['RAPHAEL_SPEECH_DIR'];
  final skip = src == null || Platform.environment['SHERPA_ONNX_LIB_DIR'] == null
      ? 'RAPHAEL_SPEECH_DIR / SHERPA_ONNX_LIB_DIR not set'
      : null;
  const timeout = Timeout(Duration(minutes: 10));
  final noNet = _NoNetwork();
  late Directory base;
  late IoSpeechPackStore store;
  final engine = NativeSpeechEngine();

  final jenny = SpeechCatalog.voices.first;
  const lexicon = SpeechCatalog.lexiconEn;

  setUpAll(() async {
    if (skip != null) return;
    HttpOverrides.global = noNet;
    base = await Directory.systemTemp.createTemp('raphael_speech_');
    store = IoSpeechPackStore(baseDir: () async => base);
    // Pre-place each release file where the downloader expects it.
    for (final p in [jenny, lexicon]) {
      final dir = Directory('${base.path}/speech/${p.id}')..createSync(recursive: true);
      final name = p.url.split('/').last;
      File('$src/$name').copySync('${dir.path}/$name');
    }
  });

  tearDownAll(() async {
    await engine.dispose();
    HttpOverrides.global = null;
    if (skip == null) await base.delete(recursive: true);
    expect(noNet.attempts, 0, reason: 'Speech must not use the network');
  });

  test('installs packs from verified archives (checksum + extraction)', () async {
    for (final p in [jenny, lexicon]) {
      final sw = Stopwatch()..start();
      final events = await store.download(p, TransferCancelToken()).toList();
      expect(events.last.stage, TransferStage.done);
      expect(await store.isInstalled(p), isTrue);
      debugPrint('${p.name}: installed in ${sw.elapsedMilliseconds} ms');
    }
    final jennyDir = Directory((await store.paths(jenny))!['dir']!);
    final kept = jennyDir.listSync().map((f) => f.uri.pathSegments.last).toSet();
    expect(kept, containsAll(['en_GB-jenny_dioco-medium.onnx', 'tokens.txt']));
    expect(File((await store.paths(lexicon))!['lexicon']!).existsSync(), isTrue);
  }, skip: skip, timeout: timeout);

  test('Piper voice speaks, and speed changes the pace', () async {
    await engine.loadVoice({
      ...(await store.paths(jenny))!,
      ...(await store.paths(lexicon))!,
    });
    const line = 'Good evening, Master. All systems are operating normally.';
    final sw = Stopwatch()..start();
    final audio = await engine.synthesize(line);
    final synthMs = sw.elapsedMilliseconds;
    debugPrint('TTS: ${audio.duration.inMilliseconds} ms of audio at '
        '${audio.sampleRate} Hz generated in $synthMs ms');
    expect(audio.sampleRate, 22050);
    expect(audio.duration.inMilliseconds, greaterThan(1500));
    expect(meterLevel(audio.samples), greaterThan(0.05), reason: 'not silent');

    // Speed changes the duration.
    final fast = await engine.synthesize(line, speed: 1.4);
    expect(fast.samples.length, lessThan(audio.samples.length * 0.85));

  }, skip: skip, timeout: timeout);
}
