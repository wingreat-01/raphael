import 'speech_engine.dart';

SpeechEngine createSpeechEngine() => UnsupportedSpeechEngine();

/// Platforms without a speech runtime.
class UnsupportedSpeechEngine implements SpeechEngine {
  static const _msg = 'Spoken replies are not available on this platform.';

  @override
  bool get isSupported => false;
  @override
  bool get hasVoice => false;
  @override
  Future<void> loadVoice(Map<String, String> paths) =>
      Future.error(const SpeechException(_msg));
  @override
  Future<SpeechAudio> synthesize(String text, {double speed = 1.0}) =>
      Future.error(const SpeechException(_msg));
  @override
  Future<void> dispose() async {}
}
