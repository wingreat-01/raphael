// Public (Play Store) behaviour: hidden personal features, safer defaults,
// and reporting AI replies.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raphael/features/ai/online/ai_keys.dart';
import 'package:raphael/features/ai/online/ai_service.dart';
import 'package:raphael/features/ai/ai_settings.dart';
import 'package:raphael/features/chat/chat_models.dart';
import 'package:raphael/features/chat/data/chat_database.dart';
import 'package:raphael/features/chat/data/chat_repository.dart';
import 'package:raphael/features/chat/report.dart';
import 'package:raphael/features/tools/core/tool.dart';
import 'package:raphael/features/tools/core/tool_agent.dart';
import 'package:raphael/features/tools/core/tool_planner.dart';
import 'package:raphael/features/tools/core/tools_catalog.dart';
import 'package:raphael/features/tools/data/reminder_service.dart';
import 'package:raphael/features/tools/data/tools_repository.dart';
import 'package:raphael/features/tools/maps/routes.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

class _Routes implements RoutesService {
  int calls = 0;
  @override
  bool get isReady => true;
  @override
  Future<(int, int)> usage() async => (calls, 60);
  @override
  Future<RouteEstimate> estimate({GeoPoint? origin, String? fromAddress, required String to}) async {
    calls++;
    return const RouteEstimate(seconds: 600, meters: 5000, motorcycle: true);
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('travel times are personal-only', () {
    late ChatDatabase db;
    late FakeToolPlanner planner;
    late _Routes routes;
    var personal = false;

    setUp(() {
      db = ChatDatabase(NativeDatabase.memory());
      planner = FakeToolPlanner();
      routes = _Routes();
      personal = false;
    });
    tearDown(() => db.close());

    ToolAgent agent() {
      final repo = ToolsRepository(db);
      return ToolAgent(
        tools: allTools,
        planner: planner,
        askBeforeActing: () => false,
        personal: () => personal,
        context: ToolContext(
          repo: repo,
          reminders: ReminderService(repo, FakeReminderNotifier()),
          searchChats: DriftChatRepository(db).search,
          summarize: (t) async => t,
          pickDocument: () async => null,
          saveFile: (_, _) async => null,
          routes: routes,
        ),
      );
    }

    test('hidden: a travel-time request is just chat, Google is never asked', () async {
      planner.next = const ToolRequest('travel_time', {'from': 'IT Park', 'to': 'SM Seaside'});
      expect(await agent().handle('How long from IT Park to SM Seaside?'), isNull);
      expect(routes.calls, 0);
    });

    test('unlocked: it works', () async {
      personal = true;
      planner.next = const ToolRequest('travel_time', {'from': 'IT Park', 'to': 'SM Seaside'});
      final o = await agent().handle('How long from IT Park to SM Seaside?');
      expect(o!.record.status, ToolCallStatus.done);
      expect(routes.calls, 1);
    });

    test('the router is not even told about it when hidden', () async {
      final prompts = <String>[];
      final p = LlmToolPlanner(
        RecordingAi(prompts),
        allTools,
        personal: () => personal,
      );
      await p.plan('How many minutes to Ayala Center?');
      expect(prompts.join('\n'), isNot(contains('travel_time')));
      expect(prompts.join('\n'), contains('navigate_to'));
      personal = true;
      prompts.clear();
      await p.plan('How many minutes to Ayala Center?');
      expect(prompts.join('\n'), contains('travel_time'));
    });
  });

  group('defaults', () {
    test('new users: actions wait for Confirm; personal features off', () async {
      final s = (await AiSettingsController.load()).value;
      expect(s.askBeforeActing, isTrue);
      expect(s.personalFeatures, isFalse);
    });

    test('an existing install keeps acting without confirmation', () async {
      SharedPreferences.setMockInitialValues({'ai.groqAdded': true, 'ai.firstProvider': 'groq'});
      final s = (await AiSettingsController.load()).value;
      expect(s.askBeforeActing, isFalse);
    });

    test('personal features are saved', () async {
      final c = await AiSettingsController.load();
      await c.update(c.value.copyWith(personalFeatures: true));
      expect((await AiSettingsController.load()).value.personalFeatures, isTrue);
    });
  });

  test('a report email goes to the support address with the reply', () {
    final reply = ChatMessage(
      id: 'r', role: ChatRole.assistant, text: 'Bad & rude answer', createdAt: DateTime(2026, 11, 27), modelName: 'm',
    );
    final uri = ReplyReports.emailFor(reply, 'Offensive or hateful', '');
    expect(uri.scheme, 'mailto');
    expect(uri.path, 'raphael@prohubapps.com');
    expect(Uri.decodeComponent(uri.query), allOf(contains('subject=RAPHAEL reply report: Offensive or hateful'), contains('Bad & rude answer')));
  });

  test('a reported reply is kept with its reason', () async {
    final reply = ChatMessage(
      id: 'r', role: ChatRole.assistant, text: 'Bad answer', createdAt: DateTime(2026, 11, 27), modelName: 'm',
    );
    await ReplyReports.save(reply, 'Offensive or hateful', 'rude');
    expect(await ReplyReports.count(), 1);
    final raw = (await SharedPreferences.getInstance()).getStringList('chat.reports')!.single;
    expect(raw, allOf(contains('Offensive or hateful'), contains('Bad answer'), contains('rude')));
  });
}

/// Records what the router is told; always answers "no tool".
class RecordingAi extends AiService {
  RecordingAi(this.prompts)
      : super(settings: ValueNotifier(const AiSettings()), keys: AiKeys(store: MemoryKeyStore()));
  final List<String> prompts;

  @override
  Future<Map<String, dynamic>?> json(List<AiMessage> messages, {int maxTokens = 300, bool background = false}) async {
    prompts.addAll(messages.map((m) => m.content));
    return {'tool': 'none', 'args': <String, dynamic>{}};
  }
}
