import 'dart:io';

import 'package:path_provider/path_provider.dart';

Future<String?> tempWavPath(String name) async =>
    '${(await getTemporaryDirectory()).path}/$name.wav';

Future<List<int>?> readAndDelete(String path) async {
  final f = File(path);
  if (!f.existsSync()) return null;
  final bytes = await f.readAsBytes();
  try {
    await f.delete();
  } catch (_) {}
  return bytes;
}
