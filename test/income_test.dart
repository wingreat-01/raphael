// Income by source (pesos and dollars) and money goals with a due date.
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:raphael/features/chat/chat_models.dart';
import 'package:raphael/features/chat/data/chat_database.dart';
import 'package:raphael/features/chat/data/chat_repository.dart';
import 'package:raphael/features/finance/exchange_rates.dart';
import 'package:raphael/features/finance/finance.dart';
import 'package:raphael/features/tools/core/tool.dart';
import 'package:raphael/features/tools/core/tool_agent.dart';
import 'package:raphael/features/tools/core/tool_planner.dart';
import 'package:raphael/features/tools/core/tools_catalog.dart';
import 'package:raphael/features/tools/data/reminder_service.dart';
import 'package:raphael/features/tools/data/tools_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

class FixedRate implements ExchangeRates {
  FixedRate(this.pesos);
  double pesos;
  bool offline = false;
  @override
  Future<UsdRate> usdToPhp() async {
    if (offline) throw const RateException('I could not get today\'s dollar rate (no internet).');
    return UsdRate(pesos, DateTime(2026, 11, 23));
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final now = DateTime(2026, 11, 23, 10, 0);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('understanding income', () {
    test('pesos and dollars as people say them', () {
      expect(parseMoney(r'$5'), (500, 'USD'));
      expect(parseMoney('10 dollars'), (1000, 'USD'));
      expect(parseMoney('USD 12.50'), (1250, 'USD'));
      expect(parseMoney('P500'), (50000, 'PHP'));
      expect(parseMoney('₱1,500'), (150000, 'PHP'));
      expect(parseMoney('500'), (50000, 'PHP'));
      expect(money(1250, 'USD'), r'$12.50');
    });

    test('sources are named the same way every time', () {
      expect(incomeSource('loggy'), 'Loggy');
      expect(incomeSource('google ads'), 'Google Ads');
      expect(incomeSource('t-shirt printing'), 'T-shirt printing');
      expect(incomeSource('buy and sell profit'), 'Buy & sell profit');
      expect(incomeSource('sales commission'), 'Sales commission');
      expect(incomeSource('repair'), 'Repair');
      expect(incomeSource('software sales'), 'Software sales');
      expect(incomeSource('delivery fee'), 'Delivery fee');
      expect(incomeSource('book sales'), 'Book sales');
      expect(incomeSource('freelance editing'), 'Freelance editing');
    });

    test('goal dates', () {
      expect(goalDate('by December', now), DateTime(2026, 12, 31));
      expect(goalDate('March', now), DateTime(2027, 3, 31), reason: 'next March');
      expect(goalDate('end of the year', now), DateTime(2026, 12, 31));
      expect(goalDate('March 31', now), isNull, reason: 'full dates go to the date parser');
    });

    test('goal maths', () {
      final p = GoalProgress(
        name: 'Laptop', target: 10000000, earned: 2500000,
        start: DateTime(2026, 11, 1), due: DateTime(2026, 12, 31), now: now,
      );
      expect(p.percent, 25);
      expect(p.remaining, 7500000);
      expect(p.daysLeft, 38);
      expect(p.perDayNeeded, 192400, reason: '₱75,000 over 39 days, rounded up');
      expect(p.onPace, isFalse);
      expect(p.describe(), 'Laptop: ₱25,000 of ₱100,000 (25%). ₱75,000 to go, 38 days left: '
          'about ₱1,924 a day. Behind pace.');
    });
  });

  group('live exchange rate', () {
    test('fetched once a day, then the saved rate is used offline', () async {
      var calls = 0;
      var online = true;
      var day = now;
      final fx = LiveExchangeRates(
        clock: () => day,
        httpClient: () => MockClient((req) async {
          calls++;
          if (!online) throw const SocketException('offline');
          return http.Response(jsonEncode({'rates': {'PHP': 58.42}}), 200);
        }),
      );
      expect((await fx.usdToPhp()).pesos, 58.42);
      await fx.usdToPhp();
      expect(calls, 1, reason: 'cached for the day');
      online = false;
      day = now.add(const Duration(days: 1));
      final r = await fx.usdToPhp();
      expect((r.pesos, r.fresh), (58.42, false));
    });

    test('a bad first source falls back to the second', () async {
      final fx = LiveExchangeRates(
        clock: () => now,
        httpClient: () => MockClient((req) async => req.url.host.contains('frankfurter')
            ? http.Response('down', 503)
            : http.Response(jsonEncode({'rates': {'PHP': 57.9}}), 200)),
      );
      expect((await fx.usdToPhp()).pesos, 57.9);
    });
  });

  group('income and goal tools', () {
    late ChatDatabase db;
    late ToolsRepository repo;
    late FakeToolPlanner planner;
    late ToolAgent agent;
    late FixedRate fx;
    var clock = now;

    setUp(() {
      db = ChatDatabase(NativeDatabase.memory());
      repo = ToolsRepository(db);
      planner = FakeToolPlanner();
      fx = FixedRate(58.0);
      clock = now;
      agent = ToolAgent(
        tools: allTools,
        planner: planner,
        askBeforeActing: () => false,
        context: ToolContext(
          repo: repo,
          reminders: ReminderService(repo, FakeReminderNotifier()),
          searchChats: DriftChatRepository(db).search,
          summarize: (t) async => t,
          pickDocument: () async => null,
          saveFile: (_, _) async => null,
          fx: fx,
          clock: () => clock,
        ),
      );
    });
    tearDown(() => db.close());

    Future<ToolOutcome?> say(String message, String tool, Map<String, String> args) {
      planner.next = ToolRequest(tool, args);
      return agent.handle(message);
    }

    test('dollars are converted at the day\'s rate and the rate is kept', () async {
      final o = await say(r'Add $5 income from Loggy', 'add_income', {'amount': r'$5', 'text': 'Loggy'});
      expect(o!.record.status, ToolCallStatus.done);
      expect(o.record.result,
          r'Recorded $5 ($₱290) from Loggy at ₱58.00 per $1. Income this month: ₱290.'.replaceFirst(r'($₱', '(₱'));
      fx.pesos = 60; // tomorrow's rate must not change today's entry
      final i = (await repo.incomes()).single;
      expect((i.amountCents, i.currency, i.phpCents, i.rate), (500, 'USD', 29000, 58.0));
    });

    test('the dollar sign survives even if the AI drops it', () async {
      await say(r'add $10 income from google ads', 'add_income', {'amount': '10', 'text': 'google ads'});
      final i = (await repo.incomes()).single;
      expect((i.currency, i.phpCents, i.source), ('USD', 58000, 'Google Ads'));
    });

    test('every source from the user\'s list, in pesos', () async {
      for (final src in [
        't-shirt printing', 'buy and sell profit', 'sales commission', 'repair',
        'software sales', 'delivery fee', 'book sales',
      ]) {
        final o = await say('add P500 income from $src', 'add_income', {'amount': '₱500', 'text': src});
        expect(o!.record.status, ToolCallStatus.done, reason: src);
      }
      final rows = await repo.incomes();
      expect(rows, hasLength(7));
      expect(rows.every((r) => r.phpCents == 50000 && r.currency == 'PHP'), isTrue);
      expect(rows.map((r) => r.source).toSet(), {
        'T-shirt printing', 'Buy & sell profit', 'Sales commission', 'Repair',
        'Software sales', 'Delivery fee', 'Book sales',
      });
    });

    test('offline dollar income is refused honestly, nothing saved', () async {
      fx.offline = true;
      final o = await say(r'add $5 from Loggy', 'add_income', {'amount': r'$5', 'text': 'Loggy'});
      expect(o!.record.status, ToolCallStatus.failed);
      expect(o.record.result, contains('dollar rate'));
      expect(await repo.incomes(), isEmpty);
    });

    test('a goal by a date; income from then on counts; progress is reported', () async {
      await repo.addIncome(100000, 'PHP', 100000, 1, 'Repair', DateTime(2026, 11, 20)); // before the goal
      final g = await say('Set a goal of 100,000 pesos for a new laptop by March 31', 'set_goal',
          {'amount': '₱100000', 'title': 'New laptop', 'when': 'March 31'});
      expect(g!.record.status, ToolCallStatus.done);
      expect(g.record.detail, startsWith('New laptop · ₱100,000 by'));
      clock = now.add(const Duration(hours: 1));
      final inc = await say('add P500 income from repair', 'add_income', {'amount': '₱500', 'text': 'repair'});
      expect(inc!.record.result, contains('New laptop: ₱500 of ₱100,000 (0%)'));
      final p = await say('How is my goal going?', 'goal_progress', {});
      expect(p!.record.result, startsWith('New laptop: ₱500 of ₱100,000 (0%). ₱99,500 to go, 128 days left'));
    });

    test('income summary by source, with spending and the goal', () async {
      await repo.addIncome(500, 'USD', 29000, 58, 'Loggy', now);
      await repo.addIncome(50000, 'PHP', 50000, 1, 'Repair', now);
      await repo.addExpense(20000, 'Food', 'lunch', now);
      final o = await say('How much did I earn this month?', 'income_summary', {'when': 'this month'});
      expect(o!.explain, isTrue);
      final r = o.record.result!;
      expect(r, contains(r'This month: ₱790 in 2 entries (including $5 converted to pesos).'));
      expect(r, contains('By source: Repair ₱500, Loggy ₱290.'));
      expect(r, contains('Spent in the same period: ₱200; left over: ₱590.'));
    });

    test('a goal for a whole year: this year counts from January 1', () async {
      await repo.addIncome(2000000, 'PHP', 2000000, 1, 'Repair', DateTime(2026, 3, 5)); // earlier this year
      await repo.addIncome(100000, 'PHP', 100000, 1, 'Repair', DateTime(2025, 12, 30)); // last year: not counted
      final g = await say('Set a yearly goal of 300,000 pesos', 'set_goal',
          {'amount': '₱300000', 'when': 'this year'});
      expect(g!.record.detail, '2026 goal · ₱300,000 for 2026');
      expect(g.record.result, startsWith('Goal set: ₱300,000 for 2026. All income recorded in 2026 counts, '
          'so you are at ₱20,000 (6%) already.'));
      final goal = (await repo.goals()).single;
      expect((goal.startAt, goal.dueAt), (DateTime(2026), DateTime(2026, 12, 31)));
    });

    test('a goal for next year starts counting on January 1', () async {
      final g = await say('My goal for 2027 is 500k', 'set_goal', {'amount': '₱500000', 'when': '2027'});
      expect(g!.record.detail, '2027 goal · ₱500,000 for 2027');
      expect(g.record.result, 'Goal set: ₱500,000 for 2027. All income recorded in 2027 counts: '
          'about ₱1,370 a day.');
      await say('add P500 income from repair', 'add_income', {'amount': '₱500', 'text': 'repair'});
      final p = await say('How is my goal going?', 'goal_progress', {});
      expect(p!.record.result, '2027 goal: ₱0 of ₱500,000 (0%). Counting starts January 1, 2027: '
          'about ₱1,370 a day through the year.');
    });

    test('year phrases', () {
      expect(goalYear('2027', now), 2027);
      expect(goalYear('for 2027', now), 2027);
      expect(goalYear('this year', now), 2026);
      expect(goalYear('next year', now), 2027);
      expect(goalYear('yearly', now), 2026);
      expect(goalYear('2020', now), isNull, reason: 'past year');
      expect(goalYear('March 31', now), isNull);
      expect(isYearGoal(DateTime(2027), DateTime(2027, 12, 31)), isTrue);
      expect(isYearGoal(now, DateTime(2027, 3, 31)), isFalse);
    });

    test('delete the last income, and a goal', () async {
      await say('add P500 income from repair', 'add_income', {'amount': '₱500', 'text': 'repair'});
      final d = await say('Delete the last income', 'delete_last_income', {});
      expect(d!.record.result, 'Deleted ₱500 from Repair.');
      await repo.addGoal('Laptop', 100, now, DateTime(2027));
      final dg = await say('Delete my laptop goal', 'delete_goal', {'title': 'laptop'});
      expect(dg!.record.result, contains('Removed the goal "Laptop"'));
      expect(await repo.goals(), isEmpty);
    });

    test('income and goal talk reaches the router', () {
      for (final m in [r'add $5 income from Loggy', 'How much did I earn this month?', 'How is my goal?']) {
        expect(LlmToolPlanner.mightNeedTool(m), isTrue, reason: m);
      }
    });
  });
}
