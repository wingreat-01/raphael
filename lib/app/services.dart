import 'package:flutter/widgets.dart';

import '../features/ai/ai_settings.dart';
import '../features/ai/online/ai_keys.dart';
import '../features/ai/online/ai_service.dart';
import '../features/memory/memory_service.dart';
import '../features/quick/floating_bubble.dart';
import '../features/tools/tools_services.dart';
import '../features/voice/voice_controller.dart';
import '../features/voice/voice_settings.dart';

/// Long-lived app services, provided once at the root.
/// Widgets listen to the individual notifiers they need.
class AppServices extends InheritedWidget {
  const AppServices({
    super.key,
    required this.ai,
    required this.keys,
    required this.settings,
    required this.voice,
    required this.voiceSettings,
    required this.memory,
    required this.tools,
    required this.bubble,
    required super.child,
  });

  /// Online AI (Gemini, then OpenRouter).
  final AiService ai;

  /// The user's API keys (encrypted on the device).
  final AiKeys keys;
  final AiSettingsController settings;
  final VoiceController voice;
  final VoiceSettingsController voiceSettings;
  final MemoryService memory;

  /// Notes, reminders, agenda and the tool agent.
  final ToolsServices tools;

  /// Optional floating orb over other apps (Android).
  final FloatingBubble bubble;

  static AppServices of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppServices>()!;

  @override
  bool updateShouldNotify(AppServices old) =>
      ai != old.ai ||
      keys != old.keys ||
      settings != old.settings ||
      voice != old.voice ||
      voiceSettings != old.voiceSettings ||
      memory != old.memory;
}
