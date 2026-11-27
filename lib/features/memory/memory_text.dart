import 'dart:math' as math;
import 'dart:typed_data';

const _stopWords = {
  'a', 'an', 'the', 'and', 'or', 'but', 'if', 'of', 'to', 'in', 'on', 'at',
  'for', 'with', 'by', 'from', 'about', 'as', 'is', 'are', 'was', 'were', 'be',
  'been', 'am', 'do', 'does', 'did', 'have', 'has', 'had', 'it', 'its', 'this',
  'that', 'these', 'those', 'i', 'me', 'my', 'mine', 'you', 'your', 'we', 'our',
  'they', 'their', 'he', 'she', 'his', 'her', 'them', 'what', 'which', 'who',
  'how', 'when', 'where', 'why', 'can', 'could', 'would', 'should', 'will',
  'so', 'not', 'no', 'yes', 'please', 'user', 'users', 'just', 'also', 'very',
  'there', 'here', 'than', 'then', 'some', 'any', 'all', 'more', 'most', 'into',
};

/// Lower-case words without punctuation or stop words, lightly stemmed.
List<String> keywords(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r"[^a-z0-9à-ÿ' ]"), ' ')
    .split(RegExp(r'\s+'))
    .map((w) => w.replaceAll("'s", '').replaceAll("'", ''))
    .where((w) => w.length > 1 && !_stopWords.contains(w))
    .map(_stem)
    .toList();

String _stem(String w) {
  for (final suffix in ['ing', 'ed', 'es', 's']) {
    if (w.length > suffix.length + 3 && w.endsWith(suffix)) {
      return w.substring(0, w.length - suffix.length);
    }
  }
  return w;
}

/// Normalized form for exact-duplicate checks.
String normalizeMemory(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9à-ÿ ]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Word-set overlap (0..1).
double jaccard(String a, String b) {
  final x = keywords(a).toSet(), y = keywords(b).toSet();
  if (x.isEmpty || y.isEmpty) return 0;
  return x.intersection(y).length / x.union(y).length;
}

/// Share of the query's keywords found in [doc] (0..1).
double keywordScore(List<String> query, String doc) {
  if (query.isEmpty) return 0;
  final d = keywords(doc).toSet();
  var hit = 0;
  for (final q in query.toSet()) {
    if (d.contains(q)) hit++;
  }
  return hit / math.min(query.toSet().length, 6);
}

/// Dot product of L2-normalized vectors (= cosine similarity).
double cosine(Float32List a, Float32List b) {
  if (a.length != b.length) return 0;
  var s = 0.0;
  for (var i = 0; i < a.length; i++) {
    s += a[i] * b[i];
  }
  return s;
}

/// Cheap filter: does this user message plausibly contain something worth
/// remembering? Avoids running the language model on every message.
bool worthExtracting(String message) {
  final t = message.toLowerCase().trim();
  if (t.split(RegExp(r'\s+')).length < 3) return false;
  final self = RegExp(
    r"\b(i am|i'm|im|i've|i have|i work|i live|i like|i love|i hate|i prefer|"
    r"i want|i need|i use|i study|i'm working|i am working|my|mine|call me|"
    r"remember|from now on|always|never|don't|do not|please stop|i usually)\b",
  );
  return self.hasMatch(t);
}
