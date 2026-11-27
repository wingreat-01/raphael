import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../voice/audio/audio_utils.dart';
import '../../voice/speech/speech_engine.dart';
import '../util/spoken_reminder.dart';
import 'reminder_voice_file.dart';

/// Records a reminder's spoken sentence when the reminder is set, and makes
/// it the notification's sound, so RAPHAEL "speaks" the reminder at that
/// time even when the app is closed.
abstract interface class ReminderVoice {
  /// Sound URI for the notification, or null to use the normal sound
  /// (no voice downloaded, or the platform cannot do it).
  Future<String?> record(int id, String text);

  /// Deletes the recording of reminder [id].
  Future<void> remove(int id);
}

class SpokenReminderVoice implements ReminderVoice {
  SpokenReminderVoice({required this.render, required this.master});

  /// Synthesizes a sentence with the user's chosen voice.
  final Future<SpeechAudio?> Function(String text) render;

  /// Address the user as "Master" (assistant setting).
  final bool Function() master;

  static const _channel = MethodChannel('raphael/reminder_voice');

  static String _name(int id) => 'raphael_reminder_$id';

  @override
  Future<String?> record(int id, String text) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final audio = await render(spokenReminder(text, master: master()));
      if (audio == null) return null;
      // A short lead-in so the first word is not cut off.
      final lead = Float32List(audio.sampleRate * 3 ~/ 10);
      final samples = Float32List(lead.length + audio.samples.length)
        ..setRange(lead.length, lead.length + audio.samples.length, audio.samples);
      final path = await writeReminderWav(_name(id), encodeWav(samples, audio.sampleRate));
      if (path == null) return null;
      return await _channel.invokeMethod<String>('publish', {'path': path, 'name': _name(id)});
    } catch (_) {
      return null; // the reminder still works with the normal sound
    }
  }

  @override
  Future<void> remove(int id) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('remove', {'name': _name(id)});
      await deleteReminderWav(_name(id));
    } catch (_) {}
  }
}
