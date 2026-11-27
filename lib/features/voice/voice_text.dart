/// Converts a Markdown reply into plain text suitable for speech.
String speakableText(String markdown) {
  var t = markdown;
  t = t.replaceAll(RegExp(r'```[\s\S]*?(```|$)'), ' (code omitted) ');
  t = t.replaceAllMapped(RegExp(r'`([^`]*)`'), (m) => m[1]!);
  t = t.replaceAllMapped(RegExp(r'!\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!);
  t = t.replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!);
  t = t.replaceAll(RegExp(r'^\s{0,3}#{1,6}\s*', multiLine: true), '');
  t = t.replaceAll(RegExp(r'^\s*>\s?', multiLine: true), '');
  t = t.replaceAll(RegExp(r'^\s*([-*+]|\d+[.)])\s+', multiLine: true), '');
  t = t.replaceAll(RegExp(r'^\s*\|?[-:| ]{3,}\|?\s*$', multiLine: true), '');
  t = t.replaceAll('|', ', ');
  t = t.replaceAll(RegExp(r'(\*\*|__|\*|_|~~)'), '');
  t = t.replaceAll(RegExp(r'[ \t]+'), ' ');
  t = t.replaceAll(RegExp(r'\n{2,}'), '\n');
  t = t.replaceAll(RegExp(r'(\s*\(code omitted\)\s*)+'), ' (code omitted) ');
  return spellNumbers(t.trim());
}

/// Splits text that is still streaming into finished sentences.
///
/// Returns the sentences complete in `text.substring(from)` and the index
/// up to which text has been consumed. Call again with that index as more
/// text arrives; pass [flush] at the end to take the remainder. Code blocks
/// are kept whole and an unfinished one is never cut.
(List<String>, int) takeSentences(String text, int from, {bool flush = false}) {
  // The final reply can be shorter than what streamed (trailing whitespace
  // is trimmed when it completes).
  if (from > text.length) from = text.length;
  // Ranges covered by fenced code blocks (an open one runs to the end).
  final fences = '```'.allMatches(text).map((m) => m.start).toList();
  final blocks = <(int, int)>[];
  for (var i = 0; i < fences.length; i += 2) {
    blocks.add((fences[i], i + 1 < fences.length ? fences[i + 1] + 3 : text.length + 1));
  }
  bool insideBlock(int pos) => blocks.any((b) => pos > b.$1 && pos < b.$2);

  final out = <String>[];
  var start = from;
  final end = RegExp(r'([.!?…]+["”’)\]]?\s+)|(\n+)');
  for (final m in end.allMatches(text, from)) {
    if (insideBlock(m.start)) continue;
    final s = text.substring(start, m.end).trim();
    // Keep very short fragments ("e.g.", "1.") attached to the next part.
    if (s.length >= 12 || m.group(2) != null) {
      if (s.isNotEmpty) out.add(s);
      start = m.end;
    }
  }
  if (flush) {
    final rest = text.substring(start).trim();
    if (rest.isNotEmpty) out.add(rest);
    start = text.length;
  }
  return (out, start);
}

const _ones = [
  'zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight',
  'nine', 'ten', 'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen',
  'sixteen', 'seventeen', 'eighteen', 'nineteen',
];
const _tens = [
  '', '', 'twenty', 'thirty', 'forty', 'fifty', 'sixty', 'seventy',
  'eighty', 'ninety',
];

/// English words for 0 <= n < 1e12.
String numberToWords(int n) {
  if (n < 20) return _ones[n];
  if (n < 100) {
    return n % 10 == 0 ? _tens[n ~/ 10] : '${_tens[n ~/ 10]} ${_ones[n % 10]}';
  }
  if (n < 1000) {
    final rest = n % 100;
    return '${_ones[n ~/ 100]} hundred${rest == 0 ? '' : ' ${numberToWords(rest)}'}';
  }
  for (final (size, name) in [
    (1000000000, 'billion'),
    (1000000, 'million'),
    (1000, 'thousand'),
  ]) {
    if (n >= size) {
      final rest = n % size;
      return '${numberToWords(n ~/ size)} $name'
          '${rest == 0 ? '' : ' ${numberToWords(rest)}'}';
    }
  }
  return '$n';
}

/// Spells out numbers so the pronunciation dictionary can read them:
/// "3.5" -> "three point five", "1,200" -> "one thousand two hundred",
/// "40%" -> "forty percent".
String spellNumbers(String text) {
  return text.replaceAllMapped(
    RegExp(r'(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d+))?(%?)'),
    (m) {
      final whole = int.tryParse(m[1]!.replaceAll(',', ''));
      if (whole == null || whole >= 1000000000000) return m[0]!;
      final buf = StringBuffer(numberToWords(whole));
      if (m[2] != null) {
        buf.write(' point');
        for (final d in m[2]!.split('')) {
          buf.write(' ${_ones[int.parse(d)]}');
        }
      }
      if (m[3]!.isNotEmpty) buf.write(' percent');
      return buf.toString();
    },
  );
}
