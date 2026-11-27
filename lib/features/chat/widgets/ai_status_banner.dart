import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../ai/online/ai_service.dart';
import '../../settings/ai_services_screen.dart';

/// Shown above the composer when chatting is not possible (no API key) or
/// the last reply failed (no internet, limits used up).
class AiStatusBanner extends StatelessWidget {
  const AiStatusBanner({super.key, required this.ai, this.chatError});

  final AiService ai;
  final String? chatError;

  @override
  Widget build(BuildContext context) {
    final (IconData? icon, Color? color, String? text, bool action) = !ai.isReady
        ? (Icons.key_rounded, RaphaelColors.cyan, 'Connect a free AI (Groq, Gemini or OpenRouter) to start chatting.', true)
        : chatError != null
            ? (Icons.error_outline_rounded, RaphaelColors.error, chatError, true)
            : (null, null, null, false);

    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      child: text == null
          ? const SizedBox(width: double.infinity)
          : Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
              decoration: BoxDecoration(
                color: RaphaelColors.surface.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: color!.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: 10),
                  Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
                  if (action)
                    TextButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => const AiServicesScreen()),
                      ),
                      child: Text(ai.isReady ? 'AI services' : 'Set up'),
                    ),
                ],
              ),
            ),
    );
  }
}
