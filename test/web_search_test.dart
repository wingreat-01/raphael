// Web search: the Tavily client, its limits, the tool and when it is used.
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:raphael/features/ai/persona.dart';
import 'package:raphael/features/chat/chat_controller.dart';
import 'package:flutter/material.dart';
import 'package:raphael/features/chat/chat_models.dart';
import 'package:raphael/features/chat/widgets/message_bubble.dart';
import 'package:raphael/features/chat/data/chat_database.dart';
import 'package:raphael/features/chat/data/chat_repository.dart';
import 'package:raphael/features/tools/core/tool.dart';
import 'package:raphael/features/tools/core/tool_agent.dart';
import 'package:raphael/features/tools/core/tool_planner.dart';
import 'package:raphael/features/tools/core/tools_catalog.dart';
import 'package:raphael/features/tools/core/web_tools.dart';
import 'package:raphael/features/tools/data/reminder_service.dart';
import 'package:raphael/features/tools/data/tools_repository.dart';
import 'package:raphael/features/tools/web/web_search.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

final _results = {
  'results': [
    {'title': 'Peso closes at 58.1 vs dollar', 'url': 'https://news.example/peso', 'content': 'The peso closed at 58.10 per dollar on Friday.'},
    {'title': 'BSP rates', 'url': 'https://bsp.example/rates', 'content': 'Reference rate 58.12.'},
    {'title': 'Market wrap', 'url': 'https://wrap.example', 'content': 'Long text ' * 100},
  ],
};

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Tavily client', () {
    late List<Map<String, dynamic>> sent;
    late int status;
    String? key = 'tvly-test';

    TavilySearch tavily({int cap = 40}) => TavilySearch(
          apiKey: () => key,
          dailyCap: cap,
          httpClient: () => MockClient((req) async {
            sent.add(jsonDecode(req.body) as Map<String, dynamic>);
            expect(req.headers['Authorization'], 'Bearer tvly-test');
            return http.Response(status == 200 ? jsonEncode(_results) : '{"detail":"x"}', status);
          }),
        );

    setUp(() {
      sent = [];
      status = 200;
      key = 'tvly-test';
    });

    test('asks for few, short results and never whole pages', () async {
      final r = await tavily().search('peso dollar rate today');
      expect(sent.single['max_results'], 4);
      expect(sent.single['search_depth'], 'basic');
      expect(sent.single['include_raw_content'], isFalse);
      expect(r, hasLength(3));
      expect(r.first.url, 'https://news.example/peso');
      expect(r.last.snippet.length, lessThanOrEqualTo(321), reason: 'excerpts are trimmed');
    });

    test('the same question within 10 minutes is not searched again', () async {
      final t = tavily();
      await t.search('peso rate');
      await t.search('Peso rate ');
      expect(sent, hasLength(1));
      expect((await t.usage()).$1, 1);
    });

    test('a daily cap protects the free allowance', () async {
      final t = tavily(cap: 2);
      await t.search('a');
      await t.search('b');
      await expectLater(t.search('c'),
          throwsA(isA<WebSearchException>().having((e) => e.message, 'm', contains('limit'))));
      expect(sent, hasLength(2));
    });

    test('failures explain themselves', () async {
      status = 401;
      await expectLater(tavily().search('x'),
          throwsA(isA<WebSearchException>().having((e) => e.message, 'm', contains('rejected'))));
      status = 432;
      await expectLater(tavily().search('y'),
          throwsA(isA<WebSearchException>().having((e) => e.message, 'm', contains('allowance'))));
      key = null;
      await expectLater(tavily().search('z'),
          throwsA(isA<WebSearchException>().having((e) => e.message, 'm', contains('Tavily key'))));
      final offline = TavilySearch(
        apiKey: () => 'tvly-test',
        httpClient: () => MockClient((_) => throw const SocketException('offline')),
      );
      await expectLater(offline.search('q'),
          throwsA(isA<WebSearchException>().having((e) => e.message, 'm', contains('No internet'))));
    });
  });

  group('the web_search tool', () {
    late ChatDatabase db;
    late FakeToolPlanner planner;
    late ToolAgent agent;
    late FakeResponder responder;
    late ChatController chat;
    late bool fail;

    setUp(() async {
      db = ChatDatabase(NativeDatabase.memory());
      final repo = ToolsRepository(db);
      fail = false;
      planner = FakeToolPlanner();
      final web = TavilySearch(
        apiKey: () => 'tvly-test',
        httpClient: () => MockClient((_) async =>
            fail ? http.Response('{}', 432) : http.Response(jsonEncode(_results), 200)),
      );
      agent = ToolAgent(
        tools: allTools,
        planner: planner,
        context: ToolContext(
          repo: repo,
          reminders: ReminderService(repo, FakeReminderNotifier()),
          searchChats: DriftChatRepository(db).search,
          summarize: (t) async => t,
          pickDocument: () async => null,
          saveFile: (_, _) async => null,
          web: web,
        ),
      );
      responder = FakeResponder(reply: 'The peso is about 58.1 per dollar.\n\nSources: [Peso closes](https://news.example/peso)');
      chat = ChatController(responder, DriftChatRepository(db))..tools = agent;
      await chat.init();
    });
    tearDown(() async {
      chat.dispose();
      await db.close();
    });

    Future<void> settle() async {
      for (var i = 0; i < 100 && chat.isBusy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    test('results are summarized by the model with source links', () async {
      planner.next = const ToolRequest('web_search', {'query': 'peso dollar exchange rate today'});
      chat.send('What is the peso to dollar rate now?');
      await settle();
      final reply = chat.active.messages.last;
      expect(reply.tool!.status, ToolCallStatus.done);
      expect(reply.tool!.result, contains('[Peso closes at 58.1 vs dollar](https://news.example/peso)'));
      expect(responder.lastToolNote, contains('https://bsp.example/rates'));
      expect(responder.lastToolGuidance, contains('Do not write a sources list'));
      expect(responder.lastToolGuidance, contains('do not add facts'));
      expect(WebSearchTool.sources(reply.tool!.result).map((s) => s.$2),
          ['https://news.example/peso', 'https://bsp.example/rates', 'https://wrap.example']);
    });

    test('a failed search says so and is not explained as if it worked', () async {
      fail = true;
      planner.next = const ToolRequest('web_search', {'query': 'latest news'});
      chat.send('latest news?');
      await settle();
      final reply = chat.active.messages.last;
      expect(reply.tool!.status, ToolCallStatus.failed);
      expect(reply.text, contains('could not search'));
      expect(responder.lastToolGuidance, isNull);
    });

    test('a reworded query is allowed (searching changes nothing)', () async {
      planner.next = const ToolRequest('web_search', {'query': 'iPhone 17 price Philippines 2026'});
      final o = await agent.handle('how much is the new iphone here');
      expect(o?.record.tool, 'web_search');
    });
  });

  test('searching is considered only for current information', () {
    for (final m in [
      'What is the latest news about Cebu?',
      'how much is a PS5 now',
      'weather in Davao today',
      'who won the game last night',
      'search the web for cheap flights to Manila',
    ]) {
      expect(LlmToolPlanner.mightNeedTool(m), isTrue, reason: m);
    }
    for (final m in ['Explain how rainbows form', 'Tell me a joke', 'What is photosynthesis?']) {
      expect(LlmToolPlanner.mightNeedTool(m), isFalse, reason: m);
    }
  });

  test('sources are shown compactly, once', () {
    expect(WebSearchTool.site('https://www.rappler.com/nation/x?y=1'), 'rappler.com');
    expect(WebSearchTool.sources('1. [A [b] c](https://a.example/x): text\n2. [B](https://b.example): more'),
        [('A [b] c', 'https://a.example/x'), ('B', 'https://b.example')]);
    // A list the model writes anyway is hidden (the chips already show it).
    for (final t in [
      'The peso is 58.1 [1].\n\nSources:\n- [A](https://a.example)',
      'The peso is 58.1 [1].\n**Sources:** [A](https://a.example)',
      'The peso is 58.1 [1].\n### Sources\n1. a.example',
    ]) {
      expect(WebSearchTool.withoutSourcesList(t), 'The peso is 58.1 [1].', reason: t);
    }
    const prose = 'It rose.\nSources say it rose.';
    expect(WebSearchTool.withoutSourcesList(prose), prose);
  });

  testWidgets('the answer shows small source chips, not the raw results', (tester) async {
    final msg = ChatMessage(
      id: 'a',
      role: ChatRole.assistant,
      text: 'The peso is about 58.1 per dollar [1].\n\nSources:\n- [Peso closes](https://news.example/peso)',
      createdAt: DateTime(2026, 11, 14),
      tool: ToolCallRecord(
        tool: 'web_search',
        args: const {'query': 'peso rate'},
        status: ToolCallStatus.done,
        title: 'Web search',
        detail: 'peso rate',
        result: '1. [Peso closes at 58.1](https://www.news.example/peso): The peso closed at 58.10.\n'
            '2. [BSP rates](https://bsp.example/rates): Reference rate 58.12.',
      ),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MessageBubble(message: msg))));
    expect(find.text('1  news.example'), findsOneWidget);
    expect(find.text('2  bsp.example'), findsOneWidget);
    expect(find.textContaining('Reference rate'), findsNothing, reason: 'raw excerpts hidden');
    expect(find.textContaining('Sources'), findsNothing, reason: 'model list hidden');
    expect(find.textContaining('58.1 per dollar', findRichText: true), findsOneWidget);
  });

  test('the persona never pretends to have searched', () {
    final p = RaphaelPersona.systemPrompt(addressAsMaster: true);
    expect(p, contains('Never claim you searched'));
    expect(p, contains('ask you to search the web'));
  });
}
