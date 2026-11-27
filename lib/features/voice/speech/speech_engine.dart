import 'dart:typed_data';

import 'speech_engine_stub.dart'
    if (dart.library.js_interop) 'speech_engine_web.dart'
    if (dart.library.io) 'speech_engine_native.dart';

/// Synthesized mono audio.
class SpeechAudio {
  const SpeechAudio(this.samples, this.sampleRate);
  final Float32List samples;
  final int sampleRate;

  Duration get duration =>
      Duration(microseconds: samples.length * 1000000 ~/ sampleRate);
}

class SpeechException implements Exception {
  const SpeechException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Offline speech synthesis (Piper voices via sherpa-onnx). Speech
/// recognition uses the phone's built-in recognizer (SpeechRecognizer).
///
/// Models are loaded from paths produced by `SpeechPackStore.paths`.
/// Heavy work runs off the UI thread where the platform allows it.
abstract interface class SpeechEngine {
  factory SpeechEngine() => createSpeechEngine();

  /// False on platforms without a speech runtime.
  bool get isSupported;

  bool get hasVoice;

  /// (Re)loads a Piper (VITS) voice.
  Future<void> loadVoice(Map<String, String> paths);

  /// Synthesizes [text]. [speed] > 1 speaks faster.
  Future<SpeechAudio> synthesize(String text, {double speed = 1.0});

  /// Frees the voice and the background worker.
  Future<void> dispose();
}
