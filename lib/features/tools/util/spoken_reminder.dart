/// What RAPHAEL says when a reminder goes off, built only from the user's
/// own words (never rephrased by a model):
///   "call Mama"            -> "Master, it is time to call Mama."
///   "the FH line up"       -> "Master, a reminder: the FH line up."
///   "take my medicine"     -> "Master, it is time to take your medicine."
String spokenReminder(String text, {bool master = true}) {
  var t = text.trim().replaceAll(RegExp(r'[.!?]+$'), '').replaceAll(RegExp(r'\s+'), ' ');
  t = t.replaceFirst(RegExp(r'^(remind me (to|about)\s+|to\s+|about\s+)', caseSensitive: false), '');
  if (t.isEmpty) t = 'your reminder';
  t = _secondPerson(t);
  final first = t.split(' ').first.toLowerCase();
  final asTask = _verbs.contains(first);
  final body = asTask
      ? 'it is time to ${first + t.substring(first.length)}'
      : 'a reminder: $t';
  final sentence = master ? 'Master, $body' : '${body[0].toUpperCase()}${body.substring(1)}';
  return '$sentence.';
}

/// "my" -> "your", "me" -> "you", "I am" -> "you are" ...
String _secondPerson(String t) {
  const swaps = {
    'my': 'your',
    'mine': 'yours',
    'myself': 'yourself',
    'me': 'you',
    "i'm": "you're",
    'i': 'you',
    'am': 'are',
  };
  final words = t.split(' ');
  var hadI = false;
  for (var i = 0; i < words.length; i++) {
    final lower = words[i].toLowerCase();
    if (lower == 'am' && !hadI) continue; // "8 am" stays
    final swap = swaps[lower];
    if (swap == null) continue;
    if (lower == 'i' || lower == "i'm") hadI = true;
    words[i] = swap;
  }
  return words.join(' ');
}

/// Common first words of tasks ("call", "take", "submit" ...).
const _verbs = {
  'attend', 'bake', 'book', 'bring', 'buy', 'call', 'cancel', 'change', 'charge', 'check',
  'clean', 'close', 'collect', 'cook', 'do', 'drink', 'drive', 'eat', 'email', 'exercise',
  'feed', 'fetch', 'file', 'finish', 'fix', 'get', 'give', 'go', 'have', 'join', 'leave',
  'lock', 'mail', 'make', 'meet', 'message', 'move', 'open', 'order', 'pack', 'pay', 'pick',
  'post', 'prepare', 'print', 'put', 'read', 'renew', 'reply', 'rest', 'return', 'review',
  'schedule', 'send', 'set', 'sign', 'sleep', 'start', 'stop', 'stretch', 'study', 'submit',
  'take', 'talk', 'text', 'tell', 'turn', 'update', 'visit', 'wake', 'walk', 'wash', 'watch',
  'water', 'wear', 'write',
};
