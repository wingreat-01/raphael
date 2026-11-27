import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';

import '../features/ai/ai_responder.dart';
import '../features/ai/ai_settings.dart';
import '../features/ai/online/ai_keys.dart';
import '../features/ai/online/ai_service.dart';
import '../features/chat/assistant_responder.dart';
import '../features/chat/chat_controller.dart';
import '../features/chat/data/chat_database.dart';
import '../features/chat/data/chat_repository.dart';
import '../features/memory/memory_extractor.dart';
import '../features/memory/memory_repository.dart';
import '../features/memory/memory_service.dart';
import '../core/permission_rationale.dart';
import '../features/onboarding/onboarding_screen.dart';
import '../features/quick/bubble_voice.dart';
import '../features/finance/exchange_rates.dart';
import '../features/tools/maps/routes.dart';
import '../features/quick/floating_bubble.dart';
import '../features/shell/home_shell.dart';
import '../features/tools/core/tool_planner.dart';
import '../features/tools/data/reminder_service.dart';
import '../features/tools/data/reminder_voice.dart';
import '../features/tools/tools_services.dart';
import '../features/tools/web/web_search.dart';
import '../features/voice/audio/platform_audio.dart';
import '../features/voice/speech/phone_voice.dart';
import '../features/voice/speech/speech_engine.dart';
import '../features/voice/speech/speech_pack_store.dart';
import '../features/voice/speech/speech_recognizer.dart';
import '../features/voice/voice_controller.dart';
import '../features/voice/voice_settings.dart';
import 'resource_manager.dart';
import 'services.dart';
import 'theme.dart';

/// Composition root.
class RaphaelApp extends StatefulWidget {
  const RaphaelApp({
    super.key,
    required this.settings,
    required this.voiceSettings,
    this.keys,
    this.ai,
    this.responder,
    this.database,
    this.voiceFactory,
    this.memoryLearner,
    this.toolPlanner,
    this.reminderNotifier,
    this.reminderVoice,
    this.bubble,
  });

  final AiSettingsController settings;
  final VoiceSettingsController voiceSettings;

  /// The user's API keys (main loads them; tests inject fakes).
  final AiKeys? keys;

  /// Online AI service (tests inject one with a fake HTTP client).
  final AiService? ai;

  /// Builds the voice controller (tests inject fakes).
  final VoiceController Function(ChatController chat)? voiceFactory;

  /// Overrides the reply engine (tests). Defaults to [AiResponder].
  final AssistantResponder? responder;

  /// Local database for chats and memories (tests pass an in-memory one).
  final ChatDatabase? database;

  /// Overrides memory extraction/summaries (tests).
  final MemoryLearner? memoryLearner;

  /// Overrides tool planning and reminder delivery (tests).
  final ToolPlanner? toolPlanner;
  final ReminderNotifier? reminderNotifier;

  /// Records spoken reminders (tests inject a stub).
  final ReminderVoice? reminderVoice;

  /// Floating bubble (tests inject one; null = the real Android bubble).
  final FloatingBubble? bubble;

  @override
  State<RaphaelApp> createState() => _RaphaelAppState();
}

class _RaphaelAppState extends State<RaphaelApp> {
  late final AiKeys _keys = widget.keys ?? AiKeys();
  late final AiService _ai = widget.ai ??
      AiService(
        settings: widget.settings,
        keys: _keys,
        // Remember an automatically chosen model so it shows in settings.
        onModelChosen: (id, model) => unawaited(widget.settings.update(
          widget.settings.value.withProvider(
            id,
            widget.settings.value.provider(id).copyWith(model: model),
          ),
        )),
      );
  late final ChatDatabase _db = widget.database ?? ChatDatabase.defaults();
  late final ChatRepository _repo = DriftChatRepository(_db);
  late final MemoryService _memory = MemoryService(
    repository: DriftMemoryRepository(_db),
    learner: widget.memoryLearner ?? LlmMemoryLearner(MemoryExtractor(_ai)),
    autoLearn: () => widget.settings.value.autoMemory,
  );
  late final ChatController _chat = ChatController(
    widget.responder ??
        AiResponder(
          _ai,
          widget.settings,
          memory: _memory,
          document: () => _tools.openDocument,
        ),
    _repo,
  )
    ..onTurnComplete =
        ((c, user) => unawaited(_memory.learnFromTurn(user.text, c.id)))
    ..onConversationLeft = ((c) => unawaited(_memory.summarizeConversation(c)))
    ..tools = _tools.agent;
  late final ToolsServices _tools = ToolsServices(
    db: _db,
    chats: _repo,
    ai: _ai,
    planner: widget.toolPlanner,
    notifier: widget.reminderNotifier,
    askBeforeActing: () => widget.settings.value.askBeforeActing,
    personal: () => widget.settings.value.personalFeatures,
    // Tavily web search with the user's own key.
    web: TavilySearch(apiKey: () => _keys.searchKey),
    routes: GoogleRoutes(apiKey: () => _keys.mapsKey),
    // Free daily USD→PHP rate for income in dollars (no key).
    fx: LiveExchangeRates(),
    // Reminders are recorded in RAPHAEL's voice and spoken when they go off.
    reminderVoice: widget.reminderVoice ??
        SpokenReminderVoice(
          render: (text) => _voice.renderSpeech(text),
          master: () => widget.settings.value.addressAsMaster,
        ),
  );
  late final VoiceController _voice = widget.voiceFactory?.call(_chat) ??
      VoiceController(
        engine: SpeechEngine(),
        packs: SpeechPackStore(),
        // The phone's speech recognizer; Piper voice for replies.
        recognizer: GoogleSpeechRecognizer(),
        // The phone's voices: Filipino for Tagalog, or all speech if chosen.
        phoneVoice: createPhoneVoice(),
        output: createSpeaker(),
        settings: widget.voiceSettings,
        chat: _chat,
      );
  late final AppLifecycleListener _lifecycle;
  late final FloatingBubble _bubble = widget.bubble ?? FloatingBubble();
  late final ResourceManager _resources = ResourceManager(voice: _voice);

  /// null = still checking; true = show first-time setup.
  late final ValueNotifier<bool?> _setup = ValueNotifier(widget.keys == null ? null : false);

  /// Hold the floating bubble to talk without opening RAPHAEL.
  late final BubbleVoice _bubbleVoice = BubbleVoice(bubble: _bubble, voice: _voice);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        _ai.cancel();
        await _voice.engine.dispose();
        await _repo.close();
        return AppExitResponse.exit;
      },
    );
    _resources.start();
    if (widget.keys == null) {
      // The owner's phone (with a Maps key) unlocks personal features.
      unawaited(_keys.load().then((_) {
        final s = widget.settings.value;
        if (_keys.mapsKey != null && !s.personalFeatures) {
          unawaited(widget.settings.update(s.copyWith(personalFeatures: true)));
        }
        // Setup is for new users: anyone with a key already has it done.
        unawaited(OnboardingScreen.isDone().then((done) {
          if (!done && _keys.any) unawaited(OnboardingScreen.markDone());
          _setup.value = !done && !_keys.any;
        }));
      }));
    }
    unawaited(_chat.init());
    unawaited(_memory.load());
    unawaited(_tools.init());
    unawaited(_bubble.init());
    _bubbleVoice.start();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _resources.dispose();
    _voice.dispose();
    unawaited(_voice.engine.dispose());
    unawaited(_voice.output.dispose());
    _chat.dispose();
    _memory.dispose();
    _tools.dispose();
    _bubbleVoice.dispose();
    _bubble.dispose();
    if (widget.ai == null) _ai.dispose();
    if (widget.database == null) unawaited(_repo.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppServices(
      ai: _ai,
      keys: _keys,
      settings: widget.settings,
      voice: _voice,
      voiceSettings: widget.voiceSettings,
      memory: _memory,
      tools: _tools,
      bubble: _bubble,
      child: ChatScope(
        controller: _chat,
        child: MaterialApp(
          navigatorKey: PermissionRationale.navigatorKey,
          title: 'RAPHAEL',
          debugShowCheckedModeBanner: false,
          theme: RaphaelTheme.dark(),
          darkTheme: RaphaelTheme.dark(),
          themeMode: ThemeMode.dark,
          home: ValueListenableBuilder<bool?>(
            valueListenable: _setup,
            builder: (context, setup, _) => switch (setup) {
              null => const Scaffold(),
              true => OnboardingScreen(onDone: () => _setup.value = false),
              false => const HomeShell(),
            },
          ),
        ),
      ),
    );
  }
}
