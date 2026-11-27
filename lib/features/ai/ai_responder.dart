import 'package:flutter/foundation.dart';

import '../chat/assistant_responder.dart';
import '../chat/chat_models.dart';
import '../memory/memory_service.dart';
import 'ai_settings.dart';
import 'online/ai_service.dart';
import 'persona.dart';

/// RAPHAEL's replies: persona + memory + chat history, answered by the
/// online AI service.
class AiResponder implements AssistantResponder {
  AiResponder(this._ai, this._settings, {this._memory, this._document});

  final AiService _ai;
  final ValueListenable<AiSettings> _settings;
  final MemoryService? _memory;

  /// Name and text of the document the user has open, if any.
  final (String, String)? Function()? _document;

  /// Document text sent per message.
  static const documentExcerptChars = 12000;

  @override
  bool get isReady => _ai.isReady;

  @override
  void cancel() => _ai.cancel();

  @override
  String? get modelName {
    final r = _ai.lastReply;
    return r == null ? _ai.nextProvider?.label : '${r.provider.label} · ${_shortModel(r.model)}';
  }

  static String _shortModel(String m) => m.split('/').last.replaceAll(':free', '');

  @override
  Stream<String> respond(List<ChatMessage> history, {String? toolNote, String? toolGuidance}) async* {
    final settings = _settings.value;
    final latest = history.lastWhere(
      (m) => m.role == ChatRole.user,
      orElse: () => history.last,
    );
    final memory = settings.memoryEnabled && _memory != null
        ? await _memory.contextFor(latest.text)
        : null;
    var system = RaphaelPersona.systemPrompt(
      addressAsMaster: settings.addressAsMaster,
      memory: memory,
    );
    final doc = _document?.call();
    if (doc != null) {
      final (name, text) = doc;
      final excerpt = text.length > documentExcerptChars
          ? '${text.substring(0, documentExcerptChars)}\n[…document continues…]'
          : text;
      system += '\n\nThe user has opened the document "$name". Use it to answer '
          'questions about it. If the answer is not in this excerpt, say so.\n'
          '<document>\n$excerpt\n</document>';
    }
    if (toolNote != null && toolGuidance != null) {
      system += '\n\n$toolGuidance\n<results>\n$toolNote\n</results>';
    } else if (toolNote != null) {
      system += '\n\nYou just used a tool for the user\'s latest message. Its '
          'result is correct and final:\n$toolNote\nTell the user the result in '
          'one or two sentences. Use the exact numbers and dates from the '
          'result; do not recalculate or change them.';
    }
    yield* _ai.chat(buildContext(
      system: system,
      history: history,
      historyTokens: AiSettings.historyTokens,
    ));
  }

  /// Rough token count (about 4 characters per token for English).
  static int estimateTokens(String text) => (text.length / 4).ceil() + 4;

  /// System prompt plus the newest messages within [historyTokens]. The
  /// latest message is always included.
  @visibleForTesting
  static List<AiMessage> buildContext({
    required String system,
    required List<ChatMessage> history,
    required int historyTokens,
  }) {
    var used = 0;
    final kept = <ChatMessage>[];
    for (var i = history.length - 1; i >= 0; i--) {
      final m = history[i];
      if (m.text.trim().isEmpty) continue;
      final cost = estimateTokens(m.text);
      if (kept.isNotEmpty && used + cost > historyTokens) break;
      used += cost;
      kept.add(m);
    }
    // Services expect the conversation to start with a user turn.
    while (kept.isNotEmpty && kept.last.role != ChatRole.user) {
      kept.removeLast();
    }
    return [
      AiMessage(AiRole.system, system),
      for (final m in kept.reversed)
        AiMessage(
          m.role == ChatRole.user ? AiRole.user : AiRole.assistant,
          m.tool == null ? m.text : '${m.text}\n${toolFact(m.tool!)}',
        ),
    ];
  }

  /// What a tool card really did, for the model (it must not claim more).
  @visibleForTesting
  static String toolFact(ToolCallRecord t) {
    final what = '${t.title}${t.detail == null ? '' : ': ${t.detail}'}';
    final fact = switch (t.status) {
      ToolCallStatus.pending => '[$what — waiting for the user to tap Confirm. NOT done yet.]',
      ToolCallStatus.done => '[$what — done. Result: ${t.result ?? 'ok'}]',
      ToolCallStatus.failed => '[$what — failed: ${t.result ?? 'unknown error'}. Nothing was done.]',
      ToolCallStatus.cancelled => '[$what — cancelled. Nothing was done.]',
    };
    return t.tool == 'call_contact' ? hidePhoneNumbers(fact) : fact;
  }
}

/// Contact numbers stay on the phone: replaced before text reaches the AI.
String hidePhoneNumbers(String s) =>
    s.replaceAll(RegExp(r'\+?\d[\d\s()-]{5,}\d'), '(number hidden)');
