// Test doubles only. Production code never uses these.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:raphael/core/transfer.dart';
import 'package:raphael/features/ai/ai_settings.dart';
import 'package:raphael/features/ai/online/ai_keys.dart';
import 'package:raphael/features/ai/online/ai_service.dart';
import 'package:raphael/features/chat/assistant_responder.dart';
import 'package:raphael/features/chat/chat_models.dart';
import 'package:raphael/features/memory/memory_extractor.dart';
import 'package:raphael/features/memory/memory_service.dart';
import 'package:raphael/features/memory/memory_text.dart';
import 'package:raphael/features/memory/text_embedder.dart';
import 'package:raphael/features/tools/core/tool_planner.dart';
import 'package:raphael/features/tools/data/reminder_service.dart';
import 'package:raphael/features/tools/data/reminder_voice.dart';
import 'package:raphael/features/voice/audio/audio_output.dart';
import 'package:raphael/features/voice/audio/audio_utils.dart';
import 'package:raphael/features/voice/speech/speech_catalog.dart';
import 'package:raphael/features/voice/speech/speech_engine.dart';
import 'package:raphael/features/voice/speech/speech_pack_store.dart';
import 'package:raphael/features/voice/speech/speech_recognizer.dart';

/// Scripted responder for widget tests.
class FakeResponder implements AssistantResponder {
  FakeResponder({
    this.ready = true,
    this.reply = 'Test reply.',
    this.thinkDelay = const Duration(milliseconds: 200),
  });

  Duration thinkDelay;

  bool ready;
  String reply;
  bool cancelled = false;
  List<ChatMessage>? lastHistory;
  String? lastToolNote;

  @override
  bool get isReady => ready;

  @override
  void cancel() => cancelled = true;

  @override
  String? get modelName => 'Fake model';

  String? lastToolGuidance;

  @override
  Stream<String> respond(List<ChatMessage> history, {String? toolNote, String? toolGuidance}) async* {
    lastToolNote = toolNote;
    lastToolGuidance = toolGuidance;
    lastHistory = history;
    await Future<void>.delayed(thinkDelay);
    for (final w in reply.split(' ')) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      yield '$w ';
    }
  }
}

// ------------------------------------------------------------------ voice

/// Scripted voice engine: synthesizes a short tone per sentence.
class FakeSpeechEngine implements SpeechEngine {
  final synthesized = <String>[];
  final synthSpeeds = <double>[];
  Map<String, String>? voicePaths;
  bool _voice = false;
  int disposals = 0;

  @override
  bool get isSupported => true;
  @override
  bool get hasVoice => _voice;

  @override
  Future<void> loadVoice(Map<String, String> paths) async {
    voicePaths = paths;
    _voice = true;
  }

  @override
  Future<SpeechAudio> synthesize(String text, {double speed = 1.0}) async {
    synthesized.add(text);
    synthSpeeds.add(speed);
    return SpeechAudio(
      Float32List.fromList(List.generate(2205, (i) => 0.3 * math.sin(i / 5))),
      22050,
    );
  }

  /// Like the real engines: frees the voice; loading again works.
  @override
  Future<void> dispose() async {
    disposals++;
    _voice = false;
  }
}

class FakeSpeechPackStore implements SpeechPackStore {
  FakeSpeechPackStore({Set<String>? installed})
      : installed = installed ?? SpeechCatalog.all.map((p) => p.id).toSet();
  final Set<String> installed;

  @override
  bool get isSupported => true;
  @override
  Future<bool> isInstalled(SpeechPack pack) async => installed.contains(pack.id);
  @override
  Future<Map<String, String>?> paths(SpeechPack pack) async =>
      installed.contains(pack.id)
          ? {'dir': '/fake/${pack.id}', for (final e in pack.files.entries) e.key: '/fake/${pack.id}/${e.value}'}
          : null;
  @override
  Stream<TransferProgress> download(SpeechPack pack, TransferCancelToken c) async* {
    installed.add(pack.id);
    yield TransferProgress(TransferStage.done, 1, 1);
  }

  @override
  Future<void> delete(SpeechPack pack) async => installed.remove(pack.id);
}

/// Speech recognizer the test drives: [hear] streams words and loudness;
/// [stop] (push-to-talk release) or [pause] (silence) deliver the final text.
class FakeRecognizer implements SpeechRecognizer {
  FakeRecognizer({this.transcript = 'What time is it'});

  /// What the "user" says.
  String transcript;

  /// Simulates a denied microphone permission.
  String? problem;
  StreamController<RecognitionEvent>? _c;
  String lastLocale = '';
  bool get isListening => _c != null;

  @override
  Future<String?> init() async => problem;

  @override
  Future<List<(String, String)>> locales() async =>
      const [('en_US', 'English (United States)'), ('fil_PH', 'Filipino (Philippines)')];

  @override
  Stream<RecognitionEvent> listen({
    String localeId = '',
    Duration pauseFor = const Duration(seconds: 3),
    Duration listenFor = const Duration(seconds: 30),
  }) {
    lastLocale = localeId;
    final c = _c = StreamController<RecognitionEvent>();
    return c.stream;
  }

  /// Partial words plus a loud sound level.
  void hear() {
    _c?.add(const SoundLevel(0.8));
    _c?.add(RecognizedText(transcript.split(' ').first, isFinal: false));
  }

  /// The recognizer ends the utterance after silence (hands-free).
  void pause() => _finish();

  /// Nothing was said before the recognizer gave up.
  void silence() {
    _c?.add(const RecognitionFailed("I didn't catch that.", noSpeech: true));
    _close();
  }

  void _finish() {
    _c?.add(RecognizedText(transcript, isFinal: true));
    _close();
  }

  void _close() {
    unawaited(_c?.close());
    _c = null;
  }

  @override
  Future<void> stop() async => _finish();

  @override
  Future<void> cancel() async => _close();
}

/// Speaker that "plays" each clip for [clip] and records what it played.
class FakeAudioOutput implements AudioOutput {
  FakeAudioOutput({this.clip = const Duration(milliseconds: 30)});
  final Duration clip;
  final _level = ValueNotifier<double>(0);
  int played = 0;
  int stopped = 0;
  Completer<void>? _current;

  @override
  ValueListenable<double> get level => _level;

  @override
  Future<void> play(Float32List samples, int sampleRate) async {
    played++;
    final c = _current = Completer<void>();
    _level.value = meterLevel(samples);
    Timer(clip, () {
      if (!c.isCompleted) c.complete();
    });
    await c.future;
    _level.value = 0;
  }

  @override
  Future<void> stop() async {
    stopped++;
    final c = _current;
    if (c != null && !c.isCompleted) c.complete();
  }

  @override
  Future<void> dispose() async {}
}

// ------------------------------------------------------------------ memory

/// Returns scripted memory candidates; records what it was asked.
class FakeMemoryLearner implements MemoryLearner {
  final calls = <String>[];
  List<MemoryCandidate> next = const [];
  String? summary = 'The user asked about testing.';

  @override
  Future<List<MemoryCandidate>?> extract(String userMessage) async {
    calls.add(userMessage);
    return next;
  }

  @override
  Future<String?> summarize(String transcript) async => summary;
}

/// Deterministic bag-of-words "embeddings" (hashed, L2-normalized), so
/// texts sharing words are similar. Stands in for the real model in tests.
class FakeEmbedder implements TextEmbedder {
  static const dims = 64;
  @override
  String get modelId => 'fake-bow';
  @override
  bool get isReady => true;
  @override
  Future<bool> ensureReady() async => true;

  Float32List _vec(String t) {
    final v = Float32List(dims);
    for (final w in keywords(t)) {
      v[w.hashCode.abs() % dims] += 1;
    }
    var n = 0.0;
    for (final x in v) {
      n += x * x;
    }
    n = math.sqrt(n);
    if (n > 0) {
      for (var i = 0; i < dims; i++) {
        v[i] /= n;
      }
    }
    return v;
  }

  @override
  Future<Float32List> embedQuery(String text) async => _vec(text);
  @override
  Future<List<Float32List>> embedDocuments(List<String> texts) async =>
      [for (final t in texts) _vec(t)];
  @override
  Future<void> dispose() async {}
}

// ------------------------------------------------------------------- tools

/// Returns a scripted tool request (or none) without a model.
class FakeToolPlanner implements ToolPlanner {
  ToolRequest? next;
  final asked = <String>[];
  final earlier = <String?>[];
  @override
  Future<ToolRequest?> plan(String message, {String? earlier}) async {
    asked.add(message);
    this.earlier.add(earlier);
    return next;
  }
}

/// Records scheduled reminders; can simulate notifications being blocked.
class FakeReminderNotifier implements ReminderNotifier {
  final scheduled = <int, (String, DateTime)>{};
  bool blocked = false;
  final sounds = <int, String?>{};
  final forgotten = <int>[];
  @override
  Future<ReminderDelivery> schedule(int id, String text, DateTime when, {String? soundUri}) async {
    sounds[id] = soundUri;
    if (blocked) {
      throw const ReminderException('Notifications are turned off for RAPHAEL.');
    }
    scheduled[id] = (text, when);
    return ReminderDelivery.exact;
  }

  @override
  Future<void> cancel(int id) async => scheduled.remove(id);

  @override
  Future<void> forget(int id) async => forgotten.add(id);
}

// ------------------------------------------------------------------ AI

/// Spoken reminders off (normal notification sound).
class SilentReminderVoice implements ReminderVoice {
  @override
  Future<String?> record(int id, String text) async => null;
  @override
  Future<void> remove(int id) async {}
}

/// In-memory key store (the real one uses the Android Keystore).
class MemoryKeyStore implements KeyStore {
  final data = <String, String>{};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// An AI service with no API keys: any model call fails without network.
AiService keylessAi() => AiService(
      settings: ValueNotifier(const AiSettings()),
      keys: AiKeys(store: MemoryKeyStore()),
    );
