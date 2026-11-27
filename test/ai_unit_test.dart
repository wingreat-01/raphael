import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:raphael/core/file_download_io.dart';
import 'package:raphael/core/transfer.dart';
import 'package:raphael/features/ai/ai_responder.dart';
import 'package:raphael/features/ai/ai_settings.dart';
import 'package:raphael/features/ai/online/ai_client.dart';
import 'package:raphael/features/ai/online/ai_keys.dart';
import 'package:raphael/features/ai/online/ai_service.dart';
import 'package:raphael/features/ai/persona.dart';
import 'package:raphael/features/chat/chat_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

/// One scripted HTTP answer.
typedef Reply = ({int status, String body, Map<String, String> headers});

Reply sse(List<String> pieces) => (
      status: 200,
      body: [
        for (final p in pieces)
          'data: ${jsonEncode({'choices': [{'delta': {'content': p}}]})}\n',
        'data: [DONE]\n',
      ].join('\n'),
      headers: {'content-type': 'text/event-stream'},
    );

Reply err(int status, String body, [Map<String, String> headers = const {}]) =>
    (status: status, body: body, headers: headers);

/// Fake services: answers chat requests per host from [script].
class FakeAi {
  FakeAi(this.script);
  final Map<String, List<Reply>> script; // host -> replies in order
  final calls = <String>[]; // "host model"
  final efforts = <Object?>[]; // reasoning_effort sent to Gemini

  http.Client client() => MockClient.streaming((req, body) async {
        final host = req.url.host;
        if (req.url.path.endsWith('/models')) {
          final json = host.contains('openrouter')
              ? {'data': [{'id': 'meta-llama/llama-3.3-70b:free'}, {'id': 'openai/gpt-4o'}]}
              : host.contains('groq')
                  ? {'data': [{'id': 'llama-3.3-70b-versatile'}, {'id': 'whisper-large-v3'}, {'id': 'openai/gpt-oss-120b'}]}
                  : {'models': [{'name': 'models/gemini-9-flash', 'supportedGenerationMethods': ['generateContent']}]};
          return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(json))), 200);
        }
        final sent = jsonDecode(await body.bytesToString()) as Map;
        calls.add('$host ${sent['model']}');
        if (host == gemini) efforts.add(sent['reasoning_effort']);
        final queue = script[host]!;
        final r = queue.length > 1 ? queue.removeAt(0) : queue.first;
        return http.StreamedResponse(
          Stream.value(utf8.encode(r.body)),
          r.status,
          headers: r.headers,
        );
      });
}

const gemini = 'generativelanguage.googleapis.com';
const openRouter = 'openrouter.ai';
const groq = 'api.groq.com';

void main() {
  late AiKeys keys;
  late ValueNotifier<AiSettings> settings;
  var now = DateTime.utc(2026, 11, 13, 3, 0); // 7 PM Pacific (previous day)

  AiService service(FakeAi fake) => AiService(
        settings: settings,
        keys: keys,
        httpClient: fake.client,
        clock: () => now,
      );

  const ask = [AiMessage(AiRole.user, 'Hello')];

  setUp(() async {
    keys = AiKeys(store: MemoryKeyStore());
    await keys.set(AiProviderId.gemini, 'g-key');
    await keys.set(AiProviderId.openRouter, 'or-key');
    // Gemini first in these tests (the order itself is tested separately).
    settings = ValueNotifier(const AiSettings(
      first: AiProviderId.gemini,
      providers: {
        AiProviderId.gemini: ProviderSettings(model: 'gemini-test'),
        AiProviderId.openRouter: ProviderSettings(model: 'free-model:free'),
      },
    ));
    now = DateTime.utc(2026, 11, 13, 3, 0);
  });

  group('fallback', () {
    test('Gemini answers first and streams its text', () async {
      final fake = FakeAi({gemini: [sse(['Hello ', 'Master.'])], openRouter: [sse(['x'])]});
      final ai = service(fake);
      expect(await ai.chat(ask).join(), 'Hello Master.');
      expect(fake.calls, ['$gemini gemini-test']);
      expect(ai.lastReply!.provider, AiProviderId.gemini);
    });

    test('daily quota moves to OpenRouter and skips Gemini until reset', () async {
      final fake = FakeAi({
        gemini: [err(429, '{"error":{"message":"Quota exceeded for GenerateRequestsPerDay"}}')],
        openRouter: [sse(['From OpenRouter'])],
      });
      final ai = service(fake);
      expect(await ai.chat(ask).join(), 'From OpenRouter');
      expect(ai.noteFor(AiProviderId.gemini), contains('daily limit'));
      expect(ai.nextProvider, AiProviderId.openRouter);

      // Next message goes straight to OpenRouter.
      await ai.chat(ask).join();
      expect(fake.calls.where((c) => c.startsWith(gemini)), hasLength(1));

      // Gemini's free limits reset at midnight Pacific (08:00 UTC).
      now = DateTime.utc(2026, 11, 13, 8, 1);
      expect(ai.nextProvider, AiProviderId.gemini);
    });

    test('a per-minute limit waits for the suggested delay', () async {
      final fake = FakeAi({
        gemini: [err(429, '{"error":{"status":"RESOURCE_EXHAUSTED","details":[{"retryDelay":"20s"}]}}')],
        openRouter: [sse(['ok'])],
      });
      final ai = service(fake);
      await ai.chat(ask).join();
      expect(ai.noteFor(AiProviderId.gemini), 'Rate limited');
      now = now.add(const Duration(seconds: 21));
      expect(ai.noteFor(AiProviderId.gemini), isNull);
    });

    test('no internet on both: one clear message, no penalties', () async {
      final ai = AiService(
        settings: settings,
        keys: keys,
        httpClient: () => MockClient((_) => throw const SocketException('offline')),
        clock: () => now,
      );
      await expectLater(
        ai.chat(ask).join(),
        throwsA(isA<AiException>()
            .having((e) => e.kind, 'kind', AiFailure.network)
            .having((e) => e.message, 'message', contains('No internet'))),
      );
      expect(ai.nextProvider, AiProviderId.gemini, reason: 'network errors do not block');
    });

    test('a rejected key is reported and that service is skipped', () async {
      final fake = FakeAi({
        gemini: [err(400, '{"error":{"message":"API key not valid. Please pass a valid API key."}}')],
        openRouter: [sse(['fine'])],
      });
      final ai = service(fake);
      expect(await ai.chat(ask).join(), 'fine');
      expect(ai.noteFor(AiProviderId.gemini), 'API key rejected');
    });

    test('both services exhausted: explains, and names the reasons', () async {
      final fake = FakeAi({
        gemini: [err(429, 'per day quota')],
        openRouter: [err(429, '{"error":{"message":"Rate limit exceeded: free-models-per-day"}}')],
      });
      final ai = service(fake);
      await expectLater(
        ai.chat(ask).join(),
        throwsA(isA<AiException>().having((e) => e.message, 'message',
            allOf(contains('Gemini'), contains('OpenRouter')))),
      );
      // While both rest, a new message says when to try again.
      await expectLater(
        ai.chat(ask).join(),
        throwsA(isA<AiException>().having((e) => e.message, 'message', contains('try again after'))),
      );
    });

    test('no keys: asks for one', () async {
      await keys.set(AiProviderId.gemini, null);
      await keys.set(AiProviderId.openRouter, null);
      final ai = service(FakeAi({}));
      expect(ai.isReady, isFalse);
      await expectLater(ai.chat(ask).join(),
          throwsA(isA<AiException>().having((e) => e.message, 'm', contains('API key'))));
    });

    test('a disabled service is never called', () async {
      settings.value = settings.value.withProvider(
          AiProviderId.gemini, settings.value.provider(AiProviderId.gemini).copyWith(enabled: false));
      final fake = FakeAi({gemini: [sse(['g'])], openRouter: [sse(['o'])]});
      expect(await service(fake).chat(ask).join(), 'o');
      expect(fake.calls.single, startsWith(openRouter));
    });

    test('errors inside a 200 stream are recognised', () async {
      final fake = FakeAi({
        gemini: [(status: 200, body: 'data: {"error":{"code":429,"message":"rate limit"}}\n\n', headers: const {})],
        openRouter: [sse(['backup'])],
      });
      expect(await service(fake).chat(ask).join(), 'backup');
    });

    test('empty model setting picks the best model automatically', () async {
      settings.value = settings.value.withProvider(AiProviderId.gemini, const ProviderSettings());
      String? saved;
      final fake = FakeAi({gemini: [sse(['hi'])], openRouter: [sse(['x'])]});
      final ai = AiService(
        settings: settings, keys: keys, httpClient: fake.client, clock: () => now,
        onModelChosen: (_, m) => saved = m,
      );
      await ai.chat(ask).join();
      expect(fake.calls.single, '$gemini gemini-9-flash');
      expect(saved, 'gemini-9-flash');
    });

    test('json() extracts an object from chatty replies', () async {
      final fake = FakeAi({gemini: [sse(['Sure! ```json\n{"tool":"none","args":{}}\n```'])], openRouter: [sse(['x'])]});
      expect(await service(fake).json(ask), {'tool': 'none', 'args': <String, dynamic>{}});
      expect(AiService.parseJsonObject('no json here'), isNull);
    });

    test('background work is skipped while the user waits for a reply', () async {
      final gate = Completer<void>();
      final ai = AiService(
        settings: settings,
        keys: keys,
        clock: () => now,
        httpClient: () => MockClient.streaming((req, body) async {
          await gate.future;
          return http.StreamedResponse(Stream.value(utf8.encode(sse(['done']).body)), 200);
        }),
      );
      final reply = ai.chat(ask).join();
      await Future<void>.delayed(Duration.zero);
      expect(ai.isBusy, isTrue);
      expect(await ai.json(ask, background: true), isNull);
      gate.complete();
      expect(await reply, 'done');
      expect(ai.isBusy, isFalse);
    });
  });

  group('order', () {
    test('Groq > OpenRouter > Gemini by default', () {
      expect(const AiSettings().order, [AiProviderId.groq, AiProviderId.openRouter, AiProviderId.gemini]);
    });

    test('Groq answers first; OpenRouter takes over when Groq is used up', () async {
      await keys.set(AiProviderId.groq, 'gq-key');
      settings.value = settings.value.copyWith(first: AiProviderId.groq);
      final fake = FakeAi({
        groq: [sse(['From Groq'])],
        openRouter: [sse(['From OpenRouter'])],
        gemini: [sse(['From Gemini'])],
      });
      final ai = service(fake);
      expect(await ai.chat(ask).join(), 'From Groq');
      expect(fake.calls.single, '$groq llama-3.3-70b-versatile', reason: 'best Groq chat model picked');

      // Every Groq model at its daily limit: each is tried, then OpenRouter.
      final busy = FakeAi({
        groq: [
          err(429, '{"error":{"message":"Rate limit reached for model on tokens per day (TPD)"}}',
              {'retry-after': '3600'}),
        ],
        openRouter: [sse(['From OpenRouter'])],
        gemini: [sse(['From Gemini'])],
      });
      final ai2 = service(busy);
      expect(await ai2.chat(ask).join(), 'From OpenRouter');
      expect(busy.calls.where((c) => c.startsWith(groq)), hasLength(2),
          reason: 'another Groq model is tried first (whisper is not a chat model)');
      expect(ai2.nextProvider, AiProviderId.openRouter, reason: 'Groq rests for the time it gave');
      now = now.add(const Duration(hours: 1, minutes: 1));
      expect(ai2.nextProvider, AiProviderId.groq);
    });

    test('OpenRouter first if chosen; Gemini takes over at its limit', () async {
      settings.value = settings.value.copyWith(first: AiProviderId.openRouter);
      final fake = FakeAi({
        openRouter: [err(429, '{"error":{"message":"Rate limit exceeded: free-models-per-day"}}')],
        gemini: [sse(['From Gemini'])],
      });
      final ai = service(fake);
      expect(ai.nextProvider, AiProviderId.openRouter);
      expect(await ai.chat(ask).join(), 'From Gemini');
      expect(fake.calls.first, startsWith(openRouter));
      expect(ai.nextProvider, AiProviderId.gemini, reason: 'OpenRouter rests until its reset');
    });

    test('the order is saved; Groq became first once when it was added', () async {
      // An older install that had OpenRouter first.
      SharedPreferences.setMockInitialValues({'ai.firstProvider': 'openRouter'});
      final c = await AiSettingsController.load();
      expect(c.value.first, AiProviderId.groq);
      await c.update(c.value.copyWith(first: AiProviderId.gemini));
      expect((await AiSettingsController.load()).value.order,
          [AiProviderId.gemini, AiProviderId.groq, AiProviderId.openRouter],
          reason: 'the user\'s later choice is kept');
    });

    test('Groq models: chat models only, strongest first', () {
      expect(
        AiClient.rankGroqModels([
          'llama-3.1-8b-instant', 'whisper-large-v3', 'meta-llama/llama-guard-4-12b',
          'openai/gpt-oss-120b', 'llama-3.3-70b-versatile', 'qwen/qwen3-32b', 'groq/compound',
        ]),
        ['llama-3.3-70b-versatile', 'openai/gpt-oss-120b', 'llama-3.1-8b-instant'],
      );
      expect(AiEndpoint.of(AiProviderId.groq).chatUrl, 'https://api.groq.com/openai/v1/chat/completions');
    });
  });

  group('robustness', () {
    test('Gemini thinking is switched off; a model that refuses gets low', () async {
      final fake = FakeAi({
        gemini: [
          err(400, '{"error":{"message":"Thinking cannot be disabled for this model; reasoning_effort none is not supported"}}'),
          sse(['Thought briefly.']),
        ],
        openRouter: [sse(['x'])],
      });
      final ai = service(fake);
      expect(await ai.chat(ask).join(), 'Thought briefly.');
      expect(fake.efforts, ['none', 'low']);
      // Remembered for the next message.
      await ai.chat(ask).join();
      expect(fake.efforts.last, 'low');
    });

    test('an empty reply counts as a failure and the next service answers', () async {
      final fake = FakeAi({gemini: [sse([])], openRouter: [sse(['Here you go.'])]});
      expect(await service(fake).chat(ask).join(), 'Here you go.');
    });

    test('a busy OpenRouter free model is replaced by another free model', () async {
      settings.value = settings.value.withProvider(
          AiProviderId.gemini, settings.value.provider(AiProviderId.gemini).copyWith(enabled: false));
      final fake = FakeAi({
        openRouter: [
          err(429, '{"error":{"message":"free-model:free is temporarily rate-limited upstream"}}'),
          sse(['From another model']),
        ],
      });
      final ai = service(fake);
      expect(await ai.chat(ask).join(), 'From another model');
      expect(fake.calls, ['$openRouter free-model:free', '$openRouter meta-llama/llama-3.3-70b:free']);
      expect(ai.lastReply!.model, 'meta-llama/llama-3.3-70b:free');
      expect(ai.noteFor(AiProviderId.openRouter), isNull, reason: 'the service itself is fine');
    });

    test('rate-limit messages carry the service explanation', () {
      final e = AiClient.classify(AiProviderId.openRouter, 429,
          '{"error":{"message":"google/gemma:free is temporarily rate-limited upstream"}}', null);
      expect(e.message, contains('rate-limited upstream'));
    });
  });

  group('errors and models', () {
    test('HTTP errors map to readable reasons', () {
      expect(AiClient.classify(AiProviderId.gemini, 403, 'User location is not supported', null).message,
          contains('region'));
      expect(AiClient.classify(AiProviderId.openRouter, 402, '', null).kind, AiFailure.noCredit);
      expect(AiClient.classify(AiProviderId.gemini, 404, '', null).kind, AiFailure.modelNotFound);
      expect(AiClient.classify(AiProviderId.gemini, 503, '', '7').retryAfter, const Duration(seconds: 7));
      expect(AiClient.classify(AiProviderId.gemini, 400, '{"message":"bad thing"}', null).message,
          contains('bad thing'));
    });

    test('Gemini: newest stable flash first; no image/tts/embedding models', () {
      expect(
        AiClient.rankGeminiModels([
          'gemini-1.5-pro', 'gemini-2.5-flash', 'gemini-3.0-flash', 'gemini-3.0-flash-lite',
          'gemini-3.0-flash-preview-09-2026', 'gemini-2.5-flash-image', 'text-embedding-004',
          'gemini-2.5-flash-preview-tts',
        ]),
        ['gemini-3.0-flash', 'gemini-2.5-flash', 'gemini-3.0-flash-lite', 'gemini-1.5-pro',
          'gemini-3.0-flash-preview-09-2026'],
      );
    });

    test('OpenRouter: only free models, well-known families first', () {
      expect(
        AiClient.rankOpenRouterFree(['openai/gpt-4o', 'x/tiny:free', 'deepseek/deepseek-chat:free', 'qwen/q:free']),
        ['deepseek/deepseek-chat:free', 'qwen/q:free', 'x/tiny:free'],
      );
    });
  });

  group('context building', () {
    var seq = 0;
    ChatMessage msg(ChatRole r, String t) =>
        ChatMessage(id: '${seq++}', role: r, text: t, createdAt: DateTime(2026));

    test('system first, then the conversation in order', () {
      final out = AiResponder.buildContext(
        system: 'SYS',
        history: [
          msg(ChatRole.user, 'hello'),
          msg(ChatRole.assistant, 'hi'),
          msg(ChatRole.user, 'how are you'),
        ],
        historyTokens: 1000,
      );
      expect(out.map((m) => m.role), [AiRole.system, AiRole.user, AiRole.assistant, AiRole.user]);
      expect(out.first.content, 'SYS');
    });

    test('long chats keep the newest turns, starting on a user turn', () {
      final history = [
        for (var i = 0; i < 20; i++)
          msg(i.isEven ? ChatRole.user : ChatRole.assistant, 'x' * 400),
      ];
      final out = AiResponder.buildContext(system: 'S', history: history, historyTokens: 350);
      expect(out.length, lessThan(5));
      expect(out[1].role, AiRole.user);
      expect(out.last.content, history.last.text);
    });

    test('tool cards reach the model as facts it may not contradict', () {
      final card = msg(ChatRole.assistant, 'Shall I add this event to your calendar?')
        ..tool = ToolCallRecord(
          tool: 'add_event',
          args: const {},
          status: ToolCallStatus.pending,
          title: 'Calendar event',
          detail: 'Photo booth · Sun 15 Nov',
        );
      final out = AiResponder.buildContext(
        system: 'S',
        history: [msg(ChatRole.user, 'add photo booth on nov 15'), card, msg(ChatRole.user, 'is it added?')],
        historyTokens: 1000,
      );
      expect(out[2].content, contains('Photo booth · Sun 15 Nov — waiting for the user to tap Confirm. NOT done yet.'));
      card.tool!
        ..status = ToolCallStatus.done
        ..result = 'Added "Photo booth" to your calendar.';
      expect(AiResponder.toolFact(card.tool!), contains('done. Result: Added "Photo booth"'));
      card.tool!.status = ToolCallStatus.cancelled;
      expect(AiResponder.toolFact(card.tool!), contains('Nothing was done'));
    });

    test('the persona forbids claiming actions no tool performed', () {
      final p = RaphaelPersona.systemPrompt(addressAsMaster: true);
      expect(p, contains('Never say that something was added'));
      expect(p, contains('square brackets'));
    });

    test('a very long latest message is still sent', () {
      final out = AiResponder.buildContext(
        system: 'S', history: [msg(ChatRole.user, 'y' * 100000)], historyTokens: 100);
      expect(out.length, 2);
    });
  });

  test('persona honours the Master preference', () {
    expect(RaphaelPersona.systemPrompt(addressAsMaster: true),
        contains('address the user as "Master"'));
    expect(RaphaelPersona.systemPrompt(addressAsMaster: false),
        contains('Do not address the user as "Master"'));
  });

  test('settings and keys persist', () async {
    SharedPreferences.setMockInitialValues({});
    final c = await AiSettingsController.load();
    await c.update(c.value.copyWith(temperature: 0.3).withProvider(
        AiProviderId.openRouter, const ProviderSettings(enabled: false, model: 'm:free')));
    final again = (await AiSettingsController.load()).value;
    expect(again.temperature, 0.3);
    expect(again.provider(AiProviderId.openRouter).enabled, isFalse);
    expect(again.provider(AiProviderId.openRouter).model, 'm:free');

    final store = MemoryKeyStore();
    await AiKeys(store: store).set(AiProviderId.gemini, '  abc123456789  ');
    final loaded = AiKeys(store: store);
    await loaded.load();
    expect(loaded.keyFor(AiProviderId.gemini), 'abc123456789');
    expect(AiKeys.mask('abc123456789'), 'abc1••••6789');
  });

  group('voice file downloads', () {
    late Directory tmp;
    late HttpServer server;
    final payload = List<int>.generate(300000, (i) => i % 251);

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('raphael_dl_');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) {
        final range = req.headers.value(HttpHeaders.rangeHeader);
        if (range != null) {
          final start = int.parse(range.substring(6, range.length - 1));
          req.response
            ..statusCode = HttpStatus.partialContent
            ..add(payload.sublist(start));
        } else {
          req.response.add(payload);
        }
        req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      await tmp.delete(recursive: true);
    });

    Stream<TransferProgress> get(File dest, String sha) => downloadFile(
          url: 'http://127.0.0.1:${server.port}/f',
          dest: dest,
          expectedBytes: payload.length,
          sha256Hex: sha,
          cancel: TransferCancelToken(),
        );

    test('downloads and verifies the checksum', () async {
      final f = File('${tmp.path}/a.bin');
      final events = await get(f, sha256.convert(payload).toString()).toList();
      expect(events.last.stage, TransferStage.done);
      expect(f.readAsBytesSync(), payload);
    });

    test('resumes a partial download with a Range request', () async {
      final f = File('${tmp.path}/b.bin');
      File('${f.path}.part').writeAsBytesSync(payload.sublist(0, 100000));
      await get(f, sha256.convert(payload).toString()).drain<void>();
      expect(f.readAsBytesSync(), payload);
    });

    test('rejects a corrupt download', () async {
      final f = File('${tmp.path}/c.bin');
      await expectLater(get(f, '0' * 64).drain<void>(), throwsA(isA<DownloadException>()));
      expect(f.existsSync(), isFalse);
    });
  });
}
