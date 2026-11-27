import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../chat/chat_models.dart';
import '../core/tools_catalog.dart';

/// Shows a tool RAPHAEL used: what was asked, the real outcome, and
/// Confirm / Cancel for actions waiting on the user.
class ToolCard extends StatelessWidget {
  const ToolCard({
    super.key,
    required this.record,
    this.onConfirm,
    this.onCancel,
  });

  final ToolCallRecord record;
  final VoidCallback? onConfirm;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final icon = allTools
            .where((t) => t.name == record.tool)
            .map((t) => t.icon)
            .firstOrNull ??
        Icons.build_outlined;
    final (label, color) = switch (record.status) {
      ToolCallStatus.pending => ('Needs your OK', Colors.amber),
      ToolCallStatus.done => ('Done', RaphaelColors.success),
      ToolCallStatus.failed => ('Failed', RaphaelColors.error),
      ToolCallStatus.cancelled => ('Cancelled', RaphaelColors.textMuted),
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: const Color(0xFF071222),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: RaphaelColors.cyan),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  record.title.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 11,
                    letterSpacing: 2,
                    color: RaphaelColors.cyan,
                  ),
                ),
              ),
              Text(label, style: TextStyle(fontSize: 11, color: color)),
            ],
          ),
          if (record.detail != null) ...[
            const SizedBox(height: 6),
            Text(record.detail!, style: const TextStyle(fontSize: 14)),
          ],
          // Web results are shown as source chips under the answer instead.
          if (record.status != ToolCallStatus.pending &&
              record.result != null &&
              !(record.tool == 'web_search' && record.status == ToolCallStatus.done)) ...[
            const SizedBox(height: 6),
            Text(
              record.result!,
              style: TextStyle(
                fontSize: 13,
                color: record.status == ToolCallStatus.failed
                    ? RaphaelColors.error
                    : RaphaelColors.ice,
              ),
            ),
          ],
          if (record.status == ToolCallStatus.pending) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: onCancel, child: const Text('Cancel')),
                const SizedBox(width: 8),
                FilledButton(onPressed: onConfirm, child: const Text('Confirm')),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
