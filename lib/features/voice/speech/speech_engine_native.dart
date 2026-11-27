import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

import 'speech_engine.dart';

SpeechEngine createSpeechEngine() => NativeSpeechEngine();

/// sherpa-onnx running in a dedicated background isolate, so speech
/// synthesis never blocks the UI or the avatar animation.
class NativeSpeechEngine implements SpeechEngine {
  NativeSpeechEngine({this.libraryDir});

  /// Folder of the sherpa-onnx native library. Null = bundled with the app
  /// (Android/iOS/desktop builds). Tests on a host pass the package folder.
  final String? libraryDir;

  Isolate? _isolate;
  SendPort? _tx;
  ReceivePort? _rx;
  Future<void>? _starting;
  final _pending = <int, Completer<Object?>>{};
  var _seq = 0;
  bool _voice = false;

  @override
  bool get isSupported => true;
  @override
  bool get hasVoice => _voice;

  Future<void> _start() => _starting ??= () async {
        final rx = _rx = ReceivePort();
        final ready = Completer<SendPort>();
        rx.listen((msg) {
          if (msg == null || (msg is List && msg.length == 2)) {
            // Worker exited or crashed: fail everything still waiting.
            final why = msg == null ? 'Speech engine stopped.' : 'Speech engine crashed: ${msg[0]}';
            for (final c in _pending.values) {
              c.completeError(SpeechException(why));
            }
            _pending.clear();
            _starting = null;
            _tx = null;
            _voice = false;
            return;
          }
          if (msg is SendPort) {
            ready.complete(msg);
          } else if (msg is List && msg.length == 3) {
            final c = _pending.remove(msg[0] as int);
            final err = msg[1] as String?;
            if (err != null) {
              c?.completeError(SpeechException(err));
            } else {
              c?.complete(msg[2]);
            }
          }
        });
        _isolate = await Isolate.spawn(
          _worker,
          [rx.sendPort, libraryDir ?? Platform.environment['SHERPA_ONNX_LIB_DIR']],
          debugName: 'raphael-speech',
          onError: rx.sendPort,
          onExit: rx.sendPort,
        );
        _tx = await ready.future;
      }();

  Future<T> _call<T>(String op, [Object? arg]) async {
    await _start();
    final id = _seq++;
    final c = Completer<Object?>();
    _pending[id] = c;
    _tx!.send([id, op, arg]);
    return (await c.future) as T;
  }

  @override
  Future<void> loadVoice(Map<String, String> paths) async {
    await _call<Object?>('loadVoice', paths);
    _voice = true;
  }

  @override
  Future<SpeechAudio> synthesize(String text, {double speed = 1.0}) async {
    final r = await _call<List<Object?>>('synthesize', [text, speed]);
    return SpeechAudio(r[0]! as Float32List, r[1]! as int);
  }

  @override
  Future<void> dispose() async {
    if (_tx != null) {
      try {
        await _call<Object?>('dispose').timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    _isolate?.kill(priority: Isolate.immediate);
    _rx?.close();
    for (final c in _pending.values) {
      c.completeError(const SpeechException('Speech engine closed.'));
    }
    _pending.clear();
    _isolate = null;
    _tx = null;
    _starting = null;
    _voice = false;
  }

  // ------------------------------------------------------------- worker

  static void _worker(List<Object?> args) {
    final reply = args[0]! as SendPort;
    final libDir = args[1] as String?;
    final port = ReceivePort();
    reply.send(port.sendPort);

    var initialized = false;
    so.OfflineTts? tts;

    void ensureInit() {
      if (initialized) return;
      if (libDir != null && Platform.isWindows) {
        // Load the bundled ONNX Runtime first: Windows may otherwise resolve
        // an incompatible onnxruntime.dll from System32.
        DynamicLibrary.open('$libDir${Platform.pathSeparator}onnxruntime.dll');
      }
      so.initBindings(libDir);
      initialized = true;
    }

    port.listen((msg) {
      final m = msg as List;
      final id = m[0] as int;
      final op = m[1] as String;
      final arg = m[2];
      try {
        Object? result;
        switch (op) {
          case 'loadVoice':
            ensureInit();
            final p = (arg! as Map).cast<String, String>();
            tts?.free();
            tts = so.OfflineTts(so.OfflineTtsConfig(
              model: so.OfflineTtsModelConfig(
                vits: so.OfflineTtsVitsModelConfig(
                  model: p['model']!,
                  tokens: p['tokens']!,
                  lexicon: p['lexicon']!,
                ),
                numThreads: 2,
                debug: false,
              ),
            ));
          case 'synthesize':
            final t = tts;
            if (t == null) throw const SpeechException('No voice loaded.');
            final a = arg! as List;
            final audio = t.generate(
              text: a[0]! as String,
              speed: (a[1]! as num).toDouble(),
            );
            result = [audio.samples, audio.sampleRate];
          case 'dispose':
            tts?.free();
            tts = null;
            reply.send([id, null, null]);
            port.close();
            return;
        }
        reply.send([id, null, result]);
      } catch (e) {
        reply.send([id, e is SpeechException ? e.message : 'Speech engine error: $e', null]);
      }
    });
  }
}
