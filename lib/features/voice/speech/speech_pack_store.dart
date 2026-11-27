import '../../../core/transfer.dart';
import 'speech_catalog.dart';
import 'speech_pack_store_stub.dart'
    if (dart.library.js_interop) 'speech_pack_store_web.dart'
    if (dart.library.io) 'speech_pack_store_io.dart';

/// Downloads, unpacks and removes speech models on the device.
abstract class SpeechPackStore {
  factory SpeechPackStore() => createSpeechPackStore();

  /// False where speech models cannot be stored (web).
  bool get isSupported;

  Future<bool> isInstalled(SpeechPack pack);

  /// Absolute paths for each role in [SpeechPack.files], plus `dir` (the
  /// pack folder). Null when not installed.
  Future<Map<String, String>?> paths(SpeechPack pack);

  Stream<TransferProgress> download(SpeechPack pack, TransferCancelToken cancel);

  Future<void> delete(SpeechPack pack);
}
