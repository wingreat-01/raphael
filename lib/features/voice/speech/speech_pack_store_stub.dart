import '../../../core/transfer.dart';
import 'speech_catalog.dart';
import 'speech_pack_store.dart';

SpeechPackStore createSpeechPackStore() => UnsupportedSpeechPackStore();

/// Platforms without speech model storage.
class UnsupportedSpeechPackStore implements SpeechPackStore {
  @override
  bool get isSupported => false;

  @override
  Future<bool> isInstalled(SpeechPack pack) async => false;

  @override
  Future<Map<String, String>?> paths(SpeechPack pack) async => null;

  @override
  Stream<TransferProgress> download(SpeechPack pack, TransferCancelToken c) =>
      Stream.error(const DownloadException(
        'Voices are not available on this platform.',
      ));

  @override
  Future<void> delete(SpeechPack pack) async {}
}
