import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../core/app_links.dart';
import '../tools/ui/source_chips.dart' show openLink;
import 'chat_models.dart';

/// "Report reply": users can flag offensive or harmful AI replies (Google
/// Play's generative-AI rule). Reports are kept on the phone and, if the
/// user agrees, emailed to the developer from their own email app.
class ReplyReports {
  static const _key = 'chat.reports';

  static const reasons = [
    'Offensive or hateful',
    'Sexual content',
    'Dangerous or harmful advice',
    'False or made-up information',
    'Other',
  ];

  static Future<void> save(ChatMessage reply, String reason, String note) async {
    final p = await SharedPreferences.getInstance();
    final list = p.getStringList(_key) ?? [];
    list.add(jsonEncode({
      'at': DateTime.now().toIso8601String(),
      'reason': reason,
      'note': note,
      'model': reply.modelName,
      'reply': reply.text.length > 2000 ? reply.text.substring(0, 2000) : reply.text,
    }));
    await p.setStringList(_key, list);
  }

  /// The report as an email to the developer (the user sends it).
  static Uri emailFor(ChatMessage reply, String reason, String note) {
    final text = reply.text.length > 1500 ? '${reply.text.substring(0, 1500)}…' : reply.text;
    return AppLinks.email(
      subject: 'RAPHAEL reply report: $reason',
      body: 'Reason: $reason\n'
          '${note.isEmpty ? '' : 'Details: $note\n'}'
          'Model: ${reply.modelName ?? 'unknown'}\n'
          'Date: ${reply.createdAt.toIso8601String()}\n\n'
          'Reported reply:\n$text\n',
    );
  }

  static Future<int> count() async =>
      ((await SharedPreferences.getInstance()).getStringList(_key) ?? const []).length;

  /// Asks why, then saves the report. True when reported.
  static Future<bool> ask(BuildContext context, ChatMessage reply) async {
    var reason = reasons.first;
    var send = true;
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          backgroundColor: RaphaelColors.surface,
          icon: const Icon(Icons.flag_outlined),
          title: const Text('Report this reply'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('AI replies can be wrong or inappropriate. What is the problem?',
                    style: TextStyle(fontSize: 13, color: RaphaelColors.textMuted)),
                RadioGroup<String>(
                  groupValue: reason,
                  onChanged: (v) => setState(() => reason = v ?? reason),
                  child: Column(
                    children: [
                      for (final r in reasons)
                        RadioListTile<String>(value: r, title: Text(r), dense: true, contentPadding: EdgeInsets.zero),
                    ],
                  ),
                ),
                TextField(
                  controller: note,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'Details (optional)'),
                ),
                CheckboxListTile(
                  value: send,
                  onChanged: (v) => setState(() => send = v ?? send),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Email this report to the developer'),
                  subtitle: const Text('Opens your email app with the reply and reason filled in.',
                      style: TextStyle(fontSize: 12, color: RaphaelColors.textMuted)),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Report')),
          ],
        ),
      ),
    );
    if (ok != true) return false;
    await save(reply, reason, note.text.trim());
    if (send && context.mounted) {
      await openLink(context, emailFor(reply, reason, note.text.trim()).toString());
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Thanks. The reply was reported.')));
    }
    return true;
  }
}
