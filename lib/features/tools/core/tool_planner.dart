import '../../ai/online/ai_service.dart';
import 'tool.dart';

/// A request to run [tool] with raw (unvalidated) [args].
class ToolRequest {
  const ToolRequest(this.tool, this.args);
  final String tool;
  final Map<String, String> args;
}

/// Decides whether a message needs a tool.
abstract interface class ToolPlanner {
  /// [earlier]: an earlier request whose card is still waiting for
  /// confirmation; the message may change or complete it ("make it 1pm").
  Future<ToolRequest?> plan(String message, {String? earlier});
}

/// Deterministic shortcuts + a keyword gate + the AI model as router.
class LlmToolPlanner implements ToolPlanner {
  LlmToolPlanner(this._ai, this._tools, {bool Function()? personal})
    : _personal = personal ?? (() => true);

  /// Personal features unlocked (otherwise personal-only tools are hidden).
  final bool Function() _personal;

  bool _offered(String exampleJson) {
    final name = RegExp(r'"tool":"(\w+)"').firstMatch(exampleJson)?[1];
    return name == null ||
        name == 'none' ||
        _available.any((t) => t.name == name);
  }

  List<RaphaelTool> get _available => [
    for (final t in _tools)
      if (!t.personalOnly || _personal()) t,
  ];
  final AiService _ai;
  final List<RaphaelTool> _tools;

  static final _arithmetic = RegExp(
    r"^\s*(?:raphael[,!]?\s*)?(?:(?:what(?:'s| is)|calculate|compute|solve)\s+)?"
    r'([-+(]*\s*\d[\d\s.,+\-*/x×÷^%()]*)\s*[=?.!]*\s*$',
    caseSensitive: false,
  );
  static final _timeQuestion = RegExp(
    r"\b(what(?:'s| is) the (time|date|day)( today)?|what time is it|"
    r"what day is (it|today)|today'?s date|current (time|date))\b",
    caseSensitive: false,
  );

  /// "Summarize this: [pasted text]" goes straight to the summarizer.
  static final _summarizeThis = RegExp(
    r'^\s*(?:raphael[,!]?\s*)?(?:please\s+|can you\s+)?(?:summari[sz]e|tl;?dr)'
    r'(?:\s+(?:this|the following|that))?(?:\s+text)?\s*[:\-]\s*([\s\S]{120,})$',
    caseSensitive: false,
  );

  /// Words that suggest a tool might help. Plain chat skips the router.
  static final _gate = RegExp(
    r'\b(calc\w*|compute|multipl\w*|divid\w*|plus|minus|times|percent|sqrt|square root|'
    r'remind\w*|alarms?|wake me|wake up|call|dial|spent|spend\w*|expenses?|income|earn\w*|received?|goals?|yearly|annual|savings?|dollars?|usd|paid|bought|budget|financ\w*|money|pesos?|php|gmails?|navigat\w*|directions?|route|take me|bring me|how long|how far|minutes (to|from)|eta|ride to|drive to|go to|get to|note|notes|jot|write (this |that |it )?down|memo|'
    r'calendar|schedule|event|meeting|appointment|task|tasks|to-?do|agenda|deadline|'
    r'convert|conversion|how many \w+ (in|are in|is)|in (km|kilometers?|miles?|kg|pounds?|lbs?|celsius|fahrenheit|meters?|feet|inches|liters?|cups?|grams?|ounces?|oz)\b|'
    r'summari\w*|summary|tl;?dr|document|file|open|read the|'
    r'search (my )?(chats?|conversations?)|did (we|i) (talk|discuss|say|mention)|'
    r'what time|what day|date|days until|how many days|launch|messages?|notifications?|'
    r'inbox|e-?mails?|gmail|messenger|whatsapp|viber|telegram|reply|texts?|sms|unread|'
    r'news|latest|current(ly)?|right now|price|prices|cost|how much|weather|forecast|score|won|'
    r'winner|results?|election|released?|trending|stock|exchange rate|search|look up|google|'
    r'browse|online|internet|web|compare|vs|versus|review|best .{1,30} (to buy|under)|20\d\d)\b|'
    r'\d\s*[-+*/x×÷^]\s*\d|'
    // Times and dates often mean an event or reminder ("photo booth at 1pm
    // on November 15"); the router still answers "none" for plain chat.
    r'\b\d{1,2}(:\d{2})?\s?(am|pm|a\.m\.|p\.m\.)|'
    r'\b(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?\s+\d{1,2}\b|'
    r'\b\d{1,2}\s+(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\b|'
    r'\b(tomorrow|tonight|next (monday|tuesday|wednesday|thursday|friday|saturday|sunday|week))\b',
    caseSensitive: false,
  );

  static bool mightNeedTool(String m) => _gate.hasMatch(m);

  /// "Open Messenger", "launch the camera app".
  static final _openApp = RegExp(
    r'^\s*(?:raphael[,!]?\s*)?(?:please\s+|can you\s+|could you\s+)?(?:open|launch|start)\s+'
    r'(?:the\s+|my\s+)?(.{2,40}?)(?:\s+app)?(?:\s+please)?\s*[.!?]*\s*$',
    caseSensitive: false,
  );

  /// "Open a document", "open my notes" are other tools, not apps.
  static final _notAnApp = RegExp(
    r'\b(document|file|pdf|note|notes|reminders?|chat|conversation|timer)\b|^(a|an)\s',
    caseSensitive: false,
  );

  /// "Check my Gmail", "any new messages?", "read my Messenger".
  static final _checkMessages = RegExp(
    r'^\s*(?:raphael[,!]?\s*)?(?:please\s+|can you\s+)?'
    r'(?:check|read|show(?: me)?|any|what are|do i have(?: any)?)\s+'
    r'(?:my\s+)?(?:new\s+|unread\s+|latest\s+|recent\s+)?'
    r'(gmails?|messenger|whatsapp|viber|telegram|instagram|sms|texts?|e-?mails?|mails?|inbox|messages?|notifications?)'
    r'(?:\s+(?:messages?|app|inbox|notifications?))?(?:\s+today)?\s*[?.!]*\s*$',
    caseSensitive: false,
  );

  static final _examples = <(String, String)>[
    (
      'Raphael, calculate 1500 multiplied by 25.',
      '{"tool":"calculate","args":{"expression":"1500 * 25"}}',
    ),
    (
      'Remind me to check my inventory tomorrow.',
      '{"tool":"create_reminder","args":{"text":"Check my inventory","when":"tomorrow"}}',
    ),
    (
      'How many kilometers is 26 miles?',
      '{"tool":"convert_units","args":{"value":"26","from":"miles","to":"km"}}',
    ),
    (
      'Write down that the wifi password is moonlight42',
      '{"tool":"create_note","args":{"text":"The wifi password is moonlight42"}}',
    ),
    (
      "What's on my schedule tomorrow?",
      '{"tool":"show_agenda","args":{"when":"tomorrow"}}',
    ),
    (
      'Add a meeting with Ana on Friday at 3pm',
      '{"tool":"add_event","args":{"title":"Meeting with Ana","when":"Friday 3pm"}}',
    ),
    (
      'Add a task to buy printer ink by Monday',
      '{"tool":"add_task","args":{"title":"Buy printer ink","when":"Monday"}}',
    ),
    ('Open a document for me', '{"tool":"read_document","args":{}}'),
    (
      'Summarize the document',
      '{"tool":"summarize","args":{"source":"document"}}',
    ),
    (
      'Did we talk about Drift before?',
      '{"tool":"search_conversations","args":{"query":"Drift"}}',
    ),
    (
      'What day of the week is 25 December?',
      '{"tool":"date_time","args":{"when":"25 December"}}',
    ),
    (
      'What are my notes about the garden?',
      '{"tool":"find_notes","args":{"query":"garden"}}',
    ),
    (
      'Read my notes from November 10',
      '{"tool":"find_notes","args":{"when":"November 10"}}',
    ),
    (
      'What did I write down yesterday?',
      '{"tool":"find_notes","args":{"when":"yesterday"}}',
    ),
    (
      'Do I have anything on my calendar next week?',
      '{"tool":"show_agenda","args":{"when":"next week"}}',
    ),
    ('Show my reminders', '{"tool":"list_reminders","args":{}}'),
    (
      'Wake me up at 5:30 tomorrow',
      '{"tool":"set_alarm","args":{"when":"5:30am"}}',
    ),
    (
      'Set an alarm for 7am on weekdays called Gym',
      '{"tool":"set_alarm","args":{"when":"7am","repeat":"weekdays","text":"Gym"}}',
    ),
    ('Delete my alarms', '{"tool":"show_alarms","args":{}}'),
    (
      'Take me to SM Seaside Cebu',
      '{"tool":"navigate_to","args":{"to":"SM Seaside Cebu"}}',
    ),
    (
      'Route to the nearest gas station',
      '{"tool":"navigate_to","args":{"to":"nearest gas station"}}',
    ),
    (
      'How many minutes will my ride take to Ayala Center Cebu?',
      '{"tool":"travel_time","args":{"to":"Ayala Center Cebu"}}',
    ),
    (
      'How long from IT Park to the airport?',
      '{"tool":"travel_time","args":{"from":"IT Park","to":"the airport"}}',
    ),
    ('How long does it take to learn guitar?', '{"tool":"none","args":{}}'),
    (
      'Raphael, I spent 250 pesos on gasoline.',
      '{"tool":"add_expense","args":{"amount":"250","text":"gasoline"}}',
    ),
    (
      'Paid 1,500 for electricity yesterday',
      '{"tool":"add_expense","args":{"amount":"1500","text":"electricity","when":"yesterday"}}',
    ),
    (
      'How much did I spend this week?',
      '{"tool":"spending_summary","args":{"when":"this week"}}',
    ),
    (
      'How much have I spent on food this month?',
      '{"tool":"spending_summary","args":{"when":"this month","category":"Food"}}',
    ),
    (
      'Give me my financial summary for October',
      '{"tool":"spending_summary","args":{"when":"October"}}',
    ),
    (
      'Add \$5 income from Loggy',
      '{"tool":"add_income","args":{"amount":"\$5","text":"Loggy"}}',
    ),
    (
      'add P500 income from t-shirt printing',
      '{"tool":"add_income","args":{"amount":"₱500","text":"t-shirt printing"}}',
    ),
    (
      'How much did I earn this month?',
      '{"tool":"income_summary","args":{"when":"this month"}}',
    ),
    (
      'Set a goal of 100,000 pesos for a new laptop by March 31',
      '{"tool":"set_goal","args":{"amount":"₱100000","title":"New laptop","when":"March 31"}}',
    ),
    (
      'My goal is 50k by December',
      '{"tool":"set_goal","args":{"amount":"₱50000","when":"December"}}',
    ),
    (
      'My goal for 2027 is 500k',
      '{"tool":"set_goal","args":{"amount":"₱500000","when":"2027"}}',
    ),
    (
      'Set a yearly goal of 300,000 pesos',
      '{"tool":"set_goal","args":{"amount":"₱300000","when":"this year"}}',
    ),
    ('How is my goal going?', '{"tool":"goal_progress","args":{}}'),
    (
      'That was 205 not 250',
      '{"tool":"edit_last_expense","args":{"amount":"205"}}',
    ),
    ('Delete the last expense', '{"tool":"delete_last_expense","args":{}}'),
    (
      'Any new gmails today?',
      '{"tool":"read_notifications","args":{"app":"gmail"}}',
    ),
    ('Call Mama', '{"tool":"call_contact","args":{"to":"Mama"}}'),
    (
      'Please phone Ana Cruz on her mobile',
      '{"tool":"call_contact","args":{"to":"Ana Cruz mobile"}}',
    ),
    ('What do you call a baby kangaroo?', '{"tool":"none","args":{}}'),
    (
      'Save my shopping note to a file',
      '{"tool":"save_to_file","args":{"query":"shopping"}}',
    ),
    (
      'Do I have new messages on Messenger?',
      '{"tool":"read_notifications","args":{"app":"messenger"}}',
    ),
    ('Any new emails?', '{"tool":"read_notifications","args":{"app":"gmail"}}'),
    (
      'Reply to Ana that I am on my way',
      '{"tool":"reply_message","args":{"to":"Ana","text":"I am on my way"}}',
    ),
    ('Please launch Spotify', '{"tool":"open_app","args":{"app":"Spotify"}}'),
    ('What do messenger bots do?', '{"tool":"none","args":{}}'),
    (
      'What is the latest news about the Philippines?',
      '{"tool":"web_search","args":{"query":"latest news Philippines"}}',
    ),
    (
      'How much is an iPhone 17 in the Philippines now?',
      '{"tool":"web_search","args":{"query":"iPhone 17 price Philippines"}}',
    ),
    (
      'Search the web for budget laptops under 30000 pesos',
      '{"tool":"web_search","args":{"query":"best budget laptops under 30000 pesos"}}',
    ),
    (
      'What is the weather in Cebu today?',
      '{"tool":"web_search","args":{"query":"Cebu weather today"}}',
    ),
    ('Explain how rainbows form', '{"tool":"none","args":{}}'),
    ('Who wrote Noli Me Tangere?', '{"tool":"none","args":{}}'),
    ('Explain why note-taking helps memory', '{"tool":"none","args":{}}'),
  ];

  static const _argKeys = [
    'expression',
    'value',
    'from',
    'to',
    'text',
    'title',
    'when',
    'end',
    'query',
    'source',
    'app',
    'repeat',
    'amount',
    'category',
  ];

  String get _system => [
    'You decide whether the user\'s message needs one of these tools and '
        'fill in its arguments from the message. Use "none" for ordinary '
        'conversation, questions, or explanations. Copy times and dates as '
        'the user said them (for example "tomorrow 9am"); never invent them. '
        'Use web_search only for current or changing information (news, prices, weather, '
        'scores, releases, "latest") or when the user asks to search; never for general '
        'knowledge, explanations or history. Money the user spent is add_expense; money earned or received is add_income (keep \$ or ₱ '
        'in amount); questions about their own spending are spending_summary and about '
        'income income_summary (never web_search). For travel time or distance to a place use '
        '${_personal() ? 'travel_time (it has live traffic)' : 'navigate_to to open Google Maps'}, not web_search. '
        'Use set_alarm when the user wants an alarm or to be woken up (it rings in the '
        'Clock app); use create_reminder for reminders. For set_alarm always give the '
        'time with am or pm ("wake me at 5" means 5am).',
    'Tools:',
    for (final t in _available) '- ${t.name}: ${t.description}',
    'Reply with JSON only, exactly like {"tool":"<tool name or none>","args":{}}. '
        'Allowed argument names: ${_argKeys.join(', ')}. All values are strings.',
  ].join('\n');

  @override
  Future<ToolRequest?> plan(String message, {String? earlier}) async {
    final m = message.trim();

    // Shortcuts that need no model.
    final math = _arithmetic.firstMatch(m);
    if (math != null &&
        RegExp(r'\d\s*[-+*/x×÷^%]\s*[\d(]').hasMatch(math[1]!)) {
      return ToolRequest('calculate', {'expression': math[1]!.trim()});
    }
    if (_timeQuestion.hasMatch(m) && m.split(RegExp(r'\s+')).length <= 8) {
      return const ToolRequest('date_time', {});
    }
    final pasted = _summarizeThis.firstMatch(m);
    if (pasted != null) {
      return ToolRequest('summarize', {'text': pasted[1]!.trim()});
    }
    final inbox = _checkMessages.firstMatch(m);
    if (inbox != null) {
      var what = inbox[1]!.toLowerCase();
      if (what == 'gmails') what = 'gmail';
      final generic = RegExp(r'^(messages?|notifications?)$').hasMatch(what);
      return ToolRequest('read_notifications', {if (!generic) 'app': what});
    }
    final open = _openApp.firstMatch(m);
    if (open != null && !_notAnApp.hasMatch(open[1]!)) {
      return ToolRequest('open_app', {'app': open[1]!.trim()});
    }
    if (earlier == null && !mightNeedTool(m)) return null;
    final followUp = earlier == null
        ? null
        : 'An earlier request is waiting for the user to confirm: "${earlier.replaceAll('"', "'")}". '
              'If the new message changes or completes it (a different time, date or name), '
              'return the same tool with ALL arguments, merged. If it asks whether it was done '
              'or what is on the calendar, use show_agenda or list_reminders. Otherwise decide as usual.';

    final json = await _ai.json([
      AiMessage(AiRole.system, _system),
      for (final (q, a) in _examples)
        if (_offered(a)) ...[
          AiMessage(AiRole.user, 'Message: "$q"'),
          AiMessage(AiRole.assistant, a),
        ],
      if (followUp != null) AiMessage(AiRole.system, followUp),
      AiMessage(AiRole.user, 'Message: "${m.replaceAll('"', "'")}"'),
    ], maxTokens: 160);
    final tool = json?['tool'];
    // Unknown names (a model inventing tools) fall back to normal chat.
    if (tool is! String ||
        tool == 'none' ||
        !_available.any((t) => t.name == tool)) {
      return null;
    }
    final args = <String, String>{
      for (final e in ((json!['args'] as Map?) ?? const {}).entries)
        if (_argKeys.contains(e.key) &&
            e.value is String &&
            (e.value as String).trim().isNotEmpty)
          e.key as String: (e.value as String).trim(),
    };
    return ToolRequest(tool, args);
  }
}
