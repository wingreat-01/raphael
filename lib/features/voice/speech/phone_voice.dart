import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../audio/audio_utils.dart';
import 'phone_voice_file.dart';
import 'speech_engine.dart';

enum SpeechLang {
  english('en-US'),
  filipino('fil-PH');

  const SpeechLang(this.tag);
  final String tag;
}

/// Tagalog or English, from common Tagalog function words. Taglish counts
/// as Tagalog once enough Tagalog words appear.
SpeechLang detectLanguage(String text) {
  final words = text
      .toLowerCase()
      .replaceAll(RegExp(r"[^a-zñ' ]"), ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return SpeechLang.english;
  final hits = words.where(_tagalogWords.contains).length;
  return hits >= 2 && hits / words.length >= 0.15 || (words.length <= 3 && hits >= 1)
      ? SpeechLang.filipino
      : SpeechLang.english;
}

/// Words that are also common English ("at", "may") are left out.
const _tagalogWords = {
  'ang', 'ng', 'mga', 'sa', 'na', 'ko', 'mo', 'ka', 'ako', 'ikaw', 'siya', 'po', 'opo',
  'hindi', 'oo', 'naman', 'lang', 'din', 'rin', 'ba', 'ito', 'iyan', 'iyon', 'yung', 'yan',
  'kasi', 'para', 'wala', 'salamat', 'kumusta', 'kamusta', 'ano', 'paano', 'bakit',
  'saan', 'kailan', 'natin', 'namin', 'nila', 'niya', 'kayo', 'tayo', 'kami', 'sila', 'pa',
  'nga', 'talaga', 'dito', 'doon', 'ngayon', 'bukas', 'kahapon', 'mamaya', 'gusto', 'kailangan',
  'puwede', 'pwede', 'magandang', 'maganda', 'umaga', 'hapon', 'gabi', 'tanghali', 'oras',
  'araw', 'nang', 'kung', 'pero', 'ay', 'si', 'kay', 'nasa', 'akin', 'iyo', 'amin',
  'atin', 'inyo', 'kanila', 'ninyo', 'sige', 'ingat', 'tulog', 'kain', 'kumain', 'uminom',
  'tubig', 'paalala', 'gawin', 'ginawa', 'mahal', 'lahat', 'isa', 'dalawa', 'tatlo',
};

/// The phone's own text-to-speech (Google on most Android phones). Used
/// for Tagalog (Piper voices are English-only) or for everything when the
/// user picks "Phone voice". Audio is rendered to a file first, so it plays
/// through the same path as Piper (avatar sync, spoken reminders).
abstract interface class PhoneVoice {
  bool get isSupported;

  /// The voice for [lang] is installed on the phone (works offline).
  Future<bool> hasLanguage(SpeechLang lang);

  /// Null if the phone could not speak [text].
  Future<SpeechAudio?> synthesize(String text, SpeechLang lang, {double speed = 1.0});

  /// Opens Android's text-to-speech settings (to install the Filipino voice).
  Future<void> openSettings();
}

PhoneVoice createPhoneVoice() => !kIsWeb && defaultTargetPlatform == TargetPlatform.android
    ? AndroidPhoneVoice()
    : const UnsupportedPhoneVoice();

class AndroidPhoneVoice implements PhoneVoice {
  final FlutterTts _tts = FlutterTts();
  bool _ready = false;
  Future<void> _queue = Future.value();
  final Map<SpeechLang, (bool, DateTime)> _installed = {};
  int _n = 0;

  @override
  bool get isSupported => true;

  Future<void> _init() async {
    if (_ready) return;
    await _tts.awaitSynthCompletion(true);
    _ready = true;
  }

  @override
  Future<bool> hasLanguage(SpeechLang lang) async {
    final cached = _installed[lang];
    if (cached != null && DateTime.now().difference(cached.$2) < const Duration(minutes: 1)) {
      return cached.$1;
    }
    var ok = false;
    try {
      await _init();
      for (final tag in [lang.tag, if (lang == SpeechLang.filipino) 'tl-PH']) {
        if (await _tts.isLanguageInstalled(tag) == true) {
          ok = true;
          break;
        }
      }
    } catch (_) {}
    _installed[lang] = (ok, DateTime.now());
    return ok;
  }

  @override
  Future<SpeechAudio?> synthesize(String text, SpeechLang lang, {double speed = 1.0}) {
    // One utterance at a time: the TTS engine is shared.
    final result = _queue.then((_) => _render(text, lang, speed));
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<SpeechAudio?> _render(String text, SpeechLang lang, double speed) async {
    try {
      await _init();
      await _tts.setLanguage(lang.tag);
      await _tts.setSpeechRate((0.5 * speed).clamp(0.2, 1.0));
      await _tts.setPitch(1.0);
      final path = await tempWavPath('raphael_tts_${_n++ % 4}');
      if (path == null) return null;
      final ok = await _tts.synthesizeToFile(text, path, true);
      if (ok != 1) return null;
      final bytes = await readAndDelete(path);
      return bytes == null ? null : parseWav(Uint8List.fromList(bytes));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> openSettings() async {
    try {
      await const MethodChannel('raphael/device').invokeMethod<void>('ttsSettings');
    } catch (_) {}
  }
}

class UnsupportedPhoneVoice implements PhoneVoice {
  const UnsupportedPhoneVoice();
  @override
  bool get isSupported => false;
  @override
  Future<bool> hasLanguage(SpeechLang lang) async => false;
  @override
  Future<SpeechAudio?> synthesize(String text, SpeechLang lang, {double speed = 1.0}) async => null;
  @override
  Future<void> openSettings() async {}
}

/// 16-bit PCM WAV -> mono float samples (first channel).
SpeechAudio? parseWav(Uint8List b) {
  if (b.length < 44 || String.fromCharCodes(b.sublist(0, 4)) != 'RIFF') return null;
  final d = ByteData.sublistView(b);
  var rate = 0, channels = 1, bits = 16;
  var o = 12;
  while (o + 8 <= b.length) {
    final id = String.fromCharCodes(b.sublist(o, o + 4));
    final len = d.getUint32(o + 4, Endian.little);
    if (id == 'fmt ') {
      channels = d.getUint16(o + 10, Endian.little);
      rate = d.getUint32(o + 12, Endian.little);
      bits = d.getUint16(o + 22, Endian.little);
    } else if (id == 'data') {
      if (bits != 16 || rate == 0) return null;
      final end = (o + 8 + len).clamp(0, b.length);
      final pcm = Uint8List.sublistView(b, o + 8, end - ((end - o - 8) % 2));
      var samples = pcm16ToFloat(pcm);
      if (channels > 1) {
        samples = Float32List.fromList([
          for (var i = 0; i < samples.length; i += channels) samples[i],
        ]);
      }
      return samples.isEmpty ? null : SpeechAudio(samples, rate);
    }
    o += 8 + len + (len.isOdd ? 1 : 0);
  }
  return null;
}
