import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Voice preferences, persisted locally.
@immutable
class VoiceSettings {
  const VoiceSettings({
    this.language = '',
    this.voiceId = 'piper-jenny',
    this.speed = 0.95,
    this.pitch = 1.0,
    this.autoSend = true,
    this.handsFree = false,
    this.speakReplies = true,
    this.filipinoVoice = true,
  });

  /// Speech recognition language (locale id such as en_US), '' = the
  /// phone's language.
  final String language;
  final String voiceId;

  /// Speaking rate (1.0 = the voice's natural pace).
  final double speed;

  /// Pitch factor, applied by resampling (0.85 .. 1.15).
  final double pitch;

  /// Send the recognized text automatically after a short review delay.
  final bool autoSend;

  /// In voice mode, listen again after RAPHAEL finishes speaking and stop
  /// automatically when you stop talking.
  final bool handsFree;

  /// Speak replies aloud in voice mode.
  final bool speakReplies;

  /// Speak Tagalog sentences with the phone's Filipino voice (Piper voices
  /// are English-only).
  final bool filipinoVoice;

  VoiceSettings copyWith({
    String? language,
    String? voiceId,
    double? speed,
    double? pitch,
    bool? autoSend,
    bool? handsFree,
    bool? speakReplies,
    bool? filipinoVoice,
  }) =>
      VoiceSettings(
        language: language ?? this.language,
        voiceId: voiceId ?? this.voiceId,
        speed: speed ?? this.speed,
        pitch: pitch ?? this.pitch,
        autoSend: autoSend ?? this.autoSend,
        handsFree: handsFree ?? this.handsFree,
        speakReplies: speakReplies ?? this.speakReplies,
        filipinoVoice: filipinoVoice ?? this.filipinoVoice,
      );
}

class VoiceSettingsController extends ValueNotifier<VoiceSettings> {
  VoiceSettingsController._(this._prefs, super.value);

  final SharedPreferences _prefs;

  static Future<VoiceSettingsController> load() async {
    final p = await SharedPreferences.getInstance();
    const d = VoiceSettings();
    return VoiceSettingsController._(
      p,
      VoiceSettings(
        language: p.getString('voice.locale') ?? d.language,
        voiceId: p.getString('voice.voice') ?? d.voiceId,
        speed: p.getDouble('voice.speed') ?? d.speed,
        pitch: p.getDouble('voice.pitch') ?? d.pitch,
        autoSend: p.getBool('voice.autoSend') ?? d.autoSend,
        handsFree: p.getBool('voice.handsFree') ?? d.handsFree,
        speakReplies: p.getBool('voice.speakReplies') ?? d.speakReplies,
        filipinoVoice: p.getBool('voice.filipinoVoice') ?? d.filipinoVoice,
      ),
    );
  }

  Future<void> update(VoiceSettings s) async {
    value = s;
    await Future.wait([
      _prefs.setString('voice.locale', s.language),
      _prefs.setString('voice.voice', s.voiceId),
      _prefs.setDouble('voice.speed', s.speed),
      _prefs.setDouble('voice.pitch', s.pitch),
      _prefs.setBool('voice.autoSend', s.autoSend),
      _prefs.setBool('voice.handsFree', s.handsFree),
      _prefs.setBool('voice.speakReplies', s.speakReplies),
      _prefs.setBool('voice.filipinoVoice', s.filipinoVoice),
    ]);
  }
}
