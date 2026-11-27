import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/power_mode.dart';
import '../features/voice/voice_controller.dart';

/// Reacts to the app lifecycle and memory pressure to save battery and RAM.
///
/// * Background (Android pause, browser tab hidden): microphone and speech
///   playback stop at once. A reply that is being written keeps going.
/// * Low memory: the voice model is freed when voice mode is closed; it
///   reloads the next time voice mode opens.
class ResourceManager with WidgetsBindingObserver {
  ResourceManager({required this.voice});

  final VoiceController voice;
  bool _inBackground = false;

  void start() {
    WidgetsBinding.instance.addObserver(this);
    unawaited(PowerMode.refresh());
  }

  void dispose() => WidgetsBinding.instance.removeObserver(this);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        if (_inBackground) return;
        _inBackground = true;
        unawaited(voice.suspend());
      case AppLifecycleState.resumed:
        _inBackground = false;
        unawaited(PowerMode.refresh());
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  @override
  void didHaveMemoryPressure() => unawaited(voice.releaseModels());
}
