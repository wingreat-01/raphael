import 'reminder_voice_file_stub.dart'
    if (dart.library.io) 'reminder_voice_file_io.dart' as impl;

/// Writes the WAV to app storage; returns its path (null on the web).
Future<String?> writeReminderWav(String name, List<int> bytes) => impl.writeReminderWav(name, bytes);

Future<void> deleteReminderWav(String name) => impl.deleteReminderWav(name);
