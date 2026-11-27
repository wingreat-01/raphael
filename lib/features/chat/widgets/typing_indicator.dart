import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../avatar/rafael_avatar.dart';

/// Shown while RAPHAEL is processing the prompt, before the first token.
class TypingIndicator extends StatefulWidget {
  const TypingIndicator({super.key});

  @override
  State<TypingIndicator> createState() => _TypingIndicatorState();
}

class _TypingIndicatorState extends State<TypingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'RAPHAEL is thinking',
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.fromLTRB(10, 10, 16, 10),
          decoration: BoxDecoration(
            color: RaphaelColors.surface.withValues(alpha: 0.8),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomRight: Radius.circular(18),
              bottomLeft: Radius.circular(4),
            ),
            border: Border.all(color: RaphaelColors.stroke),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const RafaelAvatar(state: AvatarState.thinking, size: 26),
              const SizedBox(width: 10),
              const Text(
                'Analyzing',
                style: TextStyle(
                  fontSize: 12,
                  letterSpacing: 2,
                  color: RaphaelColors.textMuted,
                ),
              ),
              const SizedBox(width: 8),
              AnimatedBuilder(
                animation: _c,
                builder: (_, _) => Row(
                  children: [
                    for (var i = 0; i < 3; i++) _dot(i),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dot(int i) {
    final phase = (_c.value * 2 * math.pi) - i * 0.9;
    final t = (math.sin(phase) + 1) / 2;
    return Container(
      width: 6,
      height: 6,
      margin: const EdgeInsets.symmetric(horizontal: 2),
      transform: Matrix4.translationValues(0, -3 * t, 0),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Color.lerp(RaphaelColors.textMuted, RaphaelColors.gold, t),
      ),
    );
  }
}
