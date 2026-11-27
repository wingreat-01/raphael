import 'dart:io';

import 'package:drift/drift.dart'
    show OpeningDetails, QueryExecutor, QueryExecutorUser, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raphael/features/ai/persona.dart';
import 'package:raphael/features/chat/chat_models.dart';
import 'package:raphael/features/chat/data/chat_database.dart';
import 'package:raphael/features/chat/data/chat_repository.dart';
import 'package:raphael/features/memory/memory_extractor.dart';
import 'package:raphael/features/memory/memory_models.dart';
import 'package:raphael/features/memory/memory_repository.dart';
import 'package:raphael/features/memory/memory_service.dart';
import 'package:raphael/features/memory/memory_text.dart';

import 'support/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('memory text helpers', () {
    test('only personal statements trigger extraction', () {
      expect(worthExtracting('I am a nurse at a hospital'), isTrue);
      expect(worthExtracting('Please always answer briefly'), isTrue);
      expect(worthExtracting('My cat is called Mochi'), isTrue);
      expect(worthExtracting('Remember that the meeting is on Friday'), isTrue);
      expect(worthExtracting('What is 12 times 7?'), isFalse);
      expect(worthExtracting('Explain how vaccines work'), isFalse);
      expect(worthExtracting('hi'), isFalse);
    });
    test('keywords and similarity', () {
      expect(keywords('The user prefers short answers!'), ['prefer', 'short', 'answer']);
      expect(jaccard('The user likes tea', 'The user likes tea'), 1);
      expect(jaccard('The user likes tea', 'The car is red'), 0);
    });
  });

  late Directory tmp;
  late File dbFile;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('raphael_mem_');
    dbFile = File('${tmp.path}${Platform.pathSeparator}raphael.sqlite');
  });
  tearDown(() async => tmp.delete(recursive: true));

  (MemoryService, ChatDatabase) open({
    FakeMemoryLearner? learner,
    bool autoLearn = true,
    bool semantic = true,
  }) {
    final db = ChatDatabase(NativeDatabase(dbFile));
    return (
      MemoryService(
        repository: DriftMemoryRepository(db),
        learner: learner ?? FakeMemoryLearner(),
        embedder: semantic ? FakeEmbedder() : null,
        autoLearn: () => autoLearn,
      ),
      db,
    );
  }

  test('memories persist across an app restart (database reopened)', () async {
    var (mem, db) = open();
    await mem.load();
    await mem.add(kind: MemoryKind.personal, content: 'The user is a nurse.');
    await mem.add(kind: MemoryKind.instruction, content: 'The user wants concise answers.');
    expect(mem.items, hasLength(2));
    mem.dispose();
    await db.close();

    // "Restart": a brand-new connection and service on the same file.
    (mem, db) = open();
    await mem.load();
    expect(mem.items.map((m) => m.content),
        containsAll(['The user is a nurse.', 'The user wants concise answers.']));
    final nurse = mem.items.firstWhere((m) => m.content.contains('nurse'));
    expect(nurse.kind, MemoryKind.personal);
    expect(nurse.source, MemorySource.manual);
    expect(nurse.embedding, isNotNull, reason: 'vector stored as a blob');
    expect(nurse.embedding, hasLength(FakeEmbedder.dims));
    mem.dispose();
    await db.close();
  });

  test('duplicates are skipped and near-duplicates merged', () async {
    final (mem, db) = open(semantic: false);
    await mem.load();
    final (a, _) = await mem.add(kind: MemoryKind.preference, content: 'The user prefers short answers.');
    expect(a, SaveOutcome.added);
    final (b, _) = await mem.add(kind: MemoryKind.preference, content: 'the user prefers short answers');
    expect(b, SaveOutcome.duplicate);
    final (c, item) = await mem.add(
        kind: MemoryKind.preference, content: 'The user prefers short answers with examples.');
    expect(c, SaveOutcome.updated);
    expect(item.content, 'The user prefers short answers with examples.');
    final (d, _) = await mem.add(kind: MemoryKind.personal, content: 'The user lives in Cebu.');
    expect(d, SaveOutcome.added);
    expect(mem.items, hasLength(2));
    mem.dispose();
    await db.close();
  });

  test('retrieval: instructions always, profile within budget, projects when relevant',
      () async {
    final (mem, db) = open();
    await mem.load();
    await mem.add(kind: MemoryKind.instruction, content: 'The user wants replies in English.');
    await mem.add(kind: MemoryKind.personal, content: 'The user is a nurse.');
    await mem.add(kind: MemoryKind.project, content: 'The user is building a Flutter app called RAPHAEL.');
    await mem.add(kind: MemoryKind.reference, content: 'The user keeps the router password in the blue notebook.');

    final cooking = await mem.contextFor('Give me a pasta recipe');
    expect(cooking.instructions.single.content, contains('English'));
    expect(cooking.notes.map((m) => m.kind), [MemoryKind.personal]);

    final project = await mem.contextFor('How should I structure my Flutter app?');
    expect(project.notes.map((m) => m.content), contains(contains('Flutter app')));
    expect(project.notes.any((m) => m.content.contains('router')), isFalse);

    final pw = await mem.contextFor('Where is my router password?');
    expect(pw.notes.any((m) => m.content.contains('router')), isTrue);

    // Use is tracked.
    expect(mem.items.firstWhere((m) => m.kind == MemoryKind.instruction).useCount, 3);
    mem.dispose();
    await db.close();
  });

  test('learning: gated, respects the setting, saves and announces', () async {
    final learner = FakeMemoryLearner();
    var (mem, db) = open(learner: learner, autoLearn: false);
    await mem.load();
    expect(await mem.learnFromTurn('I am a nurse.', 'c1'), isEmpty);
    expect(learner.calls, isEmpty, reason: 'disabled by the user');
    mem.dispose();
    await db.close();

    (mem, db) = open(learner: learner);
    await mem.load();
    expect(await mem.learnFromTurn('What is the capital of France?', 'c1'), isEmpty);
    expect(learner.calls, isEmpty, reason: 'not a personal statement');

    learner.next = const [
      MemoryCandidate(MemoryKind.personal, 'The user is a nurse.'),
      MemoryCandidate(MemoryKind.preference, 'The user prefers short answers.'),
    ];
    final announced = <String>[];
    final sub = mem.learned.listen((m) => announced.add(m.content));
    final saved = await mem.learnFromTurn('I am a nurse and I prefer short answers.', 'c1');
    expect(saved, hasLength(2));
    expect(saved.every((m) => m.source == MemorySource.auto && m.conversationId == 'c1'), isTrue);

    // Repeating the same facts adds nothing new.
    expect(await mem.learnFromTurn('I am a nurse, I prefer short answers.', 'c2'), isEmpty);
    await Future<void>.delayed(Duration.zero);
    expect(announced, hasLength(2));
    await sub.cancel();
    mem.dispose();
    await db.close();
  });

  test('conversation summaries are created once and refreshed', () async {
    final learner = FakeMemoryLearner();
    final (mem, db) = open(learner: learner);
    await mem.load();
    final c = Conversation(id: 'conv', createdAt: DateTime.now());
    for (var i = 0; i < 4; i++) {
      c.messages.add(ChatMessage(id: 'u$i', role: ChatRole.user, text: 'Question $i', createdAt: DateTime.now()));
    }
    expect(await mem.summarizeConversation(c), isNull, reason: 'too short');
    for (var i = 0; i < 4; i++) {
      c.messages.add(ChatMessage(id: 'a$i', role: ChatRole.assistant, text: 'Answer $i', createdAt: DateTime.now()));
    }
    final s1 = await mem.summarizeConversation(c);
    expect(s1!.kind, MemoryKind.summary);
    learner.summary = 'The user asked about testing and chose Drift.';
    final s2 = await mem.summarizeConversation(c);
    expect(s2!.id, s1.id);
    expect(mem.items.where((m) => m.kind == MemoryKind.summary), hasLength(1));
    expect(mem.items.single.content, contains('Drift'));
    mem.dispose();
    await db.close();
  });

  test('edit, delete and clear all', () async {
    final (mem, db) = open();
    await mem.load();
    final (_, a) = await mem.add(kind: MemoryKind.personal, content: 'The user is a nurse.');
    await mem.add(kind: MemoryKind.project, content: 'The user is writing a novel.');
    await mem.edit(a, content: 'The user is a pediatric nurse.', kind: MemoryKind.personal);
    expect((await DriftMemoryRepository(db).all()).map((m) => m.content),
        contains('The user is a pediatric nurse.'));
    await mem.delete(a.id);
    expect(mem.items, hasLength(1));
    await mem.clearAll();
    expect(mem.items, isEmpty);
    expect(await DriftMemoryRepository(db).all(), isEmpty);
    mem.dispose();
    await db.close();
  });

  test('upgrading a version 1 database keeps chats and adds memory', () async {
    // Build a v1 database (Phase 3/4 layout) with one conversation.
    final v1 = NativeDatabase(dbFile, setup: (raw) {
      raw.execute('CREATE TABLE conversations (id TEXT NOT NULL PRIMARY KEY, title TEXT NOT NULL, '
          'created_at TEXT NOT NULL, updated_at TEXT NOT NULL)');
      raw.execute('CREATE TABLE messages (id TEXT NOT NULL PRIMARY KEY, conversation_id TEXT NOT NULL '
          'REFERENCES conversations (id) ON DELETE CASCADE, position INTEGER NOT NULL, role TEXT NOT NULL, '
          'content TEXT NOT NULL, created_at TEXT NOT NULL, status TEXT NOT NULL, model_name TEXT, '
          'generation_ms INTEGER)');
      raw.execute("INSERT INTO conversations VALUES ('c1', 'Old chat', '2026-11-01T10:00:00.000', '2026-11-01T10:00:00.000')");
      raw.execute('PRAGMA user_version = 1');
    });
    await v1.ensureOpen(_NoUser());
    await v1.close();

    final db = ChatDatabase(NativeDatabase(dbFile));
    expect((await DriftChatRepository(db).conversations()).single.title, 'Old chat');
    await DriftMemoryRepository(db).save(MemoryItem(
      id: 'm1',
      kind: MemoryKind.personal,
      content: 'The user is a nurse.',
      source: MemorySource.manual,
      createdAt: DateTime.now(),
    ));
    expect(await DriftMemoryRepository(db).all(), hasLength(1));
    await db.close();
  });

  test('prompt: notes are framed as private and not to be recited', () {
    final now = DateTime.now();
    final ctx = MemoryContext(
      [MemoryItem(id: 'i', kind: MemoryKind.instruction, content: 'The user wants replies in Tagalog.', source: MemorySource.manual, createdAt: now)],
      [MemoryItem(id: 'n', kind: MemoryKind.personal, content: 'The user is a nurse.', source: MemorySource.auto, createdAt: now)],
    );
    final p = RaphaelPersona.systemPrompt(addressAsMaster: true, memory: ctx);
    expect(p, contains('do not recite or list them'));
    expect(p, contains('- The user wants replies in Tagalog.'));
    expect(p, contains('- The user is a nurse.'));
    final none = RaphaelPersona.systemPrompt(addressAsMaster: true);
    expect(none, isNot(contains('What you know about the user')));
  });
}

/// Minimal executor user for opening a raw v1 database.
class _NoUser implements QueryExecutorUser {
  @override
  int get schemaVersion => 1;
  @override
  Future<void> beforeOpen(QueryExecutor executor, OpeningDetails details) async {}
}
