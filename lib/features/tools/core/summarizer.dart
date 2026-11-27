import '../../ai/online/ai_service.dart';

/// Summarizes text with the AI service. Very long text is split into
/// pieces, summarized one by one, then combined.
class LlmSummarizer {
  LlmSummarizer(this._ai);
  final AiService _ai;

  /// Characters per piece. Online models have large contexts; pieces keep
  /// each request well inside free-tier token limits.
  static const chunkChars = 24000;
  static const maxChunks = 6;

  Future<String> summarize(String text) async {
    final chunks = _split(text.trim());
    if (chunks.length == 1) return _one(chunks.single, final_: true);
    final partial = <String>[];
    for (final c in chunks.take(maxChunks)) {
      partial.add(await _one(c, final_: false));
    }
    final note = chunks.length > maxChunks
        ? '\n\n(Only the first $maxChunks of ${chunks.length} parts were summarized.)'
        : '';
    return '${await _one(partial.join('\n'), final_: true)}$note';
  }

  Future<String> _one(String text, {required bool final_}) async => (await _ai.complete(
        [
          AiMessage(
            AiRole.system,
            final_
                ? 'Summarize the text in 3 to 5 short bullet points. Keep '
                    'names, numbers and decisions exact. Do not add anything '
                    'that is not in the text.'
                : 'Summarize this part of a longer text in 2 or 3 sentences. '
                    'Keep names and numbers exact.',
          ),
          AiMessage(AiRole.user, text),
        ],
        maxTokens: 400,
        temperature: 0.2,
      ))
          .trim();

  static List<String> _split(String text) {
    if (text.length <= chunkChars) return [text];
    final out = <String>[];
    var start = 0;
    while (start < text.length) {
      var end = (start + chunkChars).clamp(0, text.length);
      if (end < text.length) {
        // Prefer to cut at a paragraph or sentence boundary.
        final para = text.lastIndexOf('\n', end);
        final sent = text.lastIndexOf('. ', end);
        final cut = para > start + chunkChars ~/ 2 ? para : (sent > start + chunkChars ~/ 2 ? sent + 1 : end);
        end = cut;
      }
      out.add(text.substring(start, end).trim());
      start = end;
    }
    return out.where((c) => c.isNotEmpty).toList();
  }
}
