import 'package:flutter/material.dart';

import '../../app/services.dart';
import '../../app/theme.dart';

/// Small pill showing which online AI service answers next.
class AiIndicator extends StatelessWidget {
  const AiIndicator({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final s = AppServices.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([s.ai, s.keys]),
      builder: (context, _) {
        final next = s.ai.nextProvider;
        final (label, tip, color) = !s.ai.isReady
            ? ('NO KEY', 'Add an API key in Settings → AI services', Colors.amber)
            : next == null
                ? ('RESTING', 'All AI services reached their limits for now', Colors.amber)
                : (next.label.toUpperCase(), 'Online: replies come from ${next.label}',
                    RaphaelColors.success);
        return Tooltip(
          message: tip,
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: color.withValues(alpha: 0.4)),
              color: color.withValues(alpha: 0.08),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color,
                    boxShadow: [BoxShadow(color: color.withValues(alpha: 0.7), blurRadius: 6)],
                  ),
                ),
                if (!compact) ...[
                  const SizedBox(width: 8),
                  Text(label, style: TextStyle(fontSize: 11, letterSpacing: 2, color: color)),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
