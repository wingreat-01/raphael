import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../../core/time_format.dart';
import '../phone/phone_access.dart';
import '../util/when_parser.dart';
import 'tool.dart';

const _accessHelp = 'To read your messages, allow Notification access for RAPHAEL: '
    'Settings → Phone access → Message notifications.';

// ------------------------------------------------------------- open app

class OpenAppTool extends RaphaelTool {
  const OpenAppTool();
  @override
  String get name => 'open_app';
  @override
  String get description => 'Open an app installed on the phone. args: app (e.g. "Messenger")';
  @override
  String get title => 'Open app';
  @override
  IconData get icon => Icons.apps_rounded;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final app = RaphaelTool.need(a, 'app', 'the name of the app to open');
    return ToolPlan({'app': app}, app);
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    if (!ctx.phone.isSupported) throw const ToolFailure('Opening apps works in the Android app.');
    final found = matchApp(a['app']!, await ctx.phone.apps());
    if (found == null) {
      final name = a['app']!.toLowerCase().replaceAll(RegExp(r'^(the|my)\s+|\s+app$'), '');
      throw ToolFailure(knownApps.containsKey(name)
          ? '${a['app']} is not installed on this phone.'
          : 'I could not find an app called "${a['app']}".');
    }
    if (!await ctx.phone.openApp(found.package)) {
      throw ToolFailure('${found.label} could not be opened.');
    }
    return ToolOutput('Opened ${found.label}.');
  }
}

// ----------------------------------------------------------- read messages

class ReadMessagesTool extends RaphaelTool {
  const ReadMessagesTool();
  @override
  String get name => 'read_notifications';
  @override
  String get description =>
      'Read new message notifications on the phone (Messenger, Gmail, SMS, WhatsApp...). '
      'args: app (optional, e.g. "messenger", "gmail", "texts")';
  @override
  String get title => 'Messages';
  @override
  IconData get icon => Icons.mark_chat_unread_outlined;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final app = RaphaelTool.opt(a, 'app');
    return ToolPlan({'app': ?app}, app == null ? 'New messages' : 'New $app messages');
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    if (!ctx.phone.isSupported) throw const ToolFailure('Reading messages works in the Android app.');
    if (!await ctx.phone.hasNotificationAccess()) throw const ToolFailure(_accessHelp);
    final all = await ctx.phone.messages();
    if (all == null) {
      throw const ToolFailure('The message reader is starting. Try again in a moment; '
          'if it keeps failing, turn Notification access off and on again.');
    }
    final app = a['app'];
    final list = filterMessages(all, app);
    if (list.isEmpty) {
      return ToolOutput(app == null
          ? 'No new message notifications.'
          : 'No new ${app.toLowerCase()} notifications.');
    }
    final now = ctx.now();
    final lines = [
      for (final m in list.take(12))
        '${m.app} · ${m.title} (${_ago(now, m.time)}): ${m.text.replaceAll('\n', ' | ')}',
    ];
    final more = list.length > 12 ? '\n…and ${list.length - 12} more.' : '';
    return ToolOutput('${lines.join('\n')}$more', explain: true);
  }

  static String _ago(DateTime now, DateTime t) {
    final d = now.difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return formatListDate(t);
  }
}

// ------------------------------------------------------------- reply

class ReplyMessageTool extends RaphaelTool {
  const ReplyMessageTool();
  @override
  String get name => 'reply_message';
  @override
  String get description =>
      'Reply to someone whose message notification is showing. args: to (sender name), text';
  @override
  String get title => 'Reply';
  @override
  IconData get icon => Icons.reply_rounded;
  @override
  bool get needsConfirmation => true;

  /// Text goes to another person in the user's name: always confirmed.
  @override
  bool get alwaysConfirm => true;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final to = RaphaelTool.need(a, 'to', 'who to reply to');
    final text = RaphaelTool.need(a, 'text', 'what to say');
    return ToolPlan({'to': to, 'text': text}, 'To $to: "$text"');
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    if (!ctx.phone.isSupported) throw const ToolFailure('Replying works in the Android app.');
    if (!await ctx.phone.hasNotificationAccess()) throw const ToolFailure(_accessHelp);
    final to = a['to']!.toLowerCase();
    final target = (await ctx.phone.messages() ?? const <PhoneMessage>[])
        .where((m) => m.canReply && m.title.toLowerCase().contains(to))
        .firstOrNull;
    if (target == null) {
      throw ToolFailure('I can only reply to a message notification from ${a['to']} that is '
          'still showing, and the app must offer a Reply button.');
    }
    if (!await ctx.phone.reply(target.key, a['text']!)) {
      throw ToolFailure('${target.app} did not accept the reply.');
    }
    return ToolOutput('Sent to ${target.title} on ${target.app}: "${a['text']}"');
  }
}

// ------------------------------------------------------------------ alarms

/// Weekdays named in a repeat phrase, as DateTime.monday..sunday (1..7).
/// "weekdays", "every day", "mon wed fri", "weekends". Empty = none named.
List<int> parseRepeatDays(String? phrase) {
  final t = (phrase ?? '').toLowerCase();
  if (t.trim().isEmpty) return const [];
  if (RegExp(r'\b(every ?day|daily|everyday)\b').hasMatch(t)) return const [1, 2, 3, 4, 5, 6, 7];
  final days = <int>{};
  if (RegExp(r'\b(weekdays?|work ?days?|monday to friday|mon-fri)\b').hasMatch(t)) days.addAll([1, 2, 3, 4, 5]);
  if (RegExp(r'\bweekends?\b').hasMatch(t)) days.addAll([6, 7]);
  const names = {
    'mon': 1, 'tue': 2, 'wed': 3, 'thu': 4, 'fri': 5, 'sat': 6, 'sun': 7,
  };
  for (final m in RegExp(r'\b(mon|tue|wed|thu|fri|sat|sun)[a-z]*\b').allMatches(t)) {
    if (m[0]!.startsWith('weekend') || m[0]!.startsWith('weekday')) continue;
    days.add(names[m[1]!]!);
  }
  return days.toList()..sort();
}

String _dayList(List<int> days) {
  if (days.length == 7) return 'every day';
  if (listEquals(days, const [1, 2, 3, 4, 5])) return 'weekdays';
  if (listEquals(days, const [6, 7])) return 'weekends';
  const short = ['', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return days.map((d) => short[d]).join(', ');
}

String _clock(int h, int m) {
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12:${m.toString().padLeft(2, '0')} ${h < 12 ? 'AM' : 'PM'}';
}

/// A real alarm in the phone's Clock app (rings at alarm volume, snooze).
class SetAlarmTool extends RaphaelTool {
  const SetAlarmTool();
  @override
  String get name => 'set_alarm';
  @override
  String get description =>
      'Set an alarm in the phone\'s Clock app (wake-up / ringing alarm). '
      'args: when (time with am/pm, e.g. "6:30am" or "in 20 minutes"), '
      'text (optional label), repeat (optional, e.g. "weekdays", "mon wed fri")';
  @override
  String get title => 'Alarm';
  @override
  IconData get icon => Icons.alarm_rounded;
  @override
  bool get needsConfirmation => true;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final phrase = RaphaelTool.need(a, 'when', 'what time the alarm should ring');
    final now = ctx.now();
    final when = WhenParser.parse(phrase, now);
    if (when == null) {
      throw ToolFailure('I could not tell the alarm time from "$phrase". '
          'Try something like "6:30am" or "in 20 minutes".');
    }
    final days = parseRepeatDays(a['repeat']);
    // Apps can only set "the next HH:MM" (or a weekly repeat), not a date.
    if (days.isEmpty && when.difference(now) > const Duration(hours: 24)) {
      throw const ToolFailure('Android lets RAPHAEL set an alarm only for the next time '
          'that clock time comes (within 24 hours), or as a repeating alarm. '
          'For a later date, ask me for a reminder instead.');
    }
    final label = RaphaelTool.opt(a, 'text');
    final time = _clock(when.hour, when.minute);
    final detail = [
      time,
      if (days.isNotEmpty) _dayList(days) else (when.day == now.day ? 'Today' : 'Tomorrow'),
      ?label,
    ].join(' · ');
    return ToolPlan({
      'hour': '${when.hour}',
      'minute': '${when.minute}',
      if (days.isNotEmpty) 'days': days.join(','),
      'text': ?label,
    }, detail);
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    if (!ctx.phone.isSupported) throw const ToolFailure('Alarms work in the Android app.');
    final h = int.parse(a['hour']!), m = int.parse(a['minute']!);
    final days = a['days']?.split(',').map(int.parse).toList() ?? const <int>[];
    final ok = await ctx.phone.setAlarm(h, m, label: a['text'], days: days);
    if (!ok) {
      throw const ToolFailure('The Clock app did not accept the alarm. '
          'No alarm was set; you can open the Clock app and set it there.');
    }
    final repeat = days.isEmpty ? '' : ', repeating ${_dayList(days)}';
    return ToolOutput('Alarm set for ${_clock(h, m)}$repeat in your Clock app.');
  }
}

/// Android does not let apps list or delete alarms: opens the Clock app's list.
class ShowAlarmsTool extends RaphaelTool {
  const ShowAlarmsTool();
  @override
  String get name => 'show_alarms';
  @override
  String get description =>
      'Open the phone\'s alarm list (to see, turn off or delete alarms). args: none';
  @override
  String get title => 'Alarms';
  @override
  IconData get icon => Icons.alarm_on_rounded;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) => const ToolPlan({}, 'Your alarms');

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    if (!ctx.phone.isSupported || !await ctx.phone.showAlarms()) {
      throw const ToolFailure('I could not open the alarm list.');
    }
    return const ToolOutput('Opened your alarms in the Clock app. Android does not let '
        'RAPHAEL change or delete alarms itself; you can do it there.');
  }
}

// ------------------------------------------------------------------- calls

/// Phone-calls a contact. Always shows Call / Cancel first: a call reaches
/// another person, and a misheard name must not dial the wrong one.
class CallContactTool extends RaphaelTool {
  const CallContactTool();
  @override
  String get name => 'call_contact';
  @override
  String get description =>
      'Make a phone call to someone in the phone\'s contacts. '
      'args: to (contact name as said; add "mobile", "home" or "work" if the user said it)';
  @override
  String get title => 'Call';
  @override
  IconData get icon => Icons.call_rounded;
  @override
  bool get needsConfirmation => true;
  @override
  bool get alwaysConfirm => true;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final to = RaphaelTool.need(a, 'to', 'who to call');
    return ToolPlan({'to': to}, to);
  }

  /// Finds the real contact and number before the card is shown.
  @override
  Future<ToolPlan> resolve(ToolPlan plan, ToolContext ctx) async {
    if (!ctx.phone.isSupported) throw const ToolFailure('Calling works in the Android app.');
    final (query, kind) = splitCallTarget(plan.args['to']!);
    var found = await ctx.phone.contacts(query);
    if (found == null) {
      if (!await ctx.phone.requestPermission('contacts')) {
        throw const ToolFailure('RAPHAEL needs the Contacts permission to find who to call. '
            'Allow it when Android asks, or in Settings → Apps → RAPHAEL → Permissions.');
      }
      found = await ctx.phone.contacts(query) ?? const [];
    }
    final c = pickContact(found, query, kind);
    return ToolPlan(
      {'to': plan.args['to']!, 'name': c.name, 'number': c.number, 'label': c.label},
      '${c.name} · ${c.label} ${c.number}',
    );
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    if (!await ctx.phone.requestPermission('call')) {
      throw const ToolFailure('RAPHAEL needs the Phone permission to place calls. '
          'Allow it when Android asks, or in Settings → Apps → RAPHAEL → Permissions.');
    }
    if (!await ctx.phone.call(a['number']!)) {
      throw const ToolFailure('The call could not be started.');
    }
    return ToolOutput('Calling ${a['name']} (${a['label']}).');
  }
}

// ---------------------------------------------------------------- contacts

const _numberKinds = {
  'mobile': ['mobile', 'cell'],
  'cell': ['mobile', 'cell'],
  'cellphone': ['mobile', 'cell'],
  'home': ['home'],
  'work': ['work', 'office'],
  'office': ['work', 'office'],
};

/// "Mama mobile" -> ("mama", "mobile"); "my Tita Baby" -> ("tita baby", null).
(String, String?) splitCallTarget(String said) {
  const filler = {'my', 'the', 'on', 'at', 'phone', 'number', 'his', 'her'};
  String? kind;
  final name = <String>[];
  for (final w in said.toLowerCase().replaceAll(RegExp(r"[^\p{L}\p{N}' ]", unicode: true), ' ').split(RegExp(r'\s+'))) {
    if (w.isEmpty || filler.contains(w)) continue;
    if (_numberKinds.containsKey(w)) {
      kind ??= w;
    } else {
      name.add(w);
    }
  }
  return (name.join(' '), kind);
}

/// Chooses exactly one number for what the user said, or throws a
/// [ToolFailure] that explains the choice to make. Never guesses.
PhoneContact pickContact(List<PhoneContact> rows, String query, String? kind) {
  final q = query.toLowerCase().trim();
  if (q.isEmpty) throw const ToolFailure('I need the name of the contact to call.');
  final qWords = q.split(' ');
  int score(String name) {
    final n = name.toLowerCase().trim();
    if (n == q) return 3;
    final words = n.split(RegExp(r'\s+'));
    if (qWords.every(words.contains)) return 2;
    if (qWords.every((w) => words.any((x) => x.startsWith(w)))) return 1;
    return 0;
  }

  final best = rows.fold<int>(0, (m, r) => math.max(m, score(r.name)));
  if (best == 0) throw ToolFailure('I could not find "$query" in your contacts.');
  final hits = rows.where((r) => score(r.name) == best).toList();
  final people = {for (final r in hits) r.id: r.name};
  if (people.length > 1) {
    final names = people.values.take(5).join(', ');
    throw ToolFailure('I found ${people.length} contacts for "$query": $names. '
        'Say the full name of the one to call.');
  }
  // The same number is often stored twice (+63 917… and 0917…).
  String key(String n) {
    final d = n.replaceAll(RegExp(r'\D'), '');
    return d.length > 9 ? d.substring(d.length - 9) : d;
  }

  final numbers = <String, PhoneContact>{};
  for (final r in hits) {
    numbers.putIfAbsent(key(r.number), () => r);
  }
  var choices = numbers.values.toList();
  if (kind != null && choices.length > 1) {
    final want = _numberKinds[kind]!;
    final match = choices.where((c) => want.any(c.label.toLowerCase().contains)).toList();
    if (match.isNotEmpty) choices = match;
  }
  if (choices.length > 1) {
    final list = choices.take(4).map((c) => '${c.label} ${c.number}').join(', ');
    throw ToolFailure('${choices.first.name} has ${choices.length} numbers: $list. '
        'Say which one, like "call ${choices.first.name} ${choices.first.label.toLowerCase()}".');
  }
  return choices.single;
}
