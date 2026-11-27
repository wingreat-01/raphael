import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

import 'audio_output.dart';
import 'audio_utils.dart';

/// Plays synthesized speech through Web Audio and reports its loudness in
/// sync with the audio clock.
class WebAudioOutput implements AudioOutput {
  final _level = ValueNotifier<double>(0);
  web.AudioContext? _ctx;
  web.AudioBufferSourceNode? _source;
  Completer<void>? _done;
  Timer? _meter;

  static const _frameMs = 20;

  @override
  ValueListenable<double> get level => _level;

  @override
  Future<void> play(Float32List samples, int sampleRate) async {
    await stop();
    if (samples.isEmpty) return;
    final ctx = _ctx ??= web.AudioContext();
    if (ctx.state == 'suspended') {
      try {
        await ctx.resume().toDart;
      } catch (_) {}
    }
    final buffer = ctx.createBuffer(1, samples.length, sampleRate);
    buffer.copyToChannel(samples.toJS, 0);
    final source = _source = ctx.createBufferSource()
      ..buffer = buffer
      ..connect(ctx.destination);
    final done = _done = Completer<void>();
    source.onended = ((web.Event _) => _finish(done)).toJS;

    final envelope = loudnessEnvelope(samples, sampleRate, frameMs: _frameMs);
    final start = ctx.currentTime;
    source.start();
    _meter = Timer.periodic(const Duration(milliseconds: 33), (_) {
      final i = ((ctx.currentTime - start) * 1000) ~/ _frameMs;
      _level.value = i >= 0 && i < envelope.length ? envelope[i] : 0;
    });
    await done.future;
  }

  void _finish(Completer<void> c) {
    _meter?.cancel();
    _meter = null;
    _source = null;
    _level.value = 0;
    if (!c.isCompleted) c.complete();
  }

  @override
  Future<void> stop() async {
    final c = _done;
    if (c != null && !c.isCompleted) {
      try {
        _source?.stop();
      } catch (_) {}
      _finish(c);
    }
  }

  @override
  Future<void> dispose() async {
    await stop();
    final ctx = _ctx;
    _ctx = null;
    if (ctx != null) unawaited(ctx.close().toDart.catchError((_) => null));
    _level.dispose();
  }
}
