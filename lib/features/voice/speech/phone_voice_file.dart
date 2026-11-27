import 'phone_voice_file_stub.dart'
    if (dart.library.io) 'phone_voice_file_io.dart' as impl;

/// A temporary file path for rendered speech (null on the web).
Future<String?> tempWavPath(String name) => impl.tempWavPath(name);

/// Reads the rendered file and deletes it.
Future<List<int>?> readAndDelete(String path) => impl.readAndDelete(path);
