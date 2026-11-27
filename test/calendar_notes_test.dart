// Phone calendar in the agenda / add event, and notes looked up by date.
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raphael/features/chat/chat_models.dart';
import 'package:raphael/features/chat/data/chat_database.dart';
import 'package:raphael/features/chat/data/chat_repository.dart';
import 'package:raphael/features/tools/core/tool.dart';
import 'package:raphael/features/tools/core/tool_agent.dart';
import 'package:raphael/features/tools/core/tool_planner.dart';
import 'package:raphael/features/tools/core/tools_catalog.dart';
import 'package:raphael/features/tools/data/reminder_service.dart';
import 'package:raphael/features/tools/data/tools_repository.dart';
import 'package:raphael/features/tools/phone/phone_calendar.dart';
import 'package:raphael/features/tools/util/day_range.dart';

import 'support/fakes.dart';

class FakeCalendar implements PhoneCalendarAccess {
  bool granted = false;
  bool willGrant = true;
  int prompts = 0;
  final stored = <PhoneEvent>[];
  final added = <(String, DateTime, DateTime)>[];

  @override
  bool get isSupported => true;
  @override
  Future<bool> hasPermission() async => granted;
  @override
  Future<bool> requestPermission() async {
    prompts++;
    return granted = willGrant;
  }

  @override
  Future<List<PhoneEvent>?> events(DateTime from, DateTime to) async => granted
      ? stored.where((e) => e.start.isBefore(to) && e.end.isAfter(from)).toList()
      : null;

  @override
  Future<String?> addEvent(String title, DateTime start, DateTime end, {String? location}) async {
    added.add((title, start, end));
    return 'chad@gmail.com';
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  // Friday 13 November 2026, 15:00.
  final now = DateTime(2026, 11, 13, 15);

  group('DayRange', () {
    test('everyday phrases', () {
      expect(DayRange.parse('yesterday', now)!.from, DateTime(2026, 11, 12));
      expect(DayRange.parse('tomorrow', now)!.from, DateTime(2026, 11, 14));
      final lastWeek = DayRange.parse('last week', now)!;
      expect((lastWeek.from, lastWeek.to), (DateTime(2026, 11, 2), DateTime(2026, 11, 9)));
      expect(DayRange.parse('next week', now)!.from, DateTime(2026, 11, 16));
    });

    test('notes read dates backwards, schedules forwards', () {
      expect(DayRange.parse('Nov 10', now, preferPast: true)!.from, DateTime(2026, 11, 10));
      expect(DayRange.parse('December 25', now, preferPast: true)!.from, DateTime(2025, 12, 25));
      expect(DayRange.parse('December 25', now)!.from, DateTime(2026, 12, 25));
      expect(DayRange.parse('monday', now, preferPast: true)!.from, DateTime(2026, 11, 9));
      expect(DayRange.parse('on November 10', now, preferPast: true)!.from, DateTime(2026, 11, 10));
      expect(DayRange.parse('gibberish words', now), isNull);
    });
  });

  group('tools', () {
    late ChatDatabase db;
    late ToolsRepository repo;
    late FakeCalendar calendar;
    late ToolAgent agent;
    late FakeToolPlanner planner;

    setUp(() {
      db = ChatDatabase(NativeDatabase.memory());
      repo = ToolsRepository(db);
      calendar = FakeCalendar();
      planner = FakeToolPlanner();
      agent = ToolAgent(
        tools: allTools,
        planner: planner,
        context: ToolContext(
          repo: repo,
          reminders: ReminderService(repo, FakeReminderNotifier(), clock: () => now),
          searchChats: DriftChatRepository(db).search,
          summarize: (t) async => t,
          pickDocument: () async => null,
          saveFile: (_, _) async => null,
          calendar: calendar,
          clock: () => now,
        ),
      );
    });
    tearDown(() => db.close());

    Future<ToolOutcome?> run(String message, String tool, Map<String, String> args) {
      planner.next = ToolRequest(tool, args);
      return agent.handle(message);
    }

    Future<void> noteOn(DateTime day, String title, String content) async {
      final n = await repo.addNote(title, content);
      await (db.update(db.notes)..where((t) => t.id.equals(n.id)))
          .write(NotesCompanion(createdAt: Value(day), updatedAt: Value(day)));
    }

    test('notes from a specific day', () async {
      await noteOn(DateTime(2026, 11, 10, 9), 'Wifi', 'password is moonlight42');
      await noteOn(DateTime(2026, 11, 12, 20), 'Groceries', 'eggs and rice');
      final o = (await run('Read my notes from November 10', 'find_notes', {'when': 'November 10'}))!;
      expect(o.record.status, ToolCallStatus.done);
      expect(o.record.result, contains('Wifi'));
      expect(o.record.result, isNot(contains('Groceries')));

      final y = (await run('What did I write down yesterday?', 'find_notes', {'when': 'yesterday'}))!;
      expect(y.record.result, contains('Groceries'));

      final none = (await run('notes from last week', 'find_notes', {'when': 'last week'}))!;
      expect(none.record.result, contains('No notes from Last week'));
    });

    test('agenda includes phone calendar events, sorted, after permission', () async {
      await repo.addAgenda(AgendaKind.event, 'Gym', DateTime(2026, 11, 14, 7), DateTime(2026, 11, 14, 8));
      calendar.stored.addAll([
        PhoneEvent(title: 'Team call', start: DateTime(2026, 11, 14, 10), end: DateTime(2026, 11, 14, 11),
            allDay: false, location: 'Zoom'),
        PhoneEvent(title: 'Ana birthday', start: DateTime(2026, 11, 14), end: DateTime(2026, 11, 15),
            allDay: true),
      ]);
      final o = (await run('What is on my calendar tomorrow?', 'show_agenda', {'when': 'tomorrow'}))!;
      expect(calendar.prompts, 1, reason: 'asked for permission once');
      final lines = o.record.result!.split('\n');
      expect(lines[0], contains('Ana birthday'));
      expect(lines[0], contains('all day'));
      expect(lines[1], contains('Gym'));
      expect(lines[2], contains('Team call'));
      expect(lines[2], contains('@ Zoom'));
    });

    test('without calendar permission the agenda says so', () async {
      calendar.willGrant = false;
      final o = (await run('my calendar today', 'show_agenda', {'when': 'today'}))!;
      expect(o.record.result, contains('Calendar permission was not given'));
    });

    test('add_event goes to the phone calendar after confirmation', () async {
      final o = (await run('Add a meeting with Ana on Friday at 3pm', 'add_event',
          {'title': 'Meeting with Ana', 'when': 'Friday 3pm'}))!;
      expect(o.record.status, ToolCallStatus.pending);
      expect(calendar.added, isEmpty);
      final done = await agent.execute(o.record);
      expect(done.record.status, ToolCallStatus.done);
      expect(calendar.added.single.$1, 'Meeting with Ana');
      expect(calendar.added.single.$2.hour, 15);
      expect(done.record.result, contains('chad@gmail.com calendar'));
      expect(await repo.agenda(), isEmpty, reason: 'not duplicated in RAPHAEL agenda');
    });

    test('add_event falls back to RAPHAEL agenda when permission is refused', () async {
      calendar.willGrant = false;
      final o = (await run('Add a meeting with Ana on Friday at 3pm', 'add_event',
          {'title': 'Meeting with Ana', 'when': 'Friday 3pm'}))!;
      final done = await agent.execute(o.record);
      expect(done.record.result, contains('RAPHAEL agenda only'));
      expect((await repo.agenda()).single.title, 'Meeting with Ana');
    });
  });
}
