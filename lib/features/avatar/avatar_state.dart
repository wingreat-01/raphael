import 'dart:ui' show Color, lerpDouble;

import '../../app/theme.dart';

/// Visual states of the RAPHAEL avatar.
enum AvatarState {
  idle('Standing by'),
  listening('Listening'),
  thinking('Analyzing'),
  speaking('Responding'),
  processing('Processing'),
  error('Error');

  const AvatarState(this.label);

  /// Human-readable status shown beneath the avatar.
  final String label;

  AvatarVisuals get visuals => switch (this) {
        AvatarState.idle => const AvatarVisuals(
            primary: RaphaelColors.gold,
            secondary: RaphaelColors.amber,
            rotationSpeed: 0.25,
            pulseAmp: 0.025,
            pulseFreq: 0.35,
            coreIntensity: 0.75,
            particleSpeed: 0.4,
          ),
        AvatarState.listening => const AvatarVisuals(
            primary: Color(0xFFFFD66B),
            secondary: Color(0xFFFFB02E),
            rotationSpeed: 0.45,
            pulseAmp: 0.02,
            pulseFreq: 0.6,
            coreIntensity: 0.9,
            particleSpeed: 0.7,
            ripple: 1,
          ),
        AvatarState.thinking => const AvatarVisuals(
            primary: Color(0xFFFFE6A3),
            secondary: Color(0xFFE0761C),
            rotationSpeed: 1.4,
            pulseAmp: 0.015,
            pulseFreq: 1.2,
            coreIntensity: 0.8,
            particleSpeed: 1.4,
            scan: 1,
          ),
        AvatarState.speaking => const AvatarVisuals(
            primary: RaphaelColors.gold,
            secondary: Color(0xFFFF9A2E),
            rotationSpeed: 0.55,
            pulseAmp: 0.03,
            pulseFreq: 1.6,
            coreIntensity: 1,
            particleSpeed: 0.9,
            wave: 1,
          ),
        AvatarState.processing => const AvatarVisuals(
            primary: Color(0xFFF5B83D),
            secondary: Color(0xFFD9781C),
            rotationSpeed: 0.9,
            pulseAmp: 0.012,
            pulseFreq: 0.9,
            coreIntensity: 0.85,
            particleSpeed: 1.1,
            progress: 1,
          ),
        AvatarState.error => const AvatarVisuals(
            primary: RaphaelColors.error,
            secondary: Color(0xFFFF8A5C),
            rotationSpeed: 0.1,
            pulseAmp: 0.04,
            pulseFreq: 0.8,
            coreIntensity: 0.55,
            particleSpeed: 0.2,
            glitch: 1,
          ),
      };
}

/// Interpolatable parameters that drive [RafaelAvatarPainter].
///
/// Each state maps to one of these; transitions lerp between them so the
/// avatar morphs smoothly instead of snapping.
class AvatarVisuals {
  const AvatarVisuals({
    required this.primary,
    required this.secondary,
    required this.rotationSpeed,
    required this.pulseAmp,
    required this.pulseFreq,
    required this.coreIntensity,
    required this.particleSpeed,
    this.ripple = 0,
    this.scan = 0,
    this.wave = 0,
    this.progress = 0,
    this.glitch = 0,
  });

  final Color primary;
  final Color secondary;
  final double rotationSpeed;
  final double pulseAmp;
  final double pulseFreq;
  final double coreIntensity;
  final double particleSpeed;

  /// Overlay weights (0..1) for state-specific effects.
  final double ripple; // listening: expanding sound rings
  final double scan; // thinking: fast orbiting scan arcs
  final double wave; // speaking: radial voice waveform
  final double progress; // processing: sweeping progress arc
  final double glitch; // error: jitter and broken rings

  static AvatarVisuals lerp(AvatarVisuals a, AvatarVisuals b, double t) {
    double l(double x, double y) => lerpDouble(x, y, t)!;
    return AvatarVisuals(
      primary: Color.lerp(a.primary, b.primary, t)!,
      secondary: Color.lerp(a.secondary, b.secondary, t)!,
      rotationSpeed: l(a.rotationSpeed, b.rotationSpeed),
      pulseAmp: l(a.pulseAmp, b.pulseAmp),
      pulseFreq: l(a.pulseFreq, b.pulseFreq),
      coreIntensity: l(a.coreIntensity, b.coreIntensity),
      particleSpeed: l(a.particleSpeed, b.particleSpeed),
      ripple: l(a.ripple, b.ripple),
      scan: l(a.scan, b.scan),
      wave: l(a.wave, b.wave),
      progress: l(a.progress, b.progress),
      glitch: l(a.glitch, b.glitch),
    );
  }
}
