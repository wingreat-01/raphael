import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import 'audio_utils.dart';

/// Plays synthesized speech and reports its loudness in sync with playback,
/// so the avatar can react to what is actually being heard.
abstract interface class AudioOutput {
  /// Current playback loudness 0..1 (0 when silent).
  ValueListenable<double> get level;

  /// Plays [samples] and completes when playback ends or [stop] is called.
  Future<void> play(Float32List samples, int sampleRate);

  Future<void> stop();

  Future<void> dispose();
}

class PlayerAudioOutput implements AudioOutput {
  final AudioPlayer _player = AudioPlayer(playerId: 'raphael-voice');
  final _level = ValueNotifier<double>(0);
  Completer<void>? _done;
  Timer? _meter;

  static const _frameMs = 20;

  @override
  ValueListenable<double> get level => _level;

  @override
  Future<void> play(Float32List samples, int sampleRate) async {
    await stop();
    final done = _done = Completer<void>();
    final envelope = loudnessEnvelope(samples, sampleRate, frameMs: _frameMs);
    final clock = Stopwatch();
    var reported = Duration.zero;

    final subs = <StreamSubscription<Object?>>[
      _player.onPlayerComplete.listen((_) => _finish(done)),
      // Correct the local clock with the player's real position.
      _player.onPositionChanged.listen((p) {
        reported = p;
        clock
          ..reset()
          ..start();
      }),
    ];

    await _player.play(
      BytesSource(encodeWav(samples, sampleRate), mimeType: 'audio/wav'),
    );
    clock.start();
    _meter = Timer.periodic(const Duration(milliseconds: 33), (_) {
      final ms = reported.inMilliseconds + clock.elapsedMilliseconds;
      final i = ms ~/ _frameMs;
      _level.value = i < envelope.length ? envelope[i] : 0;
    });

    await done.future;
    for (final s in subs) {
      await s.cancel();
    }
  }

  void _finish(Completer<void> c) {
    _meter?.cancel();
    _meter = null;
    _level.value = 0;
    if (!c.isCompleted) c.complete();
  }

  @override
  Future<void> stop() async {
    final c = _done;
    if (c != null && !c.isCompleted) {
      await _player.stop();
      _finish(c);
    }
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _player.dispose();
    _level.dispose();
  }
}

