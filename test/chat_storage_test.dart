import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raphael/features/chat/chat_controller.dart';
import 'package:raphael/features/chat/chat_models.dart';
import 'package:raphael/features/chat/data/chat_database.dart';
import 'package:raphael/features/chat/data/chat_repository.dart';

import 'support/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory tmp;
  late File dbFile;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('raphael_db_');
    dbFile = File('${tmp.path}${Platform.pathSeparator}chat.sqlite');
  });
  tearDown(() async => tmp.delete(recursive: true));

  DriftChatRepository open() =>
      DriftChatRepository(ChatDatabase(NativeDatabase(dbFile)));

  Future<void> settle(ChatController c) async {
    for (var i = 0; i < 100 && c.isBusy; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  group('DriftChatRepository', () {
    test('persists conversations and ordered messages across reopen', () async {
      final repo = open();
      final c = Conversation(id: 'c1', createdAt: DateTime(2026, 1, 1), title: 'First');
      final t = DateTime(2026, 1, 1, 10);
      final msgs = [
        ChatMessage(id: 'm1', role: ChatRole.user, text: 'Hello', createdAt: t),
        ChatMessage(
          id: 'm2',
          role: ChatRole.assistant,
          text: '**Hi**, Master.',
          createdAt: t, // same timestamp: order must come from position
          modelName: 'Qwen3.5 0.8B',
          generationMs: 1234,
          status: MessageStatus.stopped,
        ),
      ];
      for (var i = 0; i < msgs.length; i++) {
        await repo.saveMessage(c, msgs[i], i);
      }
      await repo.close();

      final again = open();
      final list = await again.conversations();
      expect(list.single.title, 'First');
      final loaded = await again.messages('c1');
      expect(loaded.map((m) => m.text), ['Hello', '**Hi**, Master.']);
      expect(loaded[1].modelName, 'Qwen3.5 0.8B');
      expect(loaded[1].generationMs, 1234);
      expect(loaded[1].status, MessageStatus.stopped);
      expect(loaded[1].role, ChatRole.assistant);
      await again.close();
    });

    test('rename, search, delete cascade', () async {
      final repo = open();
      final a = Conversation(id: 'a', createdAt: DateTime(2026), title: 'Cooking');
      final b = Conversation(id: 'b', createdAt: DateTime(2026), title: 'Travel');
      await repo.saveMessage(a, ChatMessage(id: '1', role: ChatRole.user,
          text: 'How do I bake bread?', createdAt: DateTime(2026, 1, 2)), 0);
      await repo.saveMessage(b, ChatMessage(id: '2', role: ChatRole.user,
          text: 'Best time to visit Kyoto (100% sure)?', createdAt: DateTime(2026, 1, 3)), 0);

      expect((await repo.conversations()).first.id, 'b'); // newest first

      a.title = 'Baking';
      await repo.saveConversation(a);
      expect((await repo.search('bak')).single.conversation.title, 'Baking');

      final hit = (await repo.search('kyoto')).single;
      expect(hit.conversation.id, 'b');
      expect(hit.snippet, contains('Kyoto'));
      expect((await repo.search('100%')).single.conversation.id, 'b');
      expect(await repo.search('_'), isEmpty); // wildcard chars are literal
      expect(await repo.search('zzz'), isEmpty);

      await repo.deleteConversation('b');
      expect(await repo.messages('b'), isEmpty); // cascade
      expect((await repo.conversations()).single.id, 'a');
      await repo.close();
    });
  });

  group('ChatController with storage', () {
    test('send saves user message and reply with model info', () async {
      final repo = open();
      final chat = ChatController(FakeResponder(reply: 'Hello Master.'), repo);
      await chat.init();
      chat.send('Hi there');
      await settle(chat);

      final saved = await repo.messages(chat.active.id);
      expect(saved.map((m) => m.text), ['Hi there', 'Hello Master.']);
      expect(saved.last.modelName, 'Fake model');
      expect(saved.last.generationMs, isNotNull);
      expect((await repo.conversations()).single.title, 'Hi there');
      chat.dispose();
      await repo.close();

      // A fresh controller restores the conversation on startup.
      final repo2 = open();
      final chat2 = ChatController(FakeResponder(), repo2);
      await chat2.init();
      expect(chat2.active.title, 'Hi there');
      expect(chat2.active.messages.length, 2);
      chat2.dispose();
      await repo2.close();
    });

    test('stop keeps and saves the partial reply as stopped', () async {
      final repo = open();
      final responder = FakeResponder(reply: List.filled(40, 'word').join(' '));
      final chat = ChatController(responder, repo);
      await chat.init();
      chat.send('Long please');
      await Future<void>.delayed(const Duration(milliseconds: 320));
      expect(chat.streamingMessage, isNotNull);
      chat.stop();
      expect(chat.isBusy, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final saved = await repo.messages(chat.active.id);
      expect(saved.last.status, MessageStatus.stopped);
      expect(saved.last.text, isNotEmpty);
      expect(saved.last.text.split(' ').length, lessThan(40));
      chat.dispose();
      await repo.close();
    });

    test('regenerate replaces the last reply', () async {
      final repo = open();
      final responder = FakeResponder(reply: 'First answer.');
      final chat = ChatController(responder, repo);
      await chat.init();
      chat.send('Question');
      await settle(chat);
      final oldId = chat.active.messages.last.id;
      expect(chat.canRegenerate, isTrue);

      responder.reply = 'Second answer.';
      await chat.regenerate();
      await settle(chat);

      expect(chat.active.messages.map((m) => m.text), ['Question', 'Second answer.']);
      expect(responder.lastHistory!.map((m) => m.text), ['Question']);
      final saved = await repo.messages(chat.active.id);
      expect(saved.map((m) => m.text), ['Question', 'Second answer.']);
      expect(saved.any((m) => m.id == oldId), isFalse);
      chat.dispose();
      await repo.close();
    });

    test('rename, delete, empty chats are not stored', () async {
      final repo = open();
      final chat = ChatController(FakeResponder(), repo);
      await chat.init();
      chat.newConversation();
      expect(await repo.conversations(), isEmpty);

      chat.send('Keep me');
      await settle(chat);
      final id = chat.active.id;
      await chat.rename(id, '  Renamed  ');
      expect((await repo.conversations()).single.title, 'Renamed');

      await chat.delete(id);
      expect(await repo.conversations(), isEmpty);
      expect(chat.active.messages, isEmpty);
      chat.dispose();
      await repo.close();
    });
  });
}
