import 'dart:io';

import 'package:path_provider/path_provider.dart';

Future<File> _file(String name) async =>
    File('${(await getApplicationSupportDirectory()).path}/reminder_voice/$name.wav');

Future<String?> writeReminderWav(String name, List<int> bytes) async {
  final f = await _file(name);
  await f.parent.create(recursive: true);
  await f.writeAsBytes(bytes, flush: true);
  return f.path;
}

Future<void> deleteReminderWav(String name) async {
  final f = await _file(name);
  if (f.existsSync()) await f.delete();
}
