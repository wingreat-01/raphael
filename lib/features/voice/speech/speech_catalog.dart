import 'package:flutter/foundation.dart' show kIsWeb;

enum SpeechPackKind { voice, lexicon }

/// One model file fetched individually by the web version (browsers cannot
/// unpack the .tar.bz2 releases efficiently, and GitHub sends no CORS
/// headers). Relative [url]s are bundled with the web app.
class WebSpeechFile {
  const WebSpeechFile(this.url, this.bytes, [this.sha256]);
  final String url;
  final int bytes;
  final String? sha256;
}

/// A downloadable speech model from the sherpa-onnx GitHub releases.
///
/// [files] maps logical roles (e.g. `encoder`) to paths inside the archive,
/// relative to [archiveRoot]. Only those files (and [keepDirs]) are kept
/// after extraction.
class SpeechPack {
  const SpeechPack({
    required this.id,
    required this.kind,
    required this.name,
    required this.description,
    required this.url,
    required this.downloadBytes,
    required this.installedBytes,
    required this.files,
    this.sha256,
    this.archiveRoot,
    this.keepDirs = const [],
    this.license = 'Apache 2.0',
    this.requires = const [],
    this.web = const {},
  });

  final String id;
  final SpeechPackKind kind;
  final String name;
  final String description;
  final String url;
  final int downloadBytes;

  /// Approximate size on disk after extraction.
  final int installedBytes;
  final Map<String, String> files;

  /// SHA-256 of the download. Null where upstream publishes none: then the
  /// exact size and the archive's own CRC checks are verified instead.
  final String? sha256;
  final String? archiveRoot;
  final List<String> keepDirs;
  final String license;

  /// Other packs this one needs (e.g. Piper voices need the lexicon).
  final List<String> requires;

  /// Web version: role (as in [files]) -> individually downloaded file.
  final Map<String, WebSpeechFile> web;

  int get webBytes => web.values.fold(0, (a, f) => a + f.bytes);

  /// Bytes to download on this platform.
  int get transferBytes => kIsWeb ? webBytes : downloadBytes;

  bool get isArchive => url.endsWith('.tar.bz2');
}

abstract final class SpeechCatalog {
  static const _tts =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models';

  /// Per-file mirrors of the same models, served with CORS headers.
  static const _hf = 'https://huggingface.co/csukuangfj';

  static SpeechPack _piper(String id, String name, String voice, String desc,
          int bytes, String sha, int webBytes, String webSha) =>
      SpeechPack(
        id: id,
        kind: SpeechPackKind.voice,
        name: name,
        description: desc,
        url: '$_tts/vits-piper-$voice.tar.bz2',
        downloadBytes: bytes,
        installedBytes: 64 * 1024 * 1024,
        sha256: sha,
        archiveRoot: 'vits-piper-$voice',
        files: {'model': '$voice.onnx', 'tokens': 'tokens.txt'},
        requires: const ['lexicon-en-us'],
        web: {
          'model': WebSpeechFile(
              '$_hf/vits-piper-$voice/resolve/main/$voice.onnx', webBytes, webSha),
          'tokens': WebSpeechFile('$_hf/vits-piper-$voice/resolve/main/tokens.txt', 921),
        },
        license: 'Piper voice (see model card)',
      );

  static final voices = [
    _piper('piper-jenny', 'Jenny', 'en_GB-jenny_dioco-medium',
        'British English, calm and clear. Recommended.', 67225842,
        'a0888024569bafbefc05a4b48ddf8419d8dbbf3205f4af37cf7c6f1a87cc20c5',
        63201430, 'bd5207a2752d8766a8b771437776fd7575031a9f9876eaf13b8db778b150993a'),
    _piper('piper-lessac', 'Lessac', 'en_US-lessac-medium',
        'American English, neutral and composed.', 67230653,
        '9e3febfacf0abf4270172d2958bcec246032b7e88efc2720840cc80c93de334e',
        63201425, 'ea793a648ce0370665f99fbf891eae3b3a973565c72b08534bb5b2c04e8f2332'),
    _piper('piper-amy', 'Amy', 'en_US-amy-medium',
        'American English, warm.', 67223746,
        '9a5d1fc497f85e8022b785bff5f8105203b1e33099ee6265203efc70b0cb0264',
        63201425, 'fbaa8e36d8f26fe6f3ebb65cab461e629d8b37a5b7c5fb78fb64317db73e1c25'),
    _piper('piper-alba', 'Alba', 'en_GB-alba-medium',
        'Scottish English, soft.', 67212349,
        'fcd45962906933eec4431d3688f7d74aaac8713c87c6717f91fd3b23463aa1a1',
        63201430, 'c904d007a8047ab13628b021351b983d0a2627c0d7a81c64a6fe9ad661adb1cf'),
  ];

  /// English pronunciation dictionary (CMUdict-based) used by Piper voices.
  /// sherpa-onnx 2.x no longer bundles espeak-ng (GPL), so voices read
  /// words through this lexicon instead.
  static const lexiconEn = SpeechPack(
    id: 'lexicon-en-us',
    kind: SpeechPackKind.lexicon,
    name: 'English pronunciation dictionary',
    description: 'About 168,000 words. Needed by all voices.',
    url: '$_tts/lexicon-en-us.txt',
    downloadBytes: 6305773,
    installedBytes: 6305773,
    sha256: '8b67ae549a465eee78f92ecb74644ad90c3c58ce65f19c68baf85878a10ef73a',
    files: {'lexicon': 'lexicon-en-us.txt'},
    // Bundled with the web app (no CORS-enabled mirror).
    web: {
      'lexicon': WebSpeechFile('speech/lexicon-en-us.txt', 6305773,
          '8b67ae549a465eee78f92ecb74644ad90c3c58ce65f19c68baf85878a10ef73a'),
    },
    license: 'BSD (CMUdict)',
  );

  static List<SpeechPack> get all => [...voices, lexiconEn];

  /// Voice setting meaning "the phone's own voice" (no download).
  static const phoneVoiceId = 'phone';

  /// [pack] plus everything it requires.
  static List<SpeechPack> withRequirements(SpeechPack pack) => [
        pack,
        for (final id in pack.requires) ?byId(id),
      ];

  static SpeechPack? byId(String? id) {
    for (final p in all) {
      if (p.id == id) return p;
    }
    return null;
  }
}
