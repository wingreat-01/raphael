import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raphael/app/app.dart';
import 'package:raphael/core/permission_rationale.dart';
import 'package:raphael/features/onboarding/onboarding_screen.dart';
import 'package:raphael/features/ai/ai_settings.dart';
import 'package:raphael/features/avatar/rafael_avatar.dart';
import 'package:raphael/features/chat/data/chat_database.dart';
import 'package:raphael/features/memory/memory_extractor.dart';
import 'package:raphael/features/memory/memory_models.dart';
import 'package:raphael/features/tools/core/tool_planner.dart';
import 'package:raphael/features/quick/floating_bubble.dart';
import 'package:raphael/features/settings/ai_services_screen.dart';
import 'package:raphael/features/ai/online/ai_keys.dart';
import 'package:raphael/features/ai/online/ai_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:raphael/features/voice/voice_controller.dart';
import 'package:raphael/features/voice/voice_mode_screen.dart';
import 'package:raphael/features/voice/voice_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'platform_test.dart' show FakeBubbleNative;
import 'support/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // Voice fakes of the most recent pumpApp call.
  late FakeSpeechEngine speech;
  late FakeRecognizer mic;
  late AiKeys keys;
  late FakeAudioOutput speaker;
  late FakeMemoryLearner learner;
  late FakeToolPlanner toolPlanner;
  late FakeReminderNotifier reminders;

  // The avatar animates forever, so use pump(duration), never pumpAndSettle.
  Future<FakeResponder> pumpApp(
    WidgetTester tester,
    Size size, {
    bool ready = true,
    Set<String>? speechInstalled,
    FloatingBubble? bubble,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final responder = FakeResponder(ready: ready);
    final settings = await AiSettingsController.load();
    final voiceSettings = await VoiceSettingsController.load();
    speech = FakeSpeechEngine();
    mic = FakeRecognizer(transcript: 'Hello RAPHAEL');
    keys = AiKeys(store: MemoryKeyStore());
    // Any AI call answers "OK" (only the key test in AI services calls it).
    final ai = AiService(
      settings: settings,
      keys: keys,
      httpClient: () => MockClient((req) async => req.method == 'GET'
          ? http.Response('{"models":[{"name":"models/gemini-test-flash","supportedGenerationMethods":["generateContent"]}],"data":[{"id":"llama-3.3-70b-versatile"}]}', 200)
          : http.Response(
            'data: {"choices":[{"delta":{"content":"OK"}}]}\n\ndata: [DONE]\n',
            200,
          )),
    );
    speaker = FakeAudioOutput();
    learner = FakeMemoryLearner();
    toolPlanner = FakeToolPlanner();
    reminders = FakeReminderNotifier();
    await tester.pumpWidget(RaphaelApp(
      settings: settings,
      voiceSettings: voiceSettings,
      voiceFactory: (chat) => VoiceController(
        engine: speech,
        packs: FakeSpeechPackStore(installed: speechInstalled),
        recognizer: mic,
        output: speaker,
        settings: voiceSettings,
        chat: chat,
      ),
      keys: keys,
      ai: ai,
      responder: responder,
      database: ChatDatabase(NativeDatabase.memory()),
      memoryLearner: learner,
      toolPlanner: toolPlanner,
      reminderNotifier: reminders,
      reminderVoice: SilentReminderVoice(),
      bubble: bubble,
    ));
    await tester.pump(const Duration(milliseconds: 600));
    return responder;
  }

  testWidgets('dashboard renders on phone layout', (tester) async {
    await pumpApp(tester, const Size(400, 860));
    expect(find.text('RAPHAEL'), findsWidgets);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('STANDING BY'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop layout shows rail and history sidebar', (tester) async {
    await pumpApp(tester, const Size(1400, 900));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.text('CONVERSATIONS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('first-time setup: welcome, guided free key, ready', (tester) async {
    await pumpApp(tester, const Size(400, 900), ready: false);
    var done = false;
    PermissionRationale.navigatorKey.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => OnboardingScreen(onDone: () => done = true),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Hi, I\'m RAPHAEL'), findsOneWidget);

    await tester.tap(find.text('Get started'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Connect a free AI'), findsOneWidget);
    expect(find.text('Open Groq'), findsOneWidget, reason: 'opens console.groq.com/keys');
    expect(find.textContaining('Create API Key'), findsOneWidget);

    final field = find.byType(TextField).first;
    await tester.enterText(field, 'wrong-key');
    await tester.pump();
    expect(find.textContaining('Groq keys start with gsk_'), findsOneWidget);
    await tester.enterText(field, 'gsk_test123');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Connect').first);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Connected. Groq answered.'), findsOneWidget);
    expect(keys.keyFor(AiProviderId.groq), 'gsk_test123');

    final vertical = find.descendant(
      of: find.byType(OnboardingScreen),
      matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down),
    );
    await tester.scrollUntilVisible(find.text('Continue'), 200, scrollable: vertical.first);
    await tester.tap(find.text('Continue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('You\'re ready'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Start'), 200, scrollable: vertical.last);
    await tester.tap(find.text('Start'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    expect(done, isTrue);
    expect(await OnboardingScreen.isDone(), isTrue);
  });

  testWidgets('no API key: banner shown, input disabled, key can be added',
      (tester) async {
    await pumpApp(tester, const Size(400, 860), ready: false);
    expect(find.textContaining('API key to start chatting'), findsWidgets);
    expect(find.text('Connect a free AI (Groq, Gemini or OpenRouter) to start chatting.'), findsOneWidget);

    await tester.tap(find.text('Set up'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(AiServicesScreen), findsOneWidget);
    expect(find.text('1. GROQ'), findsOneWidget, reason: 'Groq is asked first');
    expect(find.text('2. OPENROUTER'), findsOneWidget);
    expect(find.text('3. GEMINI'), findsOneWidget);

    // Gemini's "Add key" is the first one below its heading (the list is
    // built lazily, so positions in the tree are not fixed).
    await tester.ensureVisible(find.text('3. GEMINI'));
    await tester.pump();
    final headingY = tester.getTopLeft(find.text('3. GEMINI')).dy;
    final below = find.text('Add key').evaluate().toList()
      ..retainWhere((e) => tester.getTopLeft(find.byWidget(e.widget)).dy > headingY)
      ..sort((a, b) => tester
          .getTopLeft(find.byWidget(a.widget))
          .dy
          .compareTo(tester.getTopLeft(find.byWidget(b.widget)).dy));
    final geminiAdd = find.byWidget(below.first.widget);
    await tester.ensureVisible(geminiAdd);
    await tester.pump();
    await tester.tap(geminiAdd);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField).last, 'test-gemini-key-123');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(keys.keyFor(AiProviderId.gemini), 'test-gemini-key-123');
    expect(find.textContaining('Key test••••-123'), findsOneWidget, reason: 'key is masked');
    expect(find.textContaining('Connected'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sending streams a reply and drives avatar states',
      (tester) async {
    final responder = await pumpApp(tester, const Size(400, 860));
    await tester.enterText(find.byType(TextField), 'Hello');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Hello', skipOffstage: false), findsOneWidget);
    expect(find.text('ANALYZING'), findsWidgets);
    expect(find.byTooltip('Stop'), findsOneWidget);

    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Test reply.'), findsOneWidget);
    expect(find.text('STANDING BY'), findsWidgets);
    expect(responder.lastHistory!.single.text, 'Hello');
  });

  testWidgets('stop cancels an in-progress reply', (tester) async {
    final responder = await pumpApp(tester, const Size(400, 860));
    await tester.enterText(find.byType(TextField), 'Hi');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byTooltip('Stop'));
    await tester.pump();
    expect(responder.cancelled, isTrue);
    expect(find.byTooltip('Send'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });


  testWidgets('avatar paints every state without errors', (tester) async {
    for (final s in AvatarState.values) {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(child: RafaelAvatar(state: s, size: 300)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 800));
      expect(tester.takeException(), isNull, reason: s.name);
    }
  });

  Future<void> sendAndFinish(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField).last, text);
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('typing indicator, markdown reply, timestamp, copy',
      (tester) async {
    final responder = await pumpApp(tester, const Size(400, 860));
    responder
      ..reply = 'Use **bold** text.'
      ..thinkDelay = const Duration(seconds: 2);
    await tester.enterText(find.byType(TextField), 'Format?');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Analyzing'), findsOneWidget);

    for (var i = 0; i < 70; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Analyzing'), findsNothing);
    // Markdown: "**bold**" renders as styled text, not literal asterisks.
    expect(find.textContaining('**bold**', findRichText: true), findsNothing);
    expect(find.textContaining('bold', findRichText: true), findsWidgets);
    expect(find.textContaining('Fake model', findRichText: true), findsOneWidget);

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.tap(find.byTooltip('Copy'));
    await tester.pump();
    expect(copied, 'Use **bold** text.');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('regenerate replaces the last reply', (tester) async {
    final responder = await pumpApp(tester, const Size(400, 860));
    responder.reply = 'Old answer.';
    await sendAndFinish(tester, 'Question');
    expect(find.textContaining('Old answer.', findRichText: true), findsOneWidget);

    responder.reply = 'New answer.';
    await tester.tap(find.byTooltip('Regenerate'));
    await tester.pump();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.textContaining('Old answer.', findRichText: true), findsNothing);
    expect(find.textContaining('New answer.', findRichText: true), findsOneWidget);
  });

  testWidgets('history sidebar: search and rename', (tester) async {
    final responder = await pumpApp(tester, const Size(1400, 900));
    responder.reply = 'Bread needs flour.';
    await sendAndFinish(tester, 'How to bake bread');
    await tester.tap(find.text('New conversation'));
    await tester.pump();
    responder.reply = 'Kyoto in spring.';
    await sendAndFinish(tester, 'Trip to Japan');

    // Search matches message text in the older conversation.
    await tester.enterText(find.widgetWithText(TextField, 'Search conversations'), 'flour');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('flour'), findsWidgets);
    expect(find.text('How to bake bread'), findsOneWidget); // only the hit
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();

    // Rename via the options menu.
    await tester.tap(find.byTooltip('Conversation options').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Rename'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(
      find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)),
      'Japan plans',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Japan plans'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('voice mode: listen, review recognized text, send, speak reply',
      (tester) async {
    final responder = await pumpApp(tester, const Size(400, 860));
    responder.reply = 'Good evening, Master. All is well.';
    await tester.tap(find.byTooltip('Voice mode'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(VoiceModeScreen), findsOneWidget);
    expect(find.text('STANDING BY'), findsWidgets);

    await tester.tap(find.bySemanticsLabel('Start listening'));
    await tester.pump();
    expect(find.text('LISTENING'), findsWidgets);
    mic.hear();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.bySemanticsLabel('Stop listening'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('YOU SAID'), findsOneWidget);
    expect(find.text('"Hello RAPHAEL"'), findsOneWidget);

    await tester.tap(find.text('Send'));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(speech.synthesized, ['Good evening, Master.', 'All is well.']);
    expect(speaker.played, 2);
    expect(find.text('STANDING BY'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Close voice mode'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('All is well', findRichText: true), findsOneWidget,
        reason: 'the spoken exchange is also in the chat');
  });

  testWidgets('voice mode asks to download missing speech models',
      (tester) async {
    await pumpApp(tester, const Size(400, 860), speechInstalled: {});
    await tester.tap(find.byTooltip('Voice mode'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('Set up voice'), findsOneWidget);
    expect(find.text('VOICE SETUP NEEDED'), findsOneWidget);
  });

  testWidgets('chat: learned memory is announced and can be undone',
      (tester) async {
    final responder = await pumpApp(tester, const Size(400, 860));
    responder.reply = 'Noted.';
    learner.next = const [
      MemoryCandidate(MemoryKind.personal, 'The user is a nurse.'),
    ];
    await tester.enterText(find.byType(TextField), 'I am a nurse.');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(learner.calls, ['I am a nurse.']);
    expect(find.text('Remembered: The user is a nurse.'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pump(const Duration(milliseconds: 300));
    // Memory tab shows nothing after the undo.
    await tester.tap(find.text('Memory'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('0 memories · stored only on this device'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('floating bubble tap opens voice mode, listening', (tester) async {
    const channel = MethodChannel('raphael/bubble-widget');
    final native = FakeBubbleNative(channel);
    await pumpApp(tester, const Size(400, 860),
        bubble: FloatingBubble(channel: channel, supported: true));
    await tester.tap(find.text('Settings').last);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.scrollUntilVisible(find.text('Floating bubble'), 300,
        scrollable: find.byType(Scrollable).last);
    expect(find.text('Floating bubble'), findsOneWidget);

    await tester.runAsync(native.tapOrb);
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(VoiceModeScreen), findsOneWidget);
    expect(mic.isListening, isTrue, reason: 'starts listening on its own');
    expect(tester.takeException(), isNull);
  });

  testWidgets('memory screen: add, edit, delete, clear all', (tester) async {
    await pumpApp(tester, const Size(1400, 900));
    await tester.tap(find.text('Memory'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('Nothing remembered yet'), findsOneWidget);

    Future<void> saveDialog(String text) async {
      await tester.enterText(
        find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)),
        text,
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    // Add.
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await saveDialog('The user prefers metric units.');
    expect(find.text('The user prefers metric units.'), findsOneWidget);
    expect(find.text('1 memories · stored only on this device'), findsOneWidget);

    // Adding the same thing again is recognised as a duplicate.
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await saveDialog('the user prefers metric units');
    expect(find.text('RAPHAEL already remembers this.'), findsOneWidget);
    expect(find.text('1 memories · stored only on this device'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));

    // Edit.
    await tester.tap(find.text('The user prefers metric units.'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await saveDialog('The user prefers metric units and 24-hour time.');
    expect(find.text('The user prefers metric units and 24-hour time.'), findsOneWidget);

    // Clear all (with confirmation).
    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Clear all memory'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.widgetWithText(FilledButton, 'Clear all'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Nothing remembered yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tool card: reminder waits for Confirm, then is really set',
      (tester) async {
    SharedPreferences.setMockInitialValues({'ai.askBeforeActing': true});
    await pumpApp(tester, const Size(400, 860));
    toolPlanner.next = const ToolRequest(
        'create_reminder', {'text': 'Check my inventory', 'when': 'in 3 hours'});
    await tester.enterText(find.byType(TextField), 'Remind me to check my inventory');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('REMINDER'), findsOneWidget);
    expect(find.text('Needs your OK'), findsOneWidget);
    expect(find.textContaining('Shall I set this reminder?', findRichText: true), findsOneWidget);
    expect(reminders.scheduled, isEmpty);

    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Confirm'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Done'), findsOneWidget);
    expect(reminders.scheduled, hasLength(1));
    expect(reminders.scheduled.values.single.$1, 'Check my inventory');
    expect(tester.takeException(), isNull);
  });

  testWidgets('tools screen: notes, calculator and reminders tabs',
      (tester) async {
    await pumpApp(tester, const Size(1400, 900));
    await tester.tap(find.text('Tools'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('No notes yet'), findsOneWidget);

    await tester.tap(find.text('New note'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final fields = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(fields.first, 'Groceries');
    await tester.enterText(fields.last, 'Milk, eggs, coffee');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Groceries'), findsOneWidget);

    await tester.tap(find.text('Calculator'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.enterText(
      find.descendant(of: find.byType(TabBarView), matching: find.byType(TextField)).first,
      '1500*25',
    );
    await tester.pump();
    expect(find.text('= 37,500'), findsOneWidget);

    await tester.tap(find.text('Reminders'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('only alert you while RAPHAEL is open'), findsNothing,
        reason: 'fake notifier counts as system notifications');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('No upcoming reminders.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
