import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app/app.dart';
import 'core/web_storage.dart';
import 'features/ai/ai_settings.dart';
import 'features/ai/online/ai_keys.dart';
import 'features/voice/voice_settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Color(0xFF060D1A),
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  // Web: ask the browser not to evict chats, memories and voices.
  unawaited(requestPersistentStorage());
  final settings = await AiSettingsController.load();
  final voiceSettings = await VoiceSettingsController.load();
  final keys = AiKeys();
  await keys.load();
  runApp(RaphaelApp(settings: settings, voiceSettings: voiceSettings, keys: keys));
}
