// Phase 7: lifecycle/resource handling and per-platform speech metadata.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raphael/app/resource_manager.dart';
import 'package:raphael/features/chat/chat_controller.dart';
import 'package:raphael/features/chat/data/chat_database.dart';
import 'package:raphael/features/chat/data/chat_repository.dart';
import 'package:raphael/features/quick/floating_bubble.dart';
import 'package:raphael/features/voice/speech/speech_catalog.dart';
import 'package:raphael/features/voice/voice_controller.dart';
import 'package:raphael/features/voice/voice_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('web speech files', () {
    test('every pack lists a web file for each model role', () {
      for (final p in SpeechCatalog.all) {
        expect(p.web.keys.toSet(), p.files.keys.toSet(), reason: p.id);
        for (final f in p.web.values) {
          expect(f.bytes, greaterThan(0), reason: f.url);
          if (f.bytes > 1 << 20) {
            expect(f.sha256, hasLength(64), reason: 'large files are verified');
          }
          expect(
            f.url.startsWith('https://huggingface.co/') || f.url.startsWith('speech/'),
            isTrue,
            reason: 'CORS-enabled mirror or bundled: ${f.url}',
          );
        }
      }
    });

    test('bundled web files exist with the declared size and hash', () {
      for (final p in SpeechCatalog.all) {
        for (final f in p.web.values.where((f) => f.url.startsWith('speech/'))) {
          final file = File('web/${f.url}');
          expect(file.existsSync(), isTrue, reason: file.path);
          final bytes = file.readAsBytesSync();
          expect(bytes.length, f.bytes);
          expect(sha256.convert(bytes).toString(), f.sha256);
        }
      }
    });

    test('a voice and its lexicon give the engine every TTS role', () {
      final roles = {
        ...SpeechCatalog.voices.first.web.keys,
        ...SpeechCatalog.lexiconEn.web.keys,
      };
      expect(roles, containsAll(['model', 'tokens', 'lexicon']));
    });
  });

  group('lifecycle', () {
    late ChatController chat;
    late FakeSpeechEngine engine;
    late FakeRecognizer rec;
    late VoiceController voice;
    late ResourceManager resources;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final vs = await VoiceSettingsController.load();
      chat = ChatController(
        FakeResponder(reply: 'Fine.'),
        DriftChatRepository(ChatDatabase(NativeDatabase.memory())),
      );
      await chat.init();
      engine = FakeSpeechEngine();
      rec = FakeRecognizer();
      voice = VoiceController(
        engine: engine,
        packs: FakeSpeechPackStore(),
        recognizer: rec,
        output: FakeAudioOutput(),
        settings: vs,
        chat: chat,
      );
      resources = ResourceManager(voice: voice)..start();
    });

    tearDown(() {
      resources.dispose();
      voice.dispose();
      chat.dispose();
    });

    test('going to the background releases the microphone', () async {
      await voice.enter();
      await voice.startListening();
      expect(rec.isListening, isTrue);
      resources.didChangeAppLifecycleState(AppLifecycleState.hidden);
      resources.didChangeAppLifecycleState(AppLifecycleState.paused);
      await Future<void>.delayed(Duration.zero);
      expect(rec.isListening, isFalse);
      expect(voice.phase, VoicePhase.idle);
      resources.didChangeAppLifecycleState(AppLifecycleState.resumed);
    });

    test('the voice model is freed under memory pressure only when voice mode is closed', () async {
      await voice.enter();
      expect(engine.hasVoice, isTrue);
      expect(await voice.releaseModels(), isFalse, reason: 'voice mode open');

      await voice.leave();
      resources.didHaveMemoryPressure();
      await Future<void>.delayed(Duration.zero);
      expect(engine.disposals, 1);
      expect(engine.hasVoice, isFalse);

      await voice.enter(); // reloads on demand
      expect(engine.hasVoice, isTrue);
      expect(voice.phase, VoicePhase.idle);
    });
  });

  group('floating bubble', () {
    late FakeBubbleNative native;
    late FloatingBubble bubble;
    const channel = MethodChannel('raphael/bubble-test');

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      native = FakeBubbleNative(channel);
      bubble = FloatingBubble(
        channel: channel,
        supported: true,
        frames: () async => {'dir': '/frames', 'idle': 75, 'listening': 39, 'fps': 15},
      );
      await bubble.init();
    });

    tearDown(() => bubble.dispose());

    test('off by default; enabling without permission asks for it', () async {
      expect(bubble.enabled.value, isFalse);
      expect(await bubble.setEnabled(true), isFalse);
      expect(native.calls, contains('requestPermission'));
      expect(bubble.enabled.value, isFalse);

      // The user grants it in system settings and returns.
      native.canDraw = true;
      bubble.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(bubble.enabled.value, isTrue);
      expect(native.calls.last, 'hide', reason: 'hidden while RAPHAEL is visible');
      expect((await SharedPreferences.getInstance()).getBool('bubble.enabled'), isTrue);
    });

    test('shown in the background, hidden in front, stopped when off', () async {
      native.canDraw = true;
      expect(await bubble.setEnabled(true), isTrue);
      bubble.didChangeAppLifecycleState(AppLifecycleState.paused);
      await Future<void>.delayed(Duration.zero);
      expect(native.calls.last, 'show');
      bubble.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(native.calls.last, 'hide');
      await bubble.setEnabled(false);
      expect(native.calls.last, 'stop');
      bubble.didChangeAppLifecycleState(AppLifecycleState.paused);
      await Future<void>.delayed(Duration.zero);
      expect(native.calls.last, 'stop', reason: 'no orb when disabled');
    });

    test('wandering is on by default and sent with show', () async {
      native.canDraw = true;
      await bubble.setEnabled(true);
      expect(bubble.wander.value, isTrue);
      await Future<void>.delayed(Duration.zero); // frames ready
      bubble.didChangeAppLifecycleState(AppLifecycleState.paused);
      await Future<void>.delayed(Duration.zero);
      expect(native.calls.last, 'show');
      expect(native.lastArgs, {'wander': true, 'dir': '/frames', 'idle': 75, 'listening': 39, 'fps': 15});
      await bubble.setWander(false);
      bubble.didChangeAppLifecycleState(AppLifecycleState.paused);
      await Future<void>.delayed(Duration.zero);
      expect(native.lastArgs?['wander'], isFalse);
      expect((await SharedPreferences.getInstance()).getBool('bubble.wander'), isFalse);
    });

    test('a revoked permission turns the setting off', () async {
      native.canDraw = true;
      await bubble.setEnabled(true);
      native.canDraw = false;
      bubble.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(bubble.enabled.value, isFalse);
    });

    test('a tap on the orb requests voice mode', () async {
      final got = bubble.openVoiceRequests.first;
      await native.tapOrb();
      await got.timeout(const Duration(seconds: 1));
    });
  });
}


/// Fake native side of the 'raphael/bubble' channel.
class FakeBubbleNative {
  FakeBubbleNative(this.channel) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.arguments is Map) lastArgs = call.arguments as Map;
      return switch (call.method) {
        'canDraw' => canDraw,
        'takePendingOpenVoice' => pending,
        'show' || 'hide' => canDraw,
        _ => null,
      };
    });
  }

  final MethodChannel channel;
  final calls = <String>[];
  Map<dynamic, dynamic>? lastArgs;
  bool canDraw = false;
  bool pending = false;

  /// Simulates a tap on the orb while RAPHAEL is running.
  Future<void> tapOrb() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('openVoice')),
        (_) {},
      );
}
