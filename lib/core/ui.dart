import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../features/avatar/avatar_state.dart';

/// Static dark navy backdrop with a soft central glow. No animation (cheap).
class HoloBackground extends StatelessWidget {
  const HoloBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0, -0.2),
          radius: 1.1,
          colors: [Color(0xFF0B1A33), RaphaelColors.navy, RaphaelColors.void_],
          stops: [0, 0.5, 1],
        ),
      ),
      child: child,
    );
  }
}

/// Translucent panel with a thin cyan edge.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = 18,
    this.glow = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: RaphaelColors.surface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: RaphaelColors.stroke),
        boxShadow: glow
            ? [
                BoxShadow(
                  color: RaphaelColors.cyan.withValues(alpha: 0.12),
                  blurRadius: 24,
                ),
              ]
            : null,
      ),
      // Transparent Material so ListTile ink/selection render inside panels.
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

/// Animated status caption shown beneath the avatar.
class AvatarStatusText extends StatelessWidget {
  const AvatarStatusText({super.key, required this.state, this.large = false});
  final AvatarState state;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final color = state.visuals.primary;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: Text(
        state.label.toUpperCase(),
        key: ValueKey(state),
        style: TextStyle(
          color: color,
          fontSize: large ? 15 : 12,
          letterSpacing: large ? 6 : 4,
          fontWeight: FontWeight.w300,
          shadows: [Shadow(color: color.withValues(alpha: 0.6), blurRadius: 12)],
        ),
      ),
    );
  }
}

/// Section label used in settings and placeholders.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 24, 4, 10),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(
          color: RaphaelColors.cyan,
          fontSize: 11,
          letterSpacing: 3,
        ),
      ),
    );
  }
}

/// Empty-state layout for screens not yet implemented.
class PlaceholderScreen extends StatelessWidget {
  const PlaceholderScreen({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: GlassPanel(
            padding: const EdgeInsets.all(32),
            glow: true,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 44, color: RaphaelColors.cyan),
                const SizedBox(height: 16),
                Text(title, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: RaphaelColors.textMuted, height: 1.5),
                ),
                const SizedBox(height: 16),
                const Text(
                  'AVAILABLE IN A LATER PHASE',
                  style: TextStyle(
                    fontSize: 10,
                    letterSpacing: 2.5,
                    color: RaphaelColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
