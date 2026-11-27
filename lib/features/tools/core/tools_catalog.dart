import 'package:flutter/material.dart';

import '../../../core/time_format.dart';
import '../data/reminder_service.dart';
import '../data/tools_repository.dart';
import '../util/calculator.dart';
import '../util/day_range.dart';
import '../util/unit_converter.dart';
import '../util/when_parser.dart';
import 'phone_tools.dart';
import 'web_tools.dart';
import 'tool.dart';
import 'finance_tools.dart';
import 'income_tools.dart';
import 'map_tools.dart';

String _need(Map<String, String> a, String k, String what) => RaphaelTool.need(a, k, what);
String? _opt(Map<String, String> a, String k) => RaphaelTool.opt(a, k);

DateTime _parseWhen(String phrase, ToolContext ctx, String what) {
  final dt = WhenParser.parse(phrase, ctx.now());
  if (dt == null) {
    throw ToolFailure('I could not tell $what from "$phrase". Try something like '
        '"tomorrow at 9am" or "Friday 3pm".');
  }
  return dt;
}

String _excerpt(String s, [int n = 80]) {
  final flat = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.length > n ? '${flat.substring(0, n)}…' : flat;
}

// ------------------------------------------------------------- calculator

class CalculatorTool extends RaphaelTool {
  const CalculatorTool();
  @override
  String get name => 'calculate';
  @override
  String get description => 'Evaluate arithmetic. args: expression (e.g. "1500 * 25")';
  @override
  String get title => 'Calculator';
  @override
  IconData get icon => Icons.calculate_outlined;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final e = _need(a, 'expression', 'a calculation');
    return ToolPlan({'expression': e}, e);
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    try {
      final v = Calculator.evaluate(a['expression']!);
      return ToolOutput('${a['expression']} = ${Calculator.format(v)}', explain: true);
    } on CalculatorException catch (e) {
      throw ToolFailure('That calculation failed: ${e.message}');
    }
  }
}

// ---------------------------------------------------------- unit convert

class ConvertTool extends RaphaelTool {
  const ConvertTool();
  @override
  String get name => 'convert_units';
  @override
  String get description =>
      'Convert units (length, weight, volume, area, speed, time, data, temperature). args: value, from, to';
  @override
  String get title => 'Unit converter';
  @override
  IconData get icon => Icons.swap_horiz_rounded;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final raw = _need(a, 'value', 'a number to convert').replaceAll(',', '');
    final value = double.tryParse(raw);
    if (value == null) throw ToolFailure('"$raw" is not a number.');
    final from = _need(a, 'from', 'the unit to convert from');
    final to = _need(a, 'to', 'the unit to convert to');
    return ToolPlan({'value': '$value', 'from': from, 'to': to}, '$raw $from → $to');
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    try {
      final v = double.parse(a['value']!);
      final (out, fromName, toName) = UnitConverter.convert(v, a['from']!, a['to']!);
      return ToolOutput('${Calculator.format(v)} $fromName = ${Calculator.format(out)} $toName',
          explain: true);
    } on ConversionException catch (e) {
      throw ToolFailure(e.message);
    }
  }
}

// -------------------------------------------------------------- date/time

class DateTimeTool extends RaphaelTool {
  const DateTimeTool();
  @override
  String get name => 'date_time';
  @override
  String get description =>
      'Current date and time, or the weekday / days until a date. args: when (optional, e.g. "christmas" not supported; use "25 december")';
  @override
  String get title => 'Date & time';
  @override
  IconData get icon => Icons.schedule_rounded;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final when = _opt(a, 'when');
    if (when == null || RegExp(r'^(now|today|current)$', caseSensitive: false).hasMatch(when)) {
      return const ToolPlan({}, 'Current date and time');
    }
    final dt = _parseWhen(when, ctx, 'the date');
    return ToolPlan({'when': dt.toIso8601String()}, when);
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final now = ctx.now();
    final zone = now.timeZoneName;
    if (a['when'] == null) {
      return ToolOutput(
          'It is ${formatClock(now)} on ${formatLongDate(now)} (time zone $zone).',
          explain: true);
    }
    final dt = DateTime.parse(a['when']!);
    final today = DateTime(now.year, now.month, now.day);
    final days = DateTime(dt.year, dt.month, dt.day).difference(today).inDays;
    final rel = days == 0
        ? 'today'
        : days > 0
            ? 'in $days day${days == 1 ? '' : 's'}'
            : '${-days} day${days == -1 ? '' : 's'} ago';
    return ToolOutput('${formatLongDate(dt)} is $rel.', explain: true);
  }
}

// ------------------------------------------------------------------ notes

class CreateNoteTool extends RaphaelTool {
  const CreateNoteTool();
  @override
  String get name => 'create_note';
  @override
  String get description => 'Save a note. args: text, title (optional)';
  @override
  String get title => 'New note';
  @override
  IconData get icon => Icons.sticky_note_2_outlined;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final text = _need(a, 'text', 'what to write in the note');
    final words = text.split(RegExp(r'\s+'));
    final title = _opt(a, 'title') ??
        (words.length <= 6 ? text : '${words.take(6).join(' ')}…');
    return ToolPlan({'title': title, 'text': text}, title);
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final note = await ctx.repo.addNote(a['title']!, a['text']!);
    return ToolOutput('Saved note "${note.title}". You can find it in Tools → Notes.');
  }
}

class FindNotesTool extends RaphaelTool {
  const FindNotesTool();
  @override
  String get name => 'find_notes';
  @override
  String get description =>
      'List or search saved notes. args: query (optional), when (optional day or range they were '
      'written, e.g. "yesterday", "Nov 10", "last week")';
  @override
  String get title => 'Notes';
  @override
  IconData get icon => Icons.search_rounded;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final q = _opt(a, 'query');
    final whenText = _opt(a, 'when');
    final range = whenText == null ? null : DayRange.parse(whenText, ctx.now(), preferPast: true);
    if (whenText != null && range == null) {
      throw ToolFailure('I could not tell which day "$whenText" means.');
    }
    final what = q == null ? 'Notes' : 'Notes about "$q"';
    return ToolPlan(
      {
        'query': ?q,
        if (range != null) ...{
          'from': range.from.toIso8601String(),
          'to': range.to.toIso8601String(),
          'label': range.label,
        },
      },
      range == null ? (q == null ? 'All notes' : what) : '$what · ${range.label}',
    );
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    var notes = await ctx.repo.notes(query: a['query']);
    final from = a['from'] == null ? null : DateTime.parse(a['from']!);
    if (from != null) {
      final range = DayRange(from, DateTime.parse(a['to']!), a['label']!);
      // A note belongs to a day if it was written or last edited then.
      notes = notes.where((n) => range.contains(n.createdAt) || range.contains(n.updatedAt)).toList();
      if (notes.isEmpty) {
        return ToolOutput('No notes from ${range.label}'
            '${a['query'] == null ? '' : ' about "${a['query']}"'}.');
      }
    }
    if (notes.isEmpty) {
      return ToolOutput(a['query'] == null
          ? 'You have no notes yet.'
          : 'No notes match "${a['query']}".');
    }
    final lines = [
      for (final n in notes.take(8)) '- **${n.title}**: ${_excerpt(n.content)}',
    ];
    final more = notes.length > 8 ? '\n…and ${notes.length - 8} more in Tools → Notes.' : '';
    return ToolOutput('${notes.length} note${notes.length == 1 ? '' : 's'}:\n${lines.join('\n')}$more');
  }
}

// -------------------------------------------------------------- reminders

class CreateReminderTool extends RaphaelTool {
  const CreateReminderTool();
  @override
  String get name => 'create_reminder';
  @override
  String get description => 'Set a reminder notification. args: text, when (e.g. "tomorrow 9am")';
  @override
  String get title => 'Reminder';
  @override
  IconData get icon => Icons.notifications_active_outlined;
  @override
  bool get needsConfirmation => true;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final text = _need(a, 'text', 'what to remind you about');
    final when = _parseWhen(_need(a, 'when', 'when to remind you'), ctx, 'when to remind you');
    if (!when.isAfter(ctx.now())) throw const ToolFailure('That time has already passed.');
    return ToolPlan({'text': text, 'when': when.toIso8601String()},
        '$text · ${formatWhen(when, now: ctx.now())}');
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final when = DateTime.parse(a['when']!);
    try {
      final (_, delivery, :spoken) = await ctx.reminders.create(a['text']!, when);
      final how = switch (delivery) {
        ReminderDelivery.exact => 'You will get a notification at that time.',
        ReminderDelivery.inexact =>
          'You will get a notification around that time (Android may delay it '
              'a few minutes unless exact alarms are allowed).',
        ReminderDelivery.inApp =>
          'In the web version it alerts you only while RAPHAEL is open.',
      };
      final voice = spoken ? ' RAPHAEL will say it out loud.' : '';
      return ToolOutput('Reminder set for ${formatWhen(when, now: ctx.now())}. $how$voice');
    } on ReminderException catch (e) {
      throw ToolFailure(e.message);
    }
  }
}

class ListRemindersTool extends RaphaelTool {
  const ListRemindersTool();
  @override
  String get name => 'list_reminders';
  @override
  String get description => 'List upcoming reminders. args: none';
  @override
  String get title => 'Reminders';
  @override
  IconData get icon => Icons.notifications_none_rounded;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) =>
      const ToolPlan({}, 'Upcoming reminders');

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final now = ctx.now();
    final list = (await ctx.repo.reminders()).where((r) => r.dueAt.isAfter(now)).toList();
    if (list.isEmpty) return const ToolOutput('You have no upcoming reminders.');
    return ToolOutput([
      'Upcoming reminders:',
      for (final r in list.take(10)) '- ${formatWhen(r.dueAt, now: now)}: ${r.text_}',
    ].join('\n'));
  }
}

// ----------------------------------------------------------------- agenda

class AddEventTool extends RaphaelTool {
  const AddEventTool();
  @override
  String get name => 'add_event';
  @override
  String get description => 'Add an event to the phone calendar. args: title, when, end (optional)';
  @override
  String get title => 'Calendar event';
  @override
  IconData get icon => Icons.event_outlined;
  @override
  bool get needsConfirmation => true;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final title = _need(a, 'title', 'a name for the event');
    final start = _parseWhen(_need(a, 'when', 'when the event is'), ctx, 'when the event is');
    var end = _opt(a, 'end') == null ? null : WhenParser.parse(a['end']!, start);
    if (end == null || !end.isAfter(start)) end = start.add(const Duration(hours: 1));
    return ToolPlan(
      {'title': title, 'when': start.toIso8601String(), 'end': end.toIso8601String()},
      '$title · ${formatWhen(start, now: ctx.now())} – ${formatClock(end)}',
    );
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final start = DateTime.parse(a['when']!), end = DateTime.parse(a['end']!);
    final when = formatWhen(start, now: ctx.now());
    // On Android the event goes into the phone (Google) calendar.
    if (ctx.calendar.isSupported) {
      final allowed = await ctx.calendar.hasPermission() || await ctx.calendar.requestPermission();
      if (allowed) {
        final name = await ctx.calendar.addEvent(a['title']!, start, end);
        if (name != null) return ToolOutput('Added "${a['title']}" on $when to your $name calendar.');
        throw const ToolFailure('No phone calendar accepts new events. Add a Google account '
            'with Calendar sync in Android settings.');
      }
      await ctx.repo.addAgenda(AgendaKind.event, a['title']!, start, end);
      return ToolOutput('Calendar permission was not given, so "${a['title']}" on $when is in '
          'your RAPHAEL agenda only (Tools → Agenda).');
    }
    await ctx.repo.addAgenda(AgendaKind.event, a['title']!, start, end);
    return ToolOutput('Added "${a['title']}" on $when to your RAPHAEL calendar (Tools → Agenda).');
  }
}

class AddTaskTool extends RaphaelTool {
  const AddTaskTool();
  @override
  String get name => 'add_task';
  @override
  String get description => 'Add a to-do task. args: title, when (optional due date)';
  @override
  String get title => 'Task';
  @override
  IconData get icon => Icons.task_alt_rounded;
  @override
  bool get needsConfirmation => true;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final title = _need(a, 'title', 'what the task is');
    final whenText = _opt(a, 'when');
    final due = whenText == null ? null : _parseWhen(whenText, ctx, 'the due date');
    return ToolPlan(
      {'title': title, 'when': ?due?.toIso8601String()},
      due == null ? title : '$title · due ${formatWhen(due, now: ctx.now())}',
    );
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final due = a['when'] == null ? null : DateTime.parse(a['when']!);
    await ctx.repo.addAgenda(AgendaKind.task, a['title']!, due, null);
    return ToolOutput('Added task "${a['title']}"'
        '${due == null ? '' : ' due ${formatWhen(due, now: ctx.now())}'} (Tools → Agenda).');
  }
}

class ShowAgendaTool extends RaphaelTool {
  const ShowAgendaTool();
  @override
  String get name => 'show_agenda';
  @override
  String get description =>
      'Show the phone calendar, events and tasks. args: when (optional: "today", "tomorrow", "this week", "next week", or a date)';
  @override
  String get title => 'Agenda';
  @override
  IconData get icon => Icons.calendar_month_outlined;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final now = ctx.now();
    final w = (_opt(a, 'when') ?? 'today').toLowerCase();
    final range = DayRange.parse(w, now) ??
        (w.contains('week')
            ? DayRange.parse('next 7 days', now)!
            : DayRange.parse('today', now)!);
    return ToolPlan(
      {'from': range.from.toIso8601String(), 'to': range.to.toIso8601String()},
      range.label,
    );
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final from = DateTime.parse(a['from']!), to = DateTime.parse(a['to']!);
    final now = ctx.now();
    final items = await ctx.repo.agenda(from: from, to: to, includeDoneTasks: false);
    final open = items.where((i) => i.startAt == null).toList();

    // Phone calendar events (asks for permission the first time).
    var note = '';
    final entries = <(DateTime, String)>[
      for (final i in items.where((i) => i.startAt != null))
        (i.startAt!, '${formatWhen(i.startAt!, now: now)}: ${i.kind == AgendaKind.task ? '☐ ' : ''}${i.title}'),
    ];
    if (ctx.calendar.isSupported) {
      final allowed = await ctx.calendar.hasPermission() || await ctx.calendar.requestPermission();
      final events = allowed ? await ctx.calendar.events(from, to) : null;
      if (events == null) {
        note = '\n(Your phone calendar is not included: Calendar permission was not given.)';
      } else {
        for (final e in events) {
          final when = e.allDay
              ? '${formatLongDate(e.start)}, all day'
              : '${formatWhen(e.start, now: now)}–${formatClock(e.end)}';
          final where = e.location == null || e.location!.trim().isEmpty ? '' : ' @ ${e.location}';
          entries.add((e.start, '$when: ${e.title}$where'));
        }
      }
    }
    entries.sort((x, y) => x.$1.compareTo(y.$1));
    if (entries.isEmpty && open.isEmpty) return ToolOutput('Nothing is scheduled.$note');
    return ToolOutput([
      for (final e in entries.take(25)) '- ${e.$2}',
      if (entries.length > 25) '…and ${entries.length - 25} more.',
      if (open.isNotEmpty) 'Open tasks without a date:',
      for (final i in open.take(5)) '- ☐ ${i.title}',
    ].join('\n') + note);
  }
}

// ------------------------------------------------------------- summarizer

class SummarizeTool extends RaphaelTool {
  const SummarizeTool();
  @override
  String get name => 'summarize';
  @override
  String get description =>
      'Summarize text the user gives, or source "document" (the opened file) or "note". args: text or source, query (note title)';
  @override
  String get title => 'Summary';
  @override
  IconData get icon => Icons.short_text_rounded;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final text = _opt(a, 'text');
    final source = _opt(a, 'source')?.toLowerCase();
    if (text != null && text.split(RegExp(r'\s+')).length >= 25) {
      return ToolPlan({'text': text}, 'Your text (${text.split(RegExp(r'\s+')).length} words)');
    }
    if (source == 'note') {
      return ToolPlan({'source': 'note', 'query': ?_opt(a, 'query')}, 'A saved note');
    }
    final doc = ctx.document;
    if (doc != null) return ToolPlan({'source': 'document'}, doc.name);
    throw const ToolFailure('Give me the text to summarize, or open a document first '
        '(say "open a document").');
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    String text;
    if (a['source'] == 'document') {
      text = ctx.document?.text ?? (throw const ToolFailure('No document is open.'));
    } else if (a['source'] == 'note') {
      final notes = await ctx.repo.notes(query: a['query']);
      if (notes.isEmpty) throw const ToolFailure('I found no matching note.');
      text = '${notes.first.title}\n${notes.first.content}';
    } else {
      text = a['text']!;
    }
    final summary = await ctx.summarize(text);
    if (summary.trim().isEmpty) throw const ToolFailure('The summary came out empty.');
    return ToolOutput(summary.trim());
  }
}

// --------------------------------------------------------------- documents

class ReadDocumentTool extends RaphaelTool {
  const ReadDocumentTool();
  @override
  String get name => 'read_document';
  @override
  String get description => 'Let the user pick a local document (txt, md, csv, json, html, docx) to read. args: none';
  @override
  String get title => 'Document';
  @override
  IconData get icon => Icons.description_outlined;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) =>
      const ToolPlan({}, 'Choose a file to open');

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final doc = await ctx.pickDocument();
    if (doc == null) throw const ToolFailure('No file was chosen.');
    ctx.document = doc;
    return ToolOutput('Opened "${doc.name}" (${doc.wordCount} words). '
        'Ask me to summarize it or ask questions about it.\n\n> ${_excerpt(doc.text, 240)}');
  }
}

class SaveNoteToFileTool extends RaphaelTool {
  const SaveNoteToFileTool();
  @override
  String get name => 'save_to_file';
  @override
  String get description => 'Export a note to a file the user chooses. args: query (note title)';
  @override
  String get title => 'Save to file';
  @override
  IconData get icon => Icons.save_alt_rounded;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final q = _opt(a, 'query');
    return ToolPlan({'query': ?q}, q == null ? 'Most recent note' : 'Note "$q"');
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final notes = await ctx.repo.notes(query: a['query']);
    if (notes.isEmpty) throw const ToolFailure('I found no matching note to save.');
    final n = notes.first;
    final safe = n.title.replaceAll(RegExp(r'[^\w\- ]'), '').trim();
    final where = await ctx.saveFile('${safe.isEmpty ? 'note' : safe}.txt', '${n.title}\n\n${n.content}\n');
    if (where == null) throw const ToolFailure('Saving was cancelled.');
    return ToolOutput('Saved "${n.title}" to $where.');
  }
}

// ---------------------------------------------------------- conversations

class SearchConversationsTool extends RaphaelTool {
  const SearchConversationsTool();
  @override
  String get name => 'search_conversations';
  @override
  String get description => 'Search past conversations. args: query';
  @override
  String get title => 'Conversation search';
  @override
  IconData get icon => Icons.manage_search_rounded;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final q = _need(a, 'query', 'what to search for');
    return ToolPlan({'query': q}, '"$q"');
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final hits = await ctx.searchChats(a['query']!);
    if (hits.isEmpty) return ToolOutput('No past conversations mention "${a['query']}".');
    return ToolOutput([
      'Found ${hits.length} conversation${hits.length == 1 ? '' : 's'}:',
      for (final h in hits.take(6))
        '- **${h.conversation.title}** (${formatListDate(h.conversation.updatedAt)})'
            '${h.snippet == null ? '' : ': ${h.snippet}'}',
    ].join('\n'));
  }
}

/// All tools, in router order.
const List<RaphaelTool> allTools = [
  CalculatorTool(),
  ConvertTool(),
  DateTimeTool(),
  CreateNoteTool(),
  FindNotesTool(),
  CreateReminderTool(),
  ListRemindersTool(),
  AddEventTool(),
  AddTaskTool(),
  ShowAgendaTool(),
  SummarizeTool(),
  ReadDocumentTool(),
  SaveNoteToFileTool(),
  SearchConversationsTool(),
  OpenAppTool(),
  ReadMessagesTool(),
  ReplyMessageTool(),
  SetAlarmTool(),
  CallContactTool(),
  NavigateTool(),
  AddExpenseTool(),
  SpendingSummaryTool(),
  EditLastExpenseTool(),
  DeleteLastExpenseTool(),
  AddIncomeTool(),
  IncomeSummaryTool(),
  DeleteLastIncomeTool(),
  SetGoalTool(),
  GoalProgressTool(),
  DeleteGoalTool(),
  TravelTimeTool(),
  ShowAlarmsTool(),
  WebSearchTool(),
];
