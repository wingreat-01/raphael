// Hold-to-talk on the floating bubble: listen, answer and speak without
// opening RAPHAEL's screen.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raphael/features/chat/chat_controller.dart';
import 'package:raphael/features/chat/data/chat_database.dart';
import 'package:raphael/features/chat/data/chat_repository.dart';
import 'package:raphael/features/quick/bubble_voice.dart';
import 'package:raphael/features/quick/floating_bubble.dart';
import 'package:raphael/features/voice/voice_controller.dart';
import 'package:raphael/features/voice/voice_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  const channel = MethodChannel('raphael/bubble-voice-test');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late ChatController chat;
  late FakeResponder responder;
  late FakeRecognizer rec;
  late FakeAudioOutput out;
  late VoiceController voice;
  late FloatingBubble bubble;
  late BubbleVoice ptt;
  late List<(String, String)> states;

  Future<void> until(bool Function() cond, {int maxMs = 4000}) async {
    for (var t = 0; t < maxMs && !cond(); t += 20) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<void> native(String method) async {
    messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method)),
      (_) {},
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    states = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'bubbleState') {
        final a = call.arguments as Map;
        states.add((a['phase'] as String, a['text'] as String));
      }
      return null;
    });
    final settings = await VoiceSettingsController.load();
    responder = FakeResponder(reply: 'It is sunny in Cebu today.', thinkDelay: const Duration(milliseconds: 50));
    chat = ChatController(responder, DriftChatRepository(ChatDatabase(NativeDatabase.memory())));
    await chat.init();
    rec = FakeRecognizer(transcript: 'What is the weather in Cebu');
    out = FakeAudioOutput();
    voice = VoiceController(
      engine: FakeSpeechEngine(),
      packs: FakeSpeechPackStore(),
      recognizer: rec,
      output: out,
      settings: settings,
      chat: chat,
      reviewDelay: const Duration(seconds: 30), // must not wait for review
    );
    bubble = FloatingBubble(channel: channel, supported: true, frames: () async => null);
    await bubble.init();
    ptt = BubbleVoice(bubble: bubble, voice: voice, linger: const Duration(milliseconds: 10))..start();
  });

  tearDown(() {
    ptt.dispose();
    bubble.dispose();
    voice.dispose();
    chat.dispose();
  });

  test('hold: listens; let go: answers out loud; RAPHAEL stays closed', () async {
    await native('press');
    await until(() => rec.isListening);
    expect(states.last.$1, 'listening');
    rec.hear();
    await native('release');
    await until(() => !ptt.busy);

    expect(chat.active.messages.first.text, 'What is the weather in Cebu');
    expect(chat.active.messages.last.text, contains('sunny'));
    expect(out.played, greaterThan(0), reason: 'the reply was spoken');
    final phases = states.map((s) => s.$1).toList();
    expect(phases, containsAllInOrder(['listening', 'thinking', 'speaking', 'done']));
    expect(states.last.$2, contains('sunny'), reason: 'the caption shows the answer');
    expect(voice.isActive, isFalse, reason: 'the voice loop is closed again');
    expect(rec.isListening, isFalse, reason: 'no listening again after the reply');
  });

  test('silence ends the turn with a message, nothing is sent', () async {
    // An older reply in the chat must not be shown as this turn's answer.
    chat.send('Set an alarm');
    await until(() => !chat.isBusy);
    final before = chat.active.messages.length;
    states.clear();
    await native('press');
    await until(() => rec.isListening);
    rec.silence();
    await until(() => !ptt.busy);
    expect(chat.active.messages, hasLength(before));
    expect(states.last.$1, 'done');
    expect(states.last.$2, isNot(contains('sunny')));
    expect(states.last.$2, contains("didn't catch"));
  });

  test('captions keep numbers as digits and drop markdown', () {
    expect(BubbleVoice.plainCaption('**Alarm** set for 1:50 PM. See [Clock](https://x).'),
        'Alarm set for 1:50 PM. See Clock.');
  });

  test('voice mode already open in the app: just bring it forward', () async {
    await voice.enter();
    await native('press');
    expect(states.single.$1, 'open');
    expect(rec.isListening, isFalse);
  });
}
