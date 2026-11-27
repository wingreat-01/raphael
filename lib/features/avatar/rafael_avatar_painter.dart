import 'dart:math' as math;

import 'package:flutter/animation.dart' show Curves;
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter/rendering.dart';

import 'avatar_state.dart';

const double _tau = math.pi * 2;

/// Mutable animation clock shared between the avatar state and its painter.
/// Notifying it triggers a repaint without rebuilding any widgets.
class AvatarClock extends ChangeNotifier {
  AvatarClock(this.visuals);

  AvatarVisuals visuals;
  double time = 0;
  double rotation = 0;
  double particlePhase = 0;

  /// Optional real audio level (0..1). When null, speaking uses a procedural
  /// waveform for visual purposes only.
  double? audioLevel;

  void tick() => notifyListeners();
}

/// Bokeh / sparkle seed, generated once.
class AvatarParticle {
  const AvatarParticle(this.angle, this.radius, this.speed, this.size, this.phase);
  final double angle;
  final double radius; // fraction of avatar radius
  final double speed;
  final double size;
  final double phase;

  static List<AvatarParticle> generate(int count, {int seed = 11}) {
    final rnd = math.Random(seed);
    return List.generate(
      count,
      (_) => AvatarParticle(
        rnd.nextDouble() * _tau,
        0.05 + math.sqrt(rnd.nextDouble()) * 0.64,
        (0.2 + rnd.nextDouble() * 0.8) * (rnd.nextBool() ? 1 : -1),
        0.4 + rnd.nextDouble() * 2.6,
        rnd.nextDouble() * _tau,
      ),
    );
  }
}

class AvatarRay {
  const AvatarRay(this.angle, this.length, this.width, this.phase);
  final double angle, length, width, phase;
}

/// Static geometry (rune band, rays), rebuilt only when the radius changes.
class AvatarGeometry {
  double _radius = -1;
  late Path runes;
  late List<AvatarRay> rays;

  static const double runeInner = 0.735;
  static const double runeOuter = 0.935;

  void ensure(double r) {
    if (r == _radius) return;
    _radius = r;
    final rnd = math.Random(7);

    // Blackletter-like procedural glyphs, upright with tops facing outward.
    runes = Path();
    const glyphCount = 54;
    final mid = r * (runeInner + runeOuter) / 2;
    final h = r * (runeOuter - runeInner) * 0.36; // half height (radial)
    final w = mid * _tau / glyphCount * 0.36; // half width (tangential)
    for (var i = 0; i < glyphCount; i++) {
      final a = (i + 0.5) / glyphCount * _tau;
      final ca = math.cos(a), sa = math.sin(a);
      // u: tangential (-1..1), v: radial (-1 inner .. 1 outer)
      void line(double u0, double v0, double u1, double v1) {
        runes
          ..moveTo((mid + v0 * h) * ca - u0 * w * sa,
              (mid + v0 * h) * sa + u0 * w * ca)
          ..lineTo((mid + v1 * h) * ca - u1 * w * sa,
              (mid + v1 * h) * sa + u1 * w * ca);
      }

      final stems = 1 + rnd.nextInt(3);
      final xs = switch (stems) {
        1 => const [0.0],
        2 => const [-0.55, 0.55],
        _ => const [-0.8, 0.0, 0.8],
      };
      for (final x in xs) {
        final top = rnd.nextDouble() < 0.18 ? 1.35 : 0.8;
        final bottom = rnd.nextDouble() < 0.12 ? -1.3 : -0.8;
        line(x, bottom, x, top);
        // Diamond serif on top, angled foot below.
        line(x - 0.22, top - 0.18, x, top + 0.12);
        line(x, top + 0.12, x + 0.22, top - 0.18);
        line(x, bottom, x + 0.28, bottom - 0.16);
      }
      final extras = 1 + rnd.nextInt(2);
      for (var e = 0; e < extras; e++) {
        switch (rnd.nextInt(4)) {
          case 0:
            line(xs.first, 0.85, xs.last + 0.3, 0.85); // top bar
          case 1:
            line(xs.first - 0.3, 0.0, xs.last + 0.3, 0.0); // mid bar
          case 2:
            line(xs.first, 0.6, xs.last + 0.35, -0.6); // diagonal
          default:
            line(xs.last, -0.8, xs.last + 0.45, -0.45); // tail
        }
      }
    }

    rays = List.generate(56, (i) {
      final jitter = (rnd.nextDouble() - 0.5) * 0.12;
      return AvatarRay(
        i / 56 * _tau + jitter,
        0.55 + rnd.nextDouble() * 0.45,
        0.3 + rnd.nextDouble() * 0.9,
        rnd.nextDouble() * _tau,
      );
    });
  }
}

/// Paints RAPHAEL's holographic orb, modelled on the reference:
/// tinted disc with bokeh, outer rune band, light rays, glowing polygonal
/// ring and starburst core. State overlays are layered on top.
class RafaelAvatarPainter extends CustomPainter {
  RafaelAvatarPainter({
    required this.clock,
    required this.geometry,
    required this.particles,
  }) : super(repaint: clock);

  final AvatarClock clock;
  final AvatarGeometry geometry;
  final List<AvatarParticle> particles;

  static const _white = Color(0xFFFFFFFF);
  static const _clear = Color(0x00000000);

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2;
    if (r <= 0) return;
    final v = clock.visuals;
    final t = clock.time;
    final rot = clock.rotation;
    final detailed = r >= 48;
    geometry.ensure(r);

    // Error glitch: deterministic jitter + flicker per time bucket.
    var flicker = 1.0;
    var jitter = Offset.zero;
    if (v.glitch > 0.01) {
      final bucket = (t * 14).floor();
      final h1 = _hash(bucket), h2 = _hash(bucket + 97);
      if (h1 > 0.72) {
        jitter = Offset((h2 - 0.5) * r * 0.05, (h1 - 0.86) * r * 0.03) *
            v.glitch;
      }
      if (h2 > 0.8) flicker = 1 - 0.4 * v.glitch;
    }

    Color pc(double a) =>
        v.primary.withValues(alpha: (a * flicker).clamp(0.0, 1.0));
    Color sc(double a) =>
        v.secondary.withValues(alpha: (a * flicker).clamp(0.0, 1.0));
    Color wc(double a) => _white.withValues(alpha: (a * flicker).clamp(0.0, 1.0));

    final pulseWave = math.sin(t * v.pulseFreq * _tau);
    final pulse = 1 + v.pulseAmp * pulseWave;
    final ci = v.coreIntensity;
    final glowSigma = r * 0.03;

    canvas.save();
    canvas.translate(size.width / 2 + jitter.dx, size.height / 2 + jitter.dy);
    final disc = Rect.fromCircle(center: Offset.zero, radius: r);

    // ---- Outer aura + disc body ----
    canvas.drawCircle(
      Offset.zero,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [
            pc(0.5 * ci),
            sc(0.32 * ci),
            Color.lerp(const Color(0xFF0D0703), v.secondary, 0.28)!,
            const Color(0xFF080402),
            Color.lerp(const Color(0xFF080402), v.primary, 0.3)!,
          ],
          stops: const [0.0, 0.3, 0.55, 0.88, 1.0],
        ).createShader(disc),
    );

    canvas.save();
    canvas.clipPath(Path()..addOval(disc));

    // ---- Bokeh + sparkles ----
    if (detailed) {
      final soft = Paint();
      final spark = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = r * 0.004;
      for (final p in particles) {
        final a = p.angle + clock.particlePhase * p.speed * 0.4;
        final rr = r * p.radius + math.sin(t * p.speed + p.phase) * r * 0.015;
        final o = Offset(math.cos(a) * rr, math.sin(a) * rr);
        final tw = 0.5 + 0.5 * math.sin(t * 1.8 * p.speed.abs() + p.phase);
        if (p.size < 0.75) {
          // Four-point twinkle.
          final l = r * 0.025 * (0.4 + tw);
          spark.color = wc(0.85 * tw);
          canvas
            ..drawLine(o.translate(-l, 0), o.translate(l, 0), spark)
            ..drawLine(o.translate(0, -l), o.translate(0, l), spark);
        } else {
          // Out-of-focus light: halo + brighter centre (cheap fake blur).
          final s = r * 0.014 * p.size;
          final col = p.size > 1.8 ? v.secondary : v.primary;
          soft.color = col.withValues(alpha: (0.10 + 0.14 * tw) * flicker);
          canvas.drawCircle(o, s * 1.6, soft);
          soft.color = col.withValues(alpha: (0.16 + 0.22 * tw) * flicker);
          canvas.drawCircle(o, s, soft);
        }
      }
    }

    // ---- Light rays from the core to the rim ----
    _rotated(canvas, -rot * 0.18, () {
      final rays = Path();
      final rayCount = detailed ? geometry.rays.length : 16;
      for (var i = 0; i < rayCount; i++) {
        final ray = geometry.rays[i];
        final f = 0.65 + 0.35 * math.sin(t * 1.3 + ray.phase);
        final len = r * ray.length * f * pulse;
        rays
          ..moveTo(0, 0)
          ..lineTo(math.cos(ray.angle) * len, math.sin(ray.angle) * len);
      }
      canvas.drawPath(
        rays,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.0075
          ..shader = RadialGradient(
            colors: [wc(ci), pc(0.7 * ci), pc(0.0)],
            stops: const [0.0, 0.45, 1.0],
          ).createShader(disc),
      );
    });

    // ---- Rune band ----
    final bandPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.006
      ..color = pc(0.7);
    canvas.drawCircle(Offset.zero, r * 0.972, bandPaint);
    canvas.drawCircle(Offset.zero, r * AvatarGeometry.runeInner - r * 0.01,
        bandPaint..color = pc(0.55));
    canvas.drawCircle(Offset.zero, r * 0.69, bandPaint..color = pc(0.25));
    if (detailed) {
      _rotated(canvas, rot * 0.08, () {
        canvas.drawPath(
          geometry.runes,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = r * 0.026
            ..color = pc(0.45)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.012),
        );
        canvas.drawPath(
          geometry.runes,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = r * 0.0105
            ..color = Color.lerp(v.primary, _white, 0.18)!
                .withValues(alpha: 0.9 * flicker),
        );
      });
    }

    canvas.restore(); // clip

    // ---- State overlays ----
    if (v.ripple > 0.01) _paintRipple(canvas, r, t, v, pc);
    if (v.progress > 0.01) _paintProgress(canvas, r, t, v, pc);
    if (v.wave > 0.01) _paintWave(canvas, r, t, v, pc);
    if (v.scan > 0.01) _paintScan(canvas, r, t, v);

    // ---- Glowing polygonal ring ----
    final ring = _polygonRing(r * 0.42 * pulse, t, rot, v.glitch);
    canvas.drawPath(
      ring,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.12
        ..color = pc(0.6 * ci)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, glowSigma),
    );
    canvas.drawPath(
      ring,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = r * 0.036
        ..color = Color.lerp(v.primary, _white, 0.55)!
            .withValues(alpha: 0.95 * flicker),
    );

    // ---- Starburst core ----
    final coreR = r * 0.44 * (1 + v.pulseAmp * 1.6 * pulseWave);
    canvas.drawCircle(
      Offset.zero,
      coreR,
      Paint()
        ..shader = RadialGradient(
          colors: [wc(ci), wc(0.85 * ci), pc(0.55 * ci), _clear],
          stops: const [0.0, 0.14, 0.42, 1.0],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: coreR)),
    );
    _rotated(canvas, rot * 0.25, () {
      final star = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = r * 0.008
        ..color = wc(0.8 * ci);
      for (var k = 0; k < 8; k++) {
        final a = k / 8 * _tau;
        final len = r * (k.isEven ? 0.2 : 0.11) * (0.85 + 0.15 * pulseWave);
        canvas.drawLine(
            Offset.zero, Offset(math.cos(a) * len, math.sin(a) * len), star);
      }
    });

    canvas.restore();
  }

  /// Slightly irregular, breathing polygon (as in the reference).
  Path _polygonRing(double radius, double t, double rot, double glitch) {
    const sides = 14;
    final path = Path();
    for (var i = 0; i <= sides; i++) {
      final k = i % sides;
      final a = k / sides * _tau + rot * 0.3;
      final wobble = 1 +
          0.025 * math.sin(t * 1.7 + k * 1.9) +
          glitch * 0.06 * (_hash(k + (t * 10).floor()) - 0.5);
      final p = Offset(math.cos(a), math.sin(a)) * radius * wobble;
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  void _paintRipple(Canvas canvas, double r, double t, AvatarVisuals v,
      Color Function(double) pc) {
    // With a real microphone level, the rings swell and brighten as the
    // user speaks; without one they pulse at a steady rate.
    final level = clock.audioLevel;
    final gain = level == null ? 1.0 : 0.45 + 1.1 * level;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.01 * (level == null ? 1 : 1 + 1.5 * level);
    for (var i = 0; i < 3; i++) {
      final p = (t * 0.55 + i / 3) % 1.0;
      paint.color = pc((1 - p) * 0.7 * v.ripple * gain);
      canvas.drawCircle(Offset.zero, r * (0.42 + 0.58 * p), paint);
    }
  }

  void _paintScan(Canvas canvas, double r, double t, AvatarVisuals v) {
    void arc(double radius, double angle, double sweep, bool reverse) {
      final rect = Rect.fromCircle(center: Offset.zero, radius: radius);
      final head = Color.lerp(v.primary, _white, 0.3)!
          .withValues(alpha: 0.95 * v.scan);
      _rotated(canvas, angle, () {
        canvas.drawArc(
          rect,
          0,
          sweep,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = r * 0.018
            ..shader = SweepGradient(
              endAngle: sweep,
              colors: reverse ? [head, _clear] : [_clear, head],
            ).createShader(rect),
        );
      });
    }

    arc(r * 0.56, t * 3.4, 1.5, false);
    arc(r * 0.56, t * 3.4 + math.pi, 1.5, false);
    arc(r * 0.62, -t * 2.3, 1.1, true);
  }

  void _paintProgress(Canvas canvas, double r, double t, AvatarVisuals v,
      Color Function(double) pc) {
    final p = (t * 0.35) % 1.0;
    final eased = Curves.easeInOutCubic.transform(p);
    // Sweeping arc inside the rune band's inner border.
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: r * 0.69),
      -math.pi / 2,
      eased * _tau,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.014
        ..strokeCap = StrokeCap.round
        ..color = pc(0.95 * v.progress * (1 - p * 0.4)),
    );
    // Highlight travelling through the rune band.
    final band = Rect.fromCircle(
      center: Offset.zero,
      radius: r * (AvatarGeometry.runeInner + AvatarGeometry.runeOuter) / 2,
    );
    canvas.drawArc(
      band,
      t * 2.2,
      0.7,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.2
        ..color = pc(0.16 * v.progress)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.03),
    );
  }

  void _paintWave(Canvas canvas, double r, double t, AvatarVisuals v,
      Color Function(double) pc) {
    const bars = 72;
    final level = clock.audioLevel ?? 1.0;
    final path = Path();
    for (var i = 0; i < bars; i++) {
      final j = math.min(i, bars - i).toDouble(); // mirror symmetry
      final n = (0.5 + 0.5 * math.sin(t * 7.0 + j * 0.62)) *
          (0.55 + 0.45 * math.sin(t * 3.3 + j * 0.27));
      final len = r * 0.17 * v.wave * (0.1 + 0.9 * n * level);
      final a = i / bars * _tau - math.pi / 2;
      final r0 = r * 0.47;
      path
        ..moveTo(math.cos(a) * r0, math.sin(a) * r0)
        ..lineTo(math.cos(a) * (r0 + len), math.sin(a) * (r0 + len));
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = r * 0.012
        ..color = pc(0.9 * v.wave),
    );
  }

  static void _rotated(Canvas canvas, double angle, void Function() draw) {
    canvas.save();
    canvas.rotate(angle);
    draw();
    canvas.restore();
  }

  static double _hash(int n) {
    final x = math.sin(n * 12.9898) * 43758.5453;
    return x - x.floorToDouble();
  }

  @override
  bool shouldRepaint(RafaelAvatarPainter old) =>
      old.clock != clock || old.geometry != geometry;
}
