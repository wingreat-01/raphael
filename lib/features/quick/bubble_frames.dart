import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../avatar/avatar_state.dart';
import '../avatar/rafael_avatar_painter.dart';

/// Renders the real RAPHAEL avatar into looping frames for the floating
/// bubble, which is a native window and cannot run Flutter itself.
///
/// The avatar mixes speeds that never line up, so a loop cannot be cut
/// exactly; instead the last [fade] seconds crossfade into the start, which
/// plays back seamlessly. Frames are rendered once and kept on the phone.
class BubbleFrames {
  /// Bump when the avatar's look changes, so old frames are redrawn.
  static const version = 2;

  /// Orb diameter in dp (BubbleService uses the same).
  static const orbDp = 64.0;
  static const fps = 15;

  /// (state, loop seconds, crossfade seconds).
  static const loops = [
    (AvatarState.idle, 5.0, 1.2),
    (AvatarState.listening, 2.6, 0.8),
    (AvatarState.thinking, 2.6, 0.8),
    (AvatarState.speaking, 2.6, 0.8),
  ];

  /// Renders (or finds) the frames. Returns what the native bubble needs,
  /// or null when they cannot be made.
  static Future<Map<String, Object>?> ensure() async {
    try {
      final views = WidgetsBinding.instance.platformDispatcher.views;
      final dpr = views.isEmpty ? 2.5 : views.first.devicePixelRatio;
      final px = (orbDp * dpr).round().clamp(96, 200);
      final base = await getApplicationSupportDirectory();
      final dir = Directory('${base.path}/bubble_frames/v${version}_$px');
      final counts = {for (final (s, secs, _) in loops) s.name: (secs * fps).round()};
      final done = File('${dir.path}/done');
      if (!await done.exists()) {
        if (await dir.exists()) await dir.delete(recursive: true);
        await dir.create(recursive: true);
        for (final (state, secs, fade) in loops) {
          await _render(dir, state, px, secs, fade);
        }
        await done.writeAsString('ok');
        // Older versions/sizes are no longer needed.
        for (final e in dir.parent.listSync()) {
          if (e.path != dir.path) await e.delete(recursive: true);
        }
      }
      return {
        'dir': dir.path,
        'idle': counts[AvatarState.idle.name]!,
        'listening': counts[AvatarState.listening.name]!,
        'thinking': counts[AvatarState.thinking.name]!,
        'speaking': counts[AvatarState.speaking.name]!,
        'fps': fps,
      };
    } catch (_) {
      return null; // The bubble falls back to the app icon.
    }
  }

  static Future<void> _render(Directory dir, AvatarState state, int px, double secs, double fade) async {
    final visuals = state.visuals;
    final particles = AvatarParticle.generate(64);
    final geometry = AvatarGeometry();
    final clock = AvatarClock(visuals);
    final painter = RafaelAvatarPainter(clock: clock, geometry: geometry, particles: particles);
    final size = Size.square(px.toDouble());
    final rect = Offset.zero & size;

    void paintAt(Canvas canvas, double t, double opacity) {
      clock
        ..time = t
        ..rotation = t * visuals.rotationSpeed
        ..particlePhase = t * visuals.particleSpeed;
      if (opacity >= 1) {
        painter.paint(canvas, size);
      } else {
        canvas.saveLayer(rect, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
        painter.paint(canvas, size);
        canvas.restore();
      }
    }

    final n = (secs * fps).round();
    for (var i = 0; i < n; i++) {
      final t = i / fps;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder, rect);
      final w = ((t - (secs - fade)) / fade).clamp(0.0, 1.0);
      if (w <= 0) {
        paintAt(canvas, t, 1);
      } else {
        // Ends exactly where frame 0 begins.
        paintAt(canvas, t, 1 - w);
        paintAt(canvas, t - secs, w);
      }
      final image = await recorder.endRecording().toImage(px, px);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await File('${dir.path}/${state.name}_$i.png').writeAsBytes(png!.buffer.asUint8List());
    }
    clock.dispose();
  }
}
