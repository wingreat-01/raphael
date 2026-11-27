// The phone's voice: Tagalog detection, WAV reading, and which voice speaks.
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raphael/features/chat/chat_controller.dart';
import 'package:raphael/features/chat/data/chat_database.dart';
import 'package:raphael/features/chat/data/chat_repository.dart';
import 'package:raphael/features/voice/audio/audio_utils.dart';
import 'package:raphael/features/voice/speech/phone_voice.dart';
import 'package:raphael/features/voice/speech/speech_catalog.dart';
import 'package:raphael/features/voice/speech/speech_engine.dart';
import 'package:raphael/features/voice/voice_controller.dart';
import 'package:raphael/features/voice/voice_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

class FakePhoneVoice implements PhoneVoice {
  bool filipino = true;
  final spoken = <(String, SpeechLang)>[];

  @override
  bool get isSupported => true;
  @override
  Future<bool> hasLanguage(SpeechLang lang) async => lang == SpeechLang.english || filipino;
  @override
  Future<SpeechAudio?> synthesize(String text, SpeechLang lang, {double speed = 1.0}) async {
    spoken.add((text, lang));
    return SpeechAudio(Float32List.fromList(List.filled(2400, 0.2)), 24000);
  }

  @override
  Future<void> openSettings() async {}
}

void main() {
  group('Tagalog detection', () {
    test('Tagalog and Taglish are recognised', () {
      for (final t in [
        'Magandang gabi po, Master.',
        'Kumain ka na ba?',
        'Ang meeting mo ay bukas ng umaga.',
        'Sige po, ise-set ko ang reminder para sa iyo.',
        'Salamat po!',
      ]) {
        expect(detectLanguage(t), SpeechLang.filipino, reason: t);
      }
    });

    test('English stays English', () {
      for (final t in [
        'Good evening, Master.',
        'The sky appears blue due to Rayleigh scattering.',
        'Your meeting at Ana is at 3 PM.',
        'Set a reminder at 8 am.',
      ]) {
        expect(detectLanguage(t), SpeechLang.english, reason: t);
      }
    });
  });

  test('reads the phone voice WAV files', () {
    final samples = Float32List.fromList([0, 0.5, -0.5, 0.25]);
    final wav = encodeWav(samples, 24000);
    final audio = parseWav(wav)!;
    expect(audio.sampleRate, 24000);
    expect(audio.samples.length, 4);
    expect(audio.samples[1], closeTo(0.5, 0.001));
    expect(parseWav(Uint8List.fromList([1, 2, 3])), isNull);
  });

  group('which voice speaks', () {
    late ChatController chat;
    late FakeSpeechEngine piper;
    late FakePhoneVoice phone;
    late VoiceSettingsController settings;
    late VoiceController voice;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = await VoiceSettingsController.load();
      chat = ChatController(FakeResponder(), DriftChatRepository(ChatDatabase(NativeDatabase.memory())));
      await chat.init();
      piper = FakeSpeechEngine();
      phone = FakePhoneVoice();
      voice = VoiceController(
        engine: piper,
        packs: FakeSpeechPackStore(),
        recognizer: FakeRecognizer(),
        output: FakeAudioOutput(),
        settings: settings,
        chat: chat,
        phoneVoice: phone,
      );
      await voice.enter();
    });

    tearDown(() {
      voice.dispose();
      chat.dispose();
    });

    test('Tagalog goes to the Filipino voice, English to Jenny', () async {
      await voice.preview('Magandang gabi po, Master. Handa na po ako.');
      await voice.preview('Good evening, Master.');
      expect(phone.spoken.single.$2, SpeechLang.filipino);
      expect(piper.synthesized, ['Good evening, Master.']);
    });

    test('without the Filipino voice installed, Jenny reads Tagalog', () async {
      phone.filipino = false;
      await voice.preview('Magandang gabi po, Master.');
      expect(phone.spoken, isEmpty);
      expect(piper.synthesized, hasLength(1));
    });

    test('the switch turns the Filipino voice off', () async {
      await settings.update(settings.value.copyWith(filipinoVoice: false));
      await voice.preview('Magandang gabi po, Master.');
      expect(phone.spoken, isEmpty);
    });

    test('"Phone voice" speaks everything and needs no download', () async {
      await settings.update(settings.value.copyWith(voiceId: SpeechCatalog.phoneVoiceId));
      await voice.prepare();
      expect(voice.phase, VoicePhase.idle);
      await voice.preview('Good evening, Master.');
      expect(phone.spoken.single, ('Good evening, Master.', SpeechLang.english));
      expect(piper.synthesized, isEmpty);
    });

    test('spoken reminders in Tagalog use the Filipino voice', () async {
      final audio = await voice.renderSpeech('Master, it is time to uminom ng tubig.');
      expect(audio, isNotNull);
      expect(phone.spoken.single.$2, SpeechLang.filipino);
    });
  });
}
