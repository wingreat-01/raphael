import 'dart:async';

import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// What the recognizer reports while listening.
sealed class RecognitionEvent {
  const RecognitionEvent();
}

/// Recognized words so far; [isFinal] ends the utterance.
class RecognizedText extends RecognitionEvent {
  const RecognizedText(this.text, {required this.isFinal});
  final String text;
  final bool isFinal;
}

/// Microphone loudness 0..1 (drives the avatar).
class SoundLevel extends RecognitionEvent {
  const SoundLevel(this.level);
  final double level;
}

/// Listening ended without words ([noSpeech]) or with an error.
class RecognitionFailed extends RecognitionEvent {
  const RecognitionFailed(this.message, {this.noSpeech = false});
  final String message;
  final bool noSpeech;
}

/// Speech to text. The stream from [listen] closes after a final result,
/// a failure, or when listening ends on its own (silence).
abstract interface class SpeechRecognizer {
  /// Checks the microphone permission and the recognition service.
  /// Returns null when ready, else a message for the user.
  Future<String?> init();

  /// (id, display name) of the languages the recognizer supports.
  Future<List<(String, String)>> locales();

  /// [localeId] empty = the phone's language. [pauseFor]: silence that
  /// ends the utterance.
  Stream<RecognitionEvent> listen({
    String localeId = '',
    Duration pauseFor = const Duration(seconds: 3),
    Duration listenFor = const Duration(seconds: 30),
  });

  /// Stop listening and deliver the final result.
  Future<void> stop();

  /// Stop listening and discard what was heard.
  Future<void> cancel();
}

/// The phone's built-in recognizer (Google on most Android phones; the
/// Web Speech API in Chrome). Audio may be processed by Google's servers
/// unless the phone has offline speech packs installed.
class GoogleSpeechRecognizer implements SpeechRecognizer {
  final SpeechToText _stt = SpeechToText();
  StreamController<RecognitionEvent>? _out;
  bool _gotFinal = false;
  String _last = '';

  void _emit(RecognitionEvent e) {
    final out = _out;
    if (out != null && !out.isClosed) out.add(e);
  }

  void _close() {
    final out = _out;
    _out = null;
    if (out != null && !out.isClosed) unawaited(out.close());
  }

  @override
  Future<String?> init() async {
    if (_stt.isAvailable) return null;
    try {
      final ok = await _stt.initialize(
        onError: _onError,
        onStatus: _onStatus,
      );
      if (ok) return null;
      return 'Speech recognition is not available. Allow the microphone for '
          'RAPHAEL, and make sure the Google app (speech services) is installed.';
    } catch (e) {
      return 'Speech recognition could not start: $e';
    }
  }

  void _onStatus(String status) {
    if (status == SpeechToText.doneStatus || status == SpeechToText.notListeningStatus) {
      // Ended by silence or stop(): hand over the last words if no final came.
      if (!_gotFinal && _out != null) {
        Future<void>.delayed(const Duration(milliseconds: 400), () {
          if (_gotFinal || _out == null) return;
          if (_last.trim().isNotEmpty) {
            _gotFinal = true;
            _emit(RecognizedText(_last, isFinal: true));
          } else {
            _emit(const RecognitionFailed("I didn't catch that.", noSpeech: true));
          }
          _close();
        });
      }
    }
  }

  void _onError(SpeechRecognitionError e) {
    if (_gotFinal) return;
    final msg = e.errorMsg;
    final noSpeech = msg.contains('no_match') || msg.contains('speech_timeout');
    _emit(RecognitionFailed(
      switch (msg) {
        _ when noSpeech => "I didn't catch that.",
        _ when msg.contains('permission') =>
          'Microphone permission was denied. Allow it in system settings.',
        _ when msg.contains('network') => 'Speech recognition needs the internet '
            '(or an offline speech pack for your language).',
        _ when msg.contains('busy') => 'The speech service is busy. Try again.',
        _ => 'Speech recognition failed ($msg).',
      },
      noSpeech: noSpeech,
    ));
    _close();
  }

  @override
  Future<List<(String, String)>> locales() async {
    if (await init() != null) return const [];
    final list = await _stt.locales();
    return [for (final l in list) (l.localeId, l.name)];
  }

  @override
  Stream<RecognitionEvent> listen({
    String localeId = '',
    Duration pauseFor = const Duration(seconds: 3),
    Duration listenFor = const Duration(seconds: 30),
  }) {
    _close();
    final out = _out = StreamController<RecognitionEvent>();
    _gotFinal = false;
    _last = '';
    () async {
      final problem = await init();
      if (problem != null) {
        _emit(RecognitionFailed(problem));
        _close();
        return;
      }
      try {
        await _stt.listen(
          onResult: (SpeechRecognitionResult r) {
            _last = r.recognizedWords;
            if (r.finalResult) {
              if (_gotFinal) return;
              _gotFinal = true;
              _emit(RecognizedText(r.recognizedWords, isFinal: true));
              _close();
            } else {
              _emit(RecognizedText(r.recognizedWords, isFinal: false));
            }
          },
          // Android reports roughly -2..10 dB.
          onSoundLevelChange: (db) => _emit(SoundLevel(((db + 2) / 12).clamp(0.0, 1.0))),
          listenOptions: SpeechListenOptions(
            localeId: localeId.isEmpty ? null : localeId,
            partialResults: true,
            cancelOnError: true,
            listenMode: ListenMode.dictation,
            pauseFor: pauseFor,
            listenFor: listenFor,
            autoPunctuation: true,
          ),
        );
      } catch (e) {
        _emit(RecognitionFailed('Speech recognition failed: $e'));
        _close();
      }
    }();
    return out.stream;
  }

  @override
  Future<void> stop() => _stt.stop();

  @override
  Future<void> cancel() async {
    _gotFinal = true; // drop anything still arriving
    await _stt.cancel();
    _close();
  }
}
