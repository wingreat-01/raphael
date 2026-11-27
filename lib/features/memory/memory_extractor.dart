import '../ai/online/ai_service.dart';
import 'memory_models.dart';

/// A memory proposed by the extractor, before de-duplication.
class MemoryCandidate {
  const MemoryCandidate(this.kind, this.content);
  final MemoryKind kind;
  final String content;
}

/// Uses the AI service (as background work) to extract durable memories and
/// to summarize conversations. Few-shot examples keep the JSON format.
class MemoryExtractor {
  MemoryExtractor(this._ai);
  final AiService _ai;

  static final _system =
      'You extract long-term memories about the USER from their message. '
      'Save only facts the user states about themselves, their preferences, '
      'their projects or tasks, information they want kept for later, or '
      'instructions for how the assistant should behave. Never save questions, '
      "general knowledge, math, temporary details, or the assistant's answers. "
      'Write each memory as a short third-person sentence starting with '
      '"The user". At most 4 memories. Each "type" is one of: '
      '${MemoryKind.extractable.map((k) => k.name).join(', ')}. '
      'Reply with JSON only. If nothing qualifies, reply {"memories":[]}.';

  static const _examples = [
    ('I live in Cebu and I hate long explanations.',
        '{"memories":[{"type":"personal","content":"The user lives in Cebu."},'
        '{"type":"preference","content":"The user dislikes long explanations."}]}'),
    ('How far is the moon?', '{"memories":[]}'),
    ('From now on, reply in Tagalog. I am writing a novel called Ashfall.',
        '{"memories":[{"type":"instruction","content":"The user wants replies in Tagalog."},'
        '{"type":"project","content":"The user is writing a novel called Ashfall."}]}'),
    ("Remember that my wifi password is in the blue notebook. What's the weather like on Mars?",
        '{"memories":[{"type":"reference","content":"The user keeps their wifi password in the blue notebook."}]}'),
  ];

  /// Candidates from one user message, or null if no service answered.
  Future<List<MemoryCandidate>?> extract(String userMessage) async {
    final json = await _ai.json([
      AiMessage(AiRole.system, _system),
      for (final (q, a) in _examples) ...[
        AiMessage(AiRole.user, 'Message: "$q"'),
        AiMessage(AiRole.assistant, a),
      ],
      AiMessage(AiRole.user, 'Message: "${userMessage.replaceAll('"', "'")}"'),
    ], maxTokens: 300, background: true);
    if (json == null) return null;
    final out = <MemoryCandidate>[];
    for (final m in (json['memories'] as List? ?? const []).take(4)) {
      if (m is! Map) continue;
      final kind = MemoryKind.values.asNameMap()[m['type']];
      final content = (m['content'] as String? ?? '').trim();
      if (kind == null || !MemoryKind.extractable.contains(kind)) continue;
      if (content.length < 8 || content.length > 300) continue;
      out.add(MemoryCandidate(kind, content));
    }
    return out;
  }

  /// One- or two-sentence summary of a conversation, or null.
  Future<String?> summarize(String transcript) async {
    String text;
    try {
      text = (await _ai.complete(
        [
          const AiMessage(
            AiRole.system,
            'Summarize the conversation in at most two short sentences, '
            'in the third person ("The user asked about…"). Mention the '
            'topic and any decision or result. Do not add anything else.',
          ),
          AiMessage(AiRole.user, transcript),
        ],
        maxTokens: 120,
        temperature: 0.2,
        background: true,
      ))
          .trim();
    } on AiException {
      return null;
    }
    if (text.length < 15) return null;
    return text;
  }
}
