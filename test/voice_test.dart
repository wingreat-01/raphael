import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raphael/features/chat/chat_controller.dart';
import 'package:raphael/features/chat/data/chat_database.dart';
import 'package:raphael/features/chat/data/chat_repository.dart';
import 'package:raphael/features/voice/audio/audio_utils.dart';
import 'package:raphael/features/voice/speech/speech_catalog.dart';
import 'package:raphael/features/voice/voice_controller.dart';
import 'package:raphael/features/voice/voice_settings.dart';
import 'package:raphael/features/voice/voice_text.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('speakableText', () {
    test('strips markdown and keeps the words', () {
      expect(
        speakableText('## Plan\n- **First**, open `app`.\n- See [docs](http://x).'),
        'Plan\nFirst, open app.\nSee docs.',
      );
    });
    test('omits code blocks and spells numbers', () {
      expect(
        speakableText('Run:\n```\nrm -rf /\n```\nDone in 3.5 s, 40% of 1,200.'),
        'Run: (code omitted) Done in three point five s, '
        'forty percent of one thousand two hundred.',
      );
    });
    test('numbers to words', () {
      expect(numberToWords(0), 'zero');
      expect(numberToWords(17), 'seventeen');
      expect(numberToWords(2026), 'two thousand twenty six');
      expect(numberToWords(1000001), 'one million one');
    });
  });

  group('takeSentences', () {
    test('emits finished sentences as text streams in', () {
      var text = 'Good evening, Master. I am read';
      var (s, i) = takeSentences(text, 0);
      expect(s, ['Good evening, Master.']);
      text += 'y to help you today. Shall we';
      (s, i) = takeSentences(text, i);
      expect(s, ['I am ready to help you today.']);
      (s, i) = takeSentences(text, i, flush: true);
      expect(s, ['Shall we']);
      expect(i, text.length);
    });
    test('never cuts an unfinished code block', () {
      const open = 'Here is code:\n```\nline one.\nline two. ';
      final (s, i) = takeSentences(open, 0);
      expect(s, ['Here is code:']);
      expect(open.substring(i), startsWith('```'));
      final closed = '$open\n```\nThat is all.\n';
      final (s2, _) = takeSentences(closed, i);
      // The whole block is one piece (spoken as "code omitted"), then the
      // following sentence.
      expect(s2, hasLength(2));
      expect(s2.first, allOf(startsWith('```'), contains('line two'), endsWith('```')));
      expect(s2.last, 'That is all.');
    });
  });

  group('audio utils', () {
    test('pcm16 conversion and wav header', () {
      final pcm = Uint8List.fromList([0x00, 0x40, 0x00, 0xC0]); // 16384, -16384
      final f = pcm16ToFloat(pcm);
      expect(f[0], closeTo(0.5, 1e-4));
      expect(f[1], closeTo(-0.5, 1e-4));
      final wav = encodeWav(f, 16000);
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(wav.length, 44 + 4);
    });
    test('resample changes length by the pitch factor', () {
      final x = Float32List.fromList(List.generate(1000, (i) => i / 1000));
      expect(resample(x, 1.1).length, 909);
      expect(resample(x, 1.0), same(x));
    });
    test('envelope tracks loudness', () {
      final x = Float32List(1600)..fillRange(800, 1600, 0.3);
      final e = loudnessEnvelope(x, 16000, frameMs: 50);
      expect(e[0], 0);
      expect(e.last, greaterThan(0.5));
    });
  });

  group('VoiceController', () {
    late ChatController chat;
    late FakeResponder responder;
    late FakeSpeechEngine engine;
    late FakeSpeechPackStore packs;
    late FakeRecognizer rec;
    late FakeAudioOutput out;
    late VoiceSettingsController settings;
    late VoiceController voice;

    Future<void> pump([int ms = 20]) => Future<void>.delayed(Duration(milliseconds: ms));
    Future<void> until(bool Function() cond, {int maxMs = 4000}) async {
      for (var t = 0; t < maxMs && !cond(); t += 20) {
        await pump();
      }
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = await VoiceSettingsController.load();
      responder = FakeResponder(
        reply: 'Good evening, Master. It is **three** o clock. Anything else?',
        thinkDelay: const Duration(milliseconds: 50),
      );
      chat = ChatController(responder, DriftChatRepository(ChatDatabase(NativeDatabase.memory())));
      await chat.init();
      engine = FakeSpeechEngine();
      packs = FakeSpeechPackStore();
      rec = FakeRecognizer();
      out = FakeAudioOutput();
      voice = VoiceController(
        engine: engine,
        packs: packs,
        recognizer: rec,
        output: out,
        settings: settings,
        chat: chat,
        reviewDelay: const Duration(milliseconds: 100),
      );
    });

    tearDown(() {
      voice.dispose();
      chat.dispose();
    });

    test('asks for a voice download, then loads it', () async {
      packs.installed.remove(SpeechCatalog.lexiconEn.id);
      await voice.enter();
      expect(voice.phase, VoicePhase.setupNeeded);
      expect(voice.missingPacks.map((p) => p.id), [SpeechCatalog.lexiconEn.id]);

      packs.installed.add(SpeechCatalog.lexiconEn.id);
      await voice.prepare();
      expect(voice.phase, VoicePhase.idle);
      expect(engine.voicePaths!.keys, containsAll(['model', 'tokens', 'lexicon']));
    });

    test('without spoken replies no voice download is needed', () async {
      packs.installed.clear();
      await settings.update(settings.value.copyWith(speakReplies: false));
      await voice.enter();
      expect(voice.phase, VoicePhase.idle);
    });

    test('full turn: listen, review, auto-send, speak reply by sentence', () async {
      await settings.update(settings.value.copyWith(language: 'fil_PH'));
      await voice.enter();

      await voice.startListening();
      expect(voice.phase, VoicePhase.listening);
      expect(rec.lastLocale, 'fil_PH');
      rec.hear();
      await pump();
      expect(voice.level, greaterThan(0), reason: 'mic level drives avatar');
      expect(voice.partialText, 'What', reason: 'live words while listening');
      await voice.stopListening();
      await pump();
      expect(voice.phase, VoicePhase.review);
      expect(voice.transcript, 'What time is it');
      expect(voice.autoSendAt, isNotNull);

      await until(() => voice.phase == VoicePhase.idle && !chat.isBusy);
      expect(chat.active.messages.first.text, 'What time is it');
      expect(engine.synthesized, [
        'Good evening, Master.',
        'It is three o clock.',
        'Anything else?',
      ]);
      expect(out.played, 3);
      expect(voice.canRepeat, isTrue);

      await voice.repeatLast();
      expect(out.played, 6);
    });

    test('pitch and speed: synthesis speed compensates the pitch shift', () async {
      await settings.update(settings.value.copyWith(speed: 1.2, pitch: 1.1));
      await voice.enter();
      await voice.preview('Hello there, Master.');
      expect(engine.synthSpeeds.single, closeTo(1.2 / 1.1, 1e-9));
    });

    test('hands-free: silence ends the turn and listening resumes after reply', () async {
      await settings.update(settings.value.copyWith(handsFree: true));
      await voice.enter();
      await voice.startListening();
      rec.hear();
      rec.pause(); // the recognizer ends the utterance on silence
      await until(() => voice.phase == VoicePhase.review);
      expect(voice.phase, VoicePhase.review);
      await until(() => voice.phase == VoicePhase.listening && !chat.isBusy);
      expect(voice.phase, VoicePhase.listening, reason: 'listens again');
      expect(out.played, greaterThan(0));

      // Nobody speaks: listening pauses instead of looping forever.
      rec.silence();
      await pump();
      expect(voice.phase, VoicePhase.idle);
      expect(voice.message, contains('paused'));
    });

    test('interrupt stops speech; text reply still completes', () async {
      responder.reply = List.filled(8, 'This is a long sentence to speak.').join(' ');
      await voice.enter();
      await voice.startListening();
      rec.hear();
      await voice.stopListening();
      await pump();
      voice.send();
      await until(() => voice.phase == VoicePhase.speaking);
      await voice.interrupt();
      expect(voice.phase, VoicePhase.idle);
      final playedAtStop = out.played;
      await until(() => !chat.isBusy);
      await pump(200);
      expect(out.played, playedAtStop, reason: 'nothing more is spoken');
      expect(chat.active.messages.last.text, contains('long sentence'));
    });

    test('recognizer problems and silence are reported', () async {
      rec.problem = 'Microphone permission was denied. Allow it in system settings.';
      await voice.enter();
      expect(voice.phase, VoicePhase.error);
      expect(voice.message, contains('permission'));

      rec.problem = null;
      await voice.startListening(); // retries setup first
      expect(voice.phase, VoicePhase.listening);
      rec.silence();
      await pump();
      expect(voice.phase, VoicePhase.idle);
      expect(voice.message, contains("didn't catch"));
    });

    test('going to the background stops listening', () async {
      await voice.enter();
      await voice.startListening();
      expect(rec.isListening, isTrue);
      await voice.suspend();
      expect(rec.isListening, isFalse);
      expect(voice.phase, VoicePhase.idle);
    });

    test('discard keeps the transcript from being sent', () async {
      await settings.update(settings.value.copyWith(autoSend: false));
      await voice.enter();
      await voice.startListening();
      rec.hear();
      await voice.stopListening();
      await pump();
      expect(voice.autoSendAt, isNull);
      voice.discardTranscript();
      await pump(200);
      expect(chat.active.messages, isEmpty);
    });
  });
}
