import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

import 'speech_engine.dart';
import 'speech_web_cache.dart';

SpeechEngine createSpeechEngine() => WebSpeechEngine();

/// sherpa-onnx compiled to WebAssembly (single-threaded), for Piper voices.
///
/// Model files come from [SpeechWebCache]; they are copied into the WASM
/// virtual file system only while the voice is being created, then removed.
///
/// Limitation: the browser build has no worker thread, so synthesis runs on
/// the page's main thread and the UI pauses briefly per sentence.
class WebSpeechEngine implements SpeechEngine {
  Future<void>? _init;
  so.OfflineTts? _tts;

  /// Serializes work: the WASM runtime is not re-entrant.
  Future<void> _queue = Future.value();

  @override
  bool get isSupported => SpeechWebCache.available;
  @override
  bool get hasVoice => _tts != null;

  Future<T> _run<T>(Future<T> Function() work) {
    final result = _queue.then((_) async {
      // Let the UI paint its new state before the main thread is busy.
      await Future<void>.delayed(const Duration(milliseconds: 16));
      return work();
    });
    _queue = result.then((_) {}, onError: (_) {});
    return result.catchError((Object e) => throw e is SpeechException
        ? e
        : SpeechException('Speech engine error: $e'));
  }

  Future<void> _ensureInit() => _init ??= so.initBindingsAsync().catchError((Object e) {
        _init = null;
        throw SpeechException('The speech runtime could not start: $e');
      });

  JSObject get _fs =>
      (globalContext.getProperty('Module'.toJS)! as JSObject).getProperty('FS'.toJS)!
          as JSObject;

  @override
  Future<void> loadVoice(Map<String, String> paths) => _run(() async {
        await _ensureInit();
        final fs = _fs;
        try {
          fs.callMethod('mkdir'.toJS, '/raphael'.toJS);
        } catch (_) {} // already exists
        final written = <String>[];
        try {
          final p = <String, String>{};
          for (final role in const ['model', 'tokens', 'lexicon']) {
            final url = paths[role];
            if (url == null) throw SpeechException('Missing voice file "$role".');
            final bytes = await SpeechWebCache.read(url);
            if (bytes == null) {
              throw const SpeechException(
                'A voice file is missing from browser storage. '
                'Download the voice again in Voice settings.',
              );
            }
            final path = '/raphael/$role-${url.split('/').last}';
            fs.callMethod('writeFile'.toJS, path.toJS, bytes.toJS);
            written.add(path);
            p[role] = path;
          }
          final t = so.OfflineTts(so.OfflineTtsConfig(
            model: so.OfflineTtsModelConfig(
              vits: so.OfflineTtsVitsModelConfig(
                model: p['model']!,
                tokens: p['tokens']!,
                lexicon: p['lexicon']!,
              ),
              numThreads: 1,
              debug: false,
            ),
          ));
          _tts?.free();
          _tts = t;
        } finally {
          for (final f in written) {
            try {
              fs.callMethod('unlink'.toJS, f.toJS);
            } catch (_) {}
          }
        }
      });

  @override
  Future<SpeechAudio> synthesize(String text, {double speed = 1.0}) =>
      _run(() async {
        final t = _tts;
        if (t == null) throw const SpeechException('No voice loaded.');
        final audio = t.generate(text: text, speed: speed);
        return SpeechAudio(audio.samples, audio.sampleRate);
      });

  @override
  Future<void> dispose() async {
    await _queue;
    _tts?.free();
    _tts = null;
  }
}
