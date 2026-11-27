import 'dart:math' as math;
import 'dart:typed_data';

/// Little-endian 16-bit PCM bytes -> float samples in -1..1.
Float32List pcm16ToFloat(Uint8List bytes) {
  final n = bytes.length ~/ 2;
  final data = ByteData.sublistView(bytes, 0, n * 2);
  final out = Float32List(n);
  for (var i = 0; i < n; i++) {
    out[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
  }
  return out;
}

/// Root-mean-square loudness of [samples], scaled to a 0..1 meter.
double meterLevel(Float32List samples, [int start = 0, int? end]) {
  end ??= samples.length;
  if (end <= start) return 0;
  var sum = 0.0;
  for (var i = start; i < end; i++) {
    sum += samples[i] * samples[i];
  }
  final rms = math.sqrt(sum / (end - start));
  // Speech RMS is usually 0.02..0.3; map that range onto the meter.
  return (rms * 4).clamp(0.0, 1.0);
}

/// Loudness per [frameMs] window, used to animate the avatar in sync
/// with playback position.
Float32List loudnessEnvelope(Float32List samples, int sampleRate,
    {int frameMs = 20}) {
  final frame = math.max(1, sampleRate * frameMs ~/ 1000);
  final count = (samples.length / frame).ceil();
  final out = Float32List(count);
  for (var f = 0; f < count; f++) {
    final s = f * frame;
    out[f] = meterLevel(samples, s, math.min(s + frame, samples.length));
  }
  return out;
}

/// Resamples by linear interpolation. Playing the result at the original
/// sample rate multiplies pitch (and tempo) by [factor].
Float32List resample(Float32List samples, double factor) {
  if ((factor - 1).abs() < 1e-3 || samples.isEmpty) return samples;
  final outLen = (samples.length / factor).floor();
  final out = Float32List(outLen);
  for (var i = 0; i < outLen; i++) {
    final pos = i * factor;
    final j = pos.floor();
    final frac = pos - j;
    final a = samples[j];
    final b = j + 1 < samples.length ? samples[j + 1] : a;
    out[i] = a + (b - a) * frac;
  }
  return out;
}

/// Mono 16-bit WAV file bytes for [samples].
Uint8List encodeWav(Float32List samples, int sampleRate) {
  final dataLen = samples.length * 2;
  final b = ByteData(44 + dataLen);
  void str(int o, String s) {
    for (var i = 0; i < s.length; i++) {
      b.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  b.setUint32(4, 36 + dataLen, Endian.little);
  str(8, 'WAVE');
  str(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little); // PCM
  b.setUint16(22, 1, Endian.little); // mono
  b.setUint32(24, sampleRate, Endian.little);
  b.setUint32(28, sampleRate * 2, Endian.little);
  b.setUint16(32, 2, Endian.little);
  b.setUint16(34, 16, Endian.little);
  str(36, 'data');
  b.setUint32(40, dataLen, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    final v = (samples[i].clamp(-1.0, 1.0) * 32767).round();
    b.setInt16(44 + i * 2, v, Endian.little);
  }
  return b.buffer.asUint8List();
}
