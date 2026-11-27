import 'dart:io';

import 'package:drift/drift.dart'
    show OpeningDetails, QueryExecutor, QueryExecutorUser, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raphael/features/chat/chat_controller.dart';
import 'package:raphael/features/chat/chat_models.dart';
import 'package:raphael/features/chat/data/chat_database.dart';
import 'package:raphael/features/chat/data/chat_repository.dart';
import 'package:raphael/features/tools/core/tool.dart';
import 'package:raphael/features/tools/core/tool_agent.dart';
import 'package:raphael/features/tools/core/tool_planner.dart';
import 'package:raphael/features/tools/core/tools_catalog.dart';
import 'package:raphael/features/tools/data/reminder_service.dart';
import 'package:raphael/features/tools/data/tools_repository.dart';
import 'package:raphael/features/tools/util/document_text.dart';

import 'support/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  // Tuesday 10 November 2026, 14:30.
  final now = DateTime(2026, 11, 10, 14, 30);

  late ChatDatabase db;
  late ToolsRepository repo;
  late FakeReminderNotifier notifier;
  late ToolContext ctx;
  late ToolAgent agent;
  late FakeToolPlanner planner;
  String? saved;

  setUp(() {
    db = ChatDatabase(NativeDatabase.memory());
    repo = ToolsRepository(db);
    notifier = FakeReminderNotifier();
    saved = null;
    ctx = ToolContext(
      repo: repo,
      reminders: ReminderService(repo, notifier, clock: () => now),
      searchChats: DriftChatRepository(db).search,
      summarize: (t) async => '- Summary of ${t.split(' ').length} words',
      pickDocument: () async => const LocalDocument('plan.txt', 'Phase one ships in May. Phase two in June.'),
      saveFile: (name, content) async {
        saved = content;
        return '/storage/$name';
      },
      clock: () => now,
    );
    planner = FakeToolPlanner();
    agent = ToolAgent(tools: allTools, planner: planner, context: ctx);
  });
  tearDown(() => db.close());

  Future<ToolOutcome?> ask(String tool, Map<String, String> args) {
    planner.next = ToolRequest(tool, args);
    // The user's message contains the values, as in real use.
    return agent.handle(args.isEmpty ? 'test' : args.values.join(' '));
  }

  group('read-only tools run immediately with real results', () {
    test('calculator', () async {
      final o = (await ask('calculate', {'expression': '1500 * 25'}))!;
      expect(o.record.status, ToolCallStatus.done);
      expect(o.record.result, '1500 * 25 = 37,500');
      expect(o.explain, isTrue);
    });
    test('calculator error is reported, not faked', () async {
      final o = (await ask('calculate', {'expression': '5 / 0'}))!;
      expect(o.record.status, ToolCallStatus.failed);
      expect(o.record.result, contains('Division by zero'));
    });
    test('unit converter', () async {
      final o = (await ask('convert_units', {'value': '26.2', 'from': 'miles', 'to': 'km'}))!;
      expect(o.record.result, '26.2 miles = 42.1648128 kilometres');
    });
    test('date and time', () async {
      final o = (await ask('date_time', {}))!;
      expect(o.record.result, startsWith('It is 2:30 PM on Tuesday, 10 November 2026'));
      final xmas = (await ask('date_time', {'when': '25 December'}))!;
      expect(xmas.record.result, 'Friday, 25 December 2026 is in 45 days.');
    });
  });

  group('notes', () {
    test('create, find and export', () async {
      final o = (await ask('create_note', {'text': 'The wifi password is moonlight42'}))!;
      expect(o.record.status, ToolCallStatus.done);
      expect((await repo.notes()).single.content, 'The wifi password is moonlight42');

      final found = (await ask('find_notes', {'query': 'wifi'}))!;
      expect(found.record.result, contains('moonlight42'));
      final none = (await ask('find_notes', {'query': 'garden'}))!;
      expect(none.record.result, 'No notes match "garden".');

      final exp = (await ask('save_to_file', {'query': 'wifi'}))!;
      expect(exp.record.status, ToolCallStatus.done);
      expect(exp.record.result, contains('/storage/'));
      expect(saved, contains('moonlight42'));
    });
  });

  group('reminders need confirmation and really schedule', () {
    test('pending until confirmed, then stored and scheduled', () async {
      final o = (await ask('create_reminder', {'text': 'Check my inventory', 'when': 'tomorrow'}))!;
      expect(o.record.status, ToolCallStatus.pending);
      expect(o.record.detail, 'Check my inventory · Wed 11 Nov, 9:00 AM');
      expect(notifier.scheduled, isEmpty, reason: 'nothing happens before confirm');
      expect(await repo.reminders(), isEmpty);

      final done = await agent.execute(o.record);
      expect(done.record.status, ToolCallStatus.done);
      expect(done.record.result, contains('Reminder set for Wed 11 Nov, 9:00 AM'));
      final row = (await repo.reminders()).single;
      expect(row.text_, 'Check my inventory');
      expect(row.dueAt, DateTime(2026, 11, 11, 9));
      expect(row.delivery, 'exact');
      expect(notifier.scheduled[row.id]!.$2, DateTime(2026, 11, 11, 9));
    });

    test('with "Ask before acting" off, actions run at once', () async {
      final auto = ToolAgent(tools: allTools, planner: planner, context: ctx, askBeforeActing: () => false);
      planner.next = const ToolRequest('create_reminder', {'text': 'Drink water', 'when': 'in 5 minutes'});
      final o = (await auto.handle('Remind me to drink water in 5 minutes'))!;
      expect(o.record.status, ToolCallStatus.done, reason: 'no Confirm needed');
      expect((await repo.reminders()).single.text_, 'Drink water');
    });

    test('replies to other people always wait for Confirm', () async {
      final auto = ToolAgent(tools: allTools, planner: planner, context: ctx, askBeforeActing: () => false);
      planner.next = const ToolRequest('reply_message', {'to': 'Ana', 'text': 'on my way'});
      final o = (await auto.handle('reply to Ana on my way'))!;
      expect(o.record.status, ToolCallStatus.pending);
    });

    test('blocked notifications fail honestly and store nothing', () async {
      notifier.blocked = true;
      final o = (await ask('create_reminder', {'text': 'Call Ana', 'when': 'in 2 hours'}))!;
      final r = await agent.execute(o.record);
      expect(r.record.status, ToolCallStatus.failed);
      expect(r.record.result, contains('Notifications are turned off'));
      expect(await repo.reminders(includeDone: true), isEmpty);
    });

    test('unclear or past times are rejected before anything runs', () async {
      final vague = (await ask('create_reminder', {'text': 'x', 'when': 'sometime'}))!;
      expect(vague.record.status, ToolCallStatus.failed);
      expect(vague.record.result, contains('could not tell'));
      final past = (await ask('create_reminder', {'text': 'x', 'when': 'today at 8am'}))!;
      expect(past.record.status, ToolCallStatus.failed);
      expect(past.record.result, contains('already passed'));
    });
  });

  group('agenda', () {
    test('events and tasks are confirmed, stored and listed', () async {
      final ev = (await ask('add_event', {'title': 'Meeting with Ana', 'when': 'Friday 3pm'}))!;
      expect(ev.record.status, ToolCallStatus.pending);
      expect(ev.record.detail, 'Meeting with Ana · Fri 13 Nov, 3:00 PM – 4:00 PM');
      await agent.execute(ev.record);

      final task = (await ask('add_task', {'title': 'Buy printer ink', 'when': 'friday'}))!;
      await agent.execute(task.record);
      final undated = (await ask('add_task', {'title': 'Clean desk'}))!;
      await agent.execute(undated.record);

      final fri = (await ask('show_agenda', {'when': 'friday'}))!;
      expect(fri.record.result, contains('Fri 13 Nov, 3:00 PM: Meeting with Ana'));
      expect(fri.record.result, contains('☐ Buy printer ink'));
      expect(fri.record.result, contains('Open tasks without a date'));
      final today = (await ask('show_agenda', {}))!;
      expect(today.record.result, isNot(contains('Meeting')));
    });
  });

  group('documents, summaries and conversation search', () {
    test('open a document, then summarize it', () async {
      final none = (await ask('summarize', {}))!;
      expect(none.record.status, ToolCallStatus.failed, reason: 'nothing to summarize yet');
      final open = (await ask('read_document', {}))!;
      expect(open.record.result, contains('Opened "plan.txt" (9 words)'));
      final sum = (await ask('summarize', {'source': 'document'}))!;
      expect(sum.record.result, '- Summary of 9 words');
    });

    test('search past conversations', () async {
      final chats = DriftChatRepository(db);
      final c = Conversation(id: 'c1', createdAt: now, title: 'Database choice');
      await chats.saveMessage(c, ChatMessage(id: 'm', role: ChatRole.user,
          text: 'Should we use Drift for storage?', createdAt: now), 0);
      final o = (await ask('search_conversations', {'query': 'drift'}))!;
      expect(o.record.result, contains('Database choice'));
    });
  });

  test('unknown tools and planner failures fall back to normal chat', () async {
    planner.next = const ToolRequest('launch_rockets', {});
    expect(await agent.handle('x'), isNull);
    planner.next = null;
    expect(await agent.handle('hello'), isNull);
  });

  group('LlmToolPlanner shortcuts and gate (no model needed)', () {
    final p = LlmToolPlanner(keylessAi(), allTools);
    test('arithmetic and time questions skip the model', () async {
      final calc = (await p.plan('1500 * 25'))!;
      expect(calc.tool, 'calculate');
      expect(calc.args['expression'], '1500 * 25');
      expect((await p.plan('Raphael, what is 12.5% of 80?')), isNull,
          reason: 'needs the router; no model loaded -> falls back');
      expect((await p.plan('what time is it?'))!.tool, 'date_time');
    }, skip: false);
    test('ordinary chat never reaches the router', () {
      expect(LlmToolPlanner.mightNeedTool('Tell me a story about dragons'), isFalse);
      expect(LlmToolPlanner.mightNeedTool('remind me to call mom at 6'), isTrue);
      expect(LlmToolPlanner.mightNeedTool('convert 5 miles to km'), isTrue);
      expect(LlmToolPlanner.mightNeedTool('what is 7 x 8'), isTrue);
      // Times and dates: possibly an event or reminder.
      expect(LlmToolPlanner.mightNeedTool('set the photo booth to 1pm on November 15'), isTrue);
      expect(LlmToolPlanner.mightNeedTool('dentist 15 Dec'), isTrue);
      expect(LlmToolPlanner.mightNeedTool('lunch with Ana tomorrow'), isTrue);
      expect(LlmToolPlanner.mightNeedTool('How are you today?'), isFalse);
      expect(LlmToolPlanner.mightNeedTool('I may be late'), isFalse, reason: '"may" alone is not a date');
    });
  });

  group('chat flow with tools', () {
    late ChatController chat;
    late FakeResponder responder;

    setUp(() async {
      responder = FakeResponder(reply: 'That is thirty-seven thousand five hundred.');
      chat = ChatController(responder, DriftChatRepository(db))..tools = agent;
      await chat.init();
    });
    tearDown(() => chat.dispose());

    Future<void> settle() async {
      for (var i = 0; i < 100 && chat.isBusy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }

    test('calculator result is explained by the model with the real value', () async {
      planner.next = const ToolRequest('calculate', {'expression': '1500 * 25'});
      chat.send('Raphael, calculate 1500 multiplied by 25.');
      await settle();
      final reply = chat.active.messages.last;
      expect(reply.tool!.status, ToolCallStatus.done);
      expect(reply.tool!.result, '1500 * 25 = 37,500');
      expect(responder.lastToolNote, '1500 * 25 = 37,500');
      expect(reply.text, 'That is thirty-seven thousand five hundred.');
      final stored = await DriftChatRepository(db).messages(chat.active.id);
      expect(stored.last.tool!.result, '1500 * 25 = 37,500', reason: 'tool card is saved');
    });

    test('a follow-up updates a waiting card instead of being chat', () async {
      planner.next = const ToolRequest('add_event', {'title': 'Photo booth', 'when': 'November 15'});
      chat.send('Add photo booth to my calendar on November 15');
      await settle();
      final first = chat.active.messages.last;
      expect(first.tool!.status, ToolCallStatus.pending);

      // "set the time to 1pm" has no tool keyword: the waiting card gives context.
      planner.next = const ToolRequest('add_event', {'title': 'Photo booth', 'when': 'November 15 1pm'});
      chat.send('set the time to 1:00 pm');
      await settle();
      expect(planner.earlier.last, 'Add photo booth to my calendar on November 15');
      final second = chat.active.messages.last;
      expect(second.tool!.status, ToolCallStatus.pending);
      expect(second.tool!.detail, contains('1:00 PM'));
      expect(first.tool!.status, ToolCallStatus.cancelled, reason: 'replaced, not left waiting');
      expect(first.text, contains('Replaced'));
    });

    test('no waiting card: messages are planned without context', () async {
      planner.next = null;
      chat.send('hello there');
      await settle();
      expect(planner.earlier.last, isNull);
    });

    test('reminder: confirm creates it; cancel creates nothing', () async {
      planner.next = const ToolRequest('create_reminder', {'text': 'Check my inventory', 'when': 'in 1 day'});
      chat.send('Remind me to check my inventory tomorrow');
      await settle();
      var msg = chat.active.messages.last;
      expect(msg.tool!.status, ToolCallStatus.pending);
      expect(msg.text, 'Shall I set this reminder?');
      await chat.confirmTool(msg);
      expect(msg.tool!.status, ToolCallStatus.done);
      expect(msg.text, startsWith('Reminder set for'));
      expect(await repo.reminders(), hasLength(1));

      planner.next = const ToolRequest('create_reminder', {'text': 'Something else', 'when': 'in 2 days'});
      chat.send('Remind me about something else');
      await settle();
      msg = chat.active.messages.last;
      chat.cancelTool(msg);
      expect(msg.tool!.status, ToolCallStatus.cancelled);
      expect(await repo.reminders(), hasLength(1));
    });

    test('messages without a tool get a normal reply', () async {
      planner.next = null;
      chat.send('Tell me a joke');
      await settle();
      expect(chat.active.messages.last.tool, isNull);
      expect(responder.lastToolNote, isNull);
    });
  });

  test('upgrading a version 2 database adds the tool tables', () async {
    final dir = await Directory.systemTemp.createTemp('raphael_v2_');
    final file = File('${dir.path}${Platform.pathSeparator}db.sqlite');
    final v2 = NativeDatabase(file, setup: (raw) {
      raw.execute('CREATE TABLE conversations (id TEXT NOT NULL PRIMARY KEY, title TEXT NOT NULL, '
          'created_at TEXT NOT NULL, updated_at TEXT NOT NULL)');
      raw.execute('CREATE TABLE messages (id TEXT NOT NULL PRIMARY KEY, conversation_id TEXT NOT NULL, '
          'position INTEGER NOT NULL, role TEXT NOT NULL, content TEXT NOT NULL, created_at TEXT NOT NULL, '
          'status TEXT NOT NULL, model_name TEXT, generation_ms INTEGER)');
      raw.execute('CREATE TABLE memories (id TEXT NOT NULL PRIMARY KEY, kind TEXT NOT NULL, content TEXT NOT NULL, '
          'source TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, last_used_at TEXT, '
          'use_count INTEGER NOT NULL DEFAULT 0, conversation_id TEXT, embedding BLOB, embedding_model TEXT)');
      raw.execute("INSERT INTO conversations VALUES ('c1','Old','2026-11-01T10:00:00.000','2026-11-01T10:00:00.000')");
      raw.execute("INSERT INTO messages VALUES ('m1','c1',0,'user','hi','2026-11-01T10:00:00.000','complete',NULL,NULL)");
      raw.execute('PRAGMA user_version = 2');
    });
    await v2.ensureOpen(_V2());
    await v2.close();

    final upgraded = ChatDatabase(NativeDatabase(file));
    final msgs = await DriftChatRepository(upgraded).messages('c1');
    expect(msgs.single.text, 'hi');
    expect(msgs.single.tool, isNull);
    await ToolsRepository(upgraded).addNote('t', 'works');
    expect(await ToolsRepository(upgraded).notes(), hasLength(1));
    await upgraded.close();
    await dir.delete(recursive: true);
  });

  group('grounding: the model cannot invent content', () {
    test('invented note text is rejected; real text passes', () {
      expect(
        ToolAgent.groundedArgs({
          'text': "A thank-you note should express gratitude for the recipient's help",
          'title': 'Thank You Note',
        }, 'What should I write in a thank-you note?'),
        isNull,
      );
      expect(
        ToolAgent.groundedArgs({'text': 'Buy rice and eggs', 'title': 'Shopping list'},
            'Take a note: buy rice and eggs'),
        {'text': 'Buy rice and eggs'},
        reason: 'invented optional title dropped',
      );
    });
    test('events need a title from the message; numbers must be the user\'s', () {
      expect(ToolAgent.groundedArgs({'title': 'Dentist Appointment', 'when': 'Tuesday 10am'},
          'Schedule a dentist appointment next Tuesday at 10am'), isNotNull);
      expect(ToolAgent.groundedArgs({'title': 'Team offsite'}, 'Add an event'), isNull);
      expect(ToolAgent.groundedArgs({'expression': '1500 * 25'}, 'calculate 1500 multiplied by 25'),
          isNotNull);
      expect(ToolAgent.groundedArgs({'expression': '12.5 / 100 * 80'}, 'what is 12.5% of 80'),
          isNotNull, reason: '100 is a known constant');
      expect(ToolAgent.groundedArgs({'expression': '1500 * 26'}, 'calculate 1500 multiplied by 25'),
          isNull);
    });
    test('agent falls back to chat for ungrounded requests', () async {
      planner.next = const ToolRequest('create_note', {'text': 'Some invented advice about letters'});
      expect(await agent.handle('What should I write in a thank-you note?'), isNull);
      expect(await repo.notes(), isEmpty);
    });
  });

  test('"Summarize this:" with pasted text skips the router', () async {
    final p = LlmToolPlanner(keylessAi(), allTools);
    final text = List.filled(30, 'The audit found misplaced pallets.').join(' ');
    final req = (await p.plan('Summarize this: $text'))!;
    expect(req.tool, 'summarize');
    expect(req.args['text'], startsWith('The audit'));
  });
}


class _V2 implements QueryExecutorUser {
  @override
  int get schemaVersion => 2;
  @override
  Future<void> beforeOpen(QueryExecutor executor, OpeningDetails details) async {}
}
