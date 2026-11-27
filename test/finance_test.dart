// Personal finance: record by voice, categorize, totals and summaries.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raphael/features/chat/chat_models.dart';
import 'package:raphael/features/chat/data/chat_database.dart';
import 'package:raphael/features/chat/data/chat_repository.dart';
import 'package:raphael/features/finance/finance.dart';
import 'package:raphael/features/tools/core/tool.dart';
import 'package:raphael/features/tools/core/tool_agent.dart';
import 'package:raphael/features/tools/core/tool_planner.dart';
import 'package:raphael/features/tools/core/tools_catalog.dart';
import 'package:raphael/features/tools/data/reminder_service.dart';
import 'package:raphael/features/tools/data/tools_repository.dart';

import 'support/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final now = DateTime(2026, 11, 14, 15, 0); // Saturday

  group('understanding money', () {
    test('categories from what it was for', () {
      expect(categorize('gasoline'), 'Transport');
      expect(categorize('Jollibee lunch'), 'Food');
      expect(categorize('Meralco bill'), 'Bills');
      expect(categorize('Globe load'), 'Load & Internet');
      expect(categorize('groceries at SM'), 'Groceries');
      expect(categorize('a gift'), 'Others');
      expect(knownCategory('transportation'), 'Transport');
      expect(knownCategory('utilities'), 'Bills');
      expect(knownCategory('Business'), isNull);
    });

    test('amounts as people say them', () {
      expect(parseAmountCents('250'), 25000);
      expect(parseAmountCents('₱1,500'), 150000);
      expect(parseAmountCents('PHP 99.50'), 9950);
      expect(parseAmountCents('2k'), 200000);
      expect(parseAmountCents('none'), isNull);
      expect(amountsIn('I spent 250 pesos on gasoline'), {25000});
      expect(pesos(150000), '₱1,500');
      expect(pesos(9950), '₱99.50');
      expect(pesos(123456789), '₱1,234,567.89');
    });

    test('periods', () {
      expect(spendingPeriod(null, now).label, 'This month');
      expect(spendingPeriod('today', now).from, DateTime(2026, 11, 14));
      final oct = spendingPeriod('October', now);
      expect((oct.from, oct.to, oct.label), (DateTime(2026, 10), DateTime(2026, 11), 'October'));
      expect(spendingPeriod('December', now).from, DateTime(2025, 12), reason: 'past, not next month');
      expect(spendingPeriod('this year', now).from, DateTime(2026));
      expect(spendingPeriod('last week', now).from, DateTime(2026, 11, 2));
    });
  });

  group('finance tools', () {
    late ChatDatabase db;
    late ToolsRepository repo;
    late FakeToolPlanner planner;
    late ToolAgent agent;
    var clock = now;

    setUp(() {
      db = ChatDatabase(NativeDatabase.memory());
      repo = ToolsRepository(db);
      planner = FakeToolPlanner();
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
          clock: () => clock,
        ),
      );
    });
    tearDown(() => db.close());

    Future<ToolOutcome?> say(String message, String tool, Map<String, String> args) {
      planner.next = ToolRequest(tool, args);
      return agent.handle(message);
    }

    test('"I spent 250 pesos on gasoline" is recorded at once', () async {
      final o = await say('Raphael, I spent 250 pesos on gasoline.', 'add_expense',
          {'amount': '250', 'text': 'gasoline'});
      expect(o!.record.status, ToolCallStatus.done);
      expect(o.record.detail, '₱250 · Transport · gasoline · Today');
      expect(o.record.result, 'Recorded ₱250 for gasoline (Transport, today). Spent today: ₱250.');
      final row = (await repo.expenses()).single;
      expect((row.amountCents, row.category, row.note), (25000, 'Transport', 'gasoline'));
    });

    test('an amount the user did not say is never recorded', () async {
      final o = await say('I bought gasoline', 'add_expense', {'amount': '250', 'text': 'gasoline'});
      expect(o, isNull);
      expect(await repo.expenses(), isEmpty);
    });

    test('yesterday, a named category, and a made-up category dropped', () async {
      await say('Paid 1,500 for electricity yesterday', 'add_expense',
          {'amount': '1500', 'text': 'electricity', 'when': 'yesterday'});
      await say('180 for the printer under business', 'add_expense',
          {'amount': '180', 'text': 'printer', 'category': 'business'});
      await say('lunch 120 pesos', 'add_expense', {'amount': '120', 'text': 'lunch', 'category': 'Luxury dining'});
      final rows = await repo.expenses();
      final byNote = {for (final r in rows) r.note: r};
      expect(byNote['electricity']!.category, 'Bills');
      expect(byNote['electricity']!.spentAt.day, 13);
      expect(byNote['printer']!.category, 'Business', reason: 'the user named it');
      expect(byNote['lunch']!.category, 'Food', reason: 'invented category ignored');
    });

    test('summary: real totals, categories, comparison; the AI explains them', () async {
      await repo.addExpense(25000, 'Transport', 'gasoline', DateTime(2026, 11, 14, 8));
      await repo.addExpense(18000, 'Food', 'lunch', DateTime(2026, 11, 13, 12));
      await repo.addExpense(150000, 'Bills', 'electricity', DateTime(2026, 11, 5, 9));
      await repo.addExpense(90000, 'Bills', 'water', DateTime(2026, 10, 5, 9));
      final o = await say('How much did I spend this month?', 'spending_summary', {'when': 'this month'});
      expect(o!.explain, isTrue);
      expect(o.guidance, contains('only these figures'));
      final r = o.record.result!;
      expect(r, contains('This month: ₱1,930 in 3 expenses, about ₱138 a day.'));
      expect(r, contains('Bills ₱1,500 (78%), Transport ₱250 (13%), Food ₱180 (9%)'));
      expect(r, contains('Biggest: ₱1,500 for electricity'));
      expect(r, contains('Previous period: ₱900.'));

      final food = await say('How much on food this month?', 'spending_summary',
          {'when': 'this month', 'category': 'food'});
      expect(food!.record.result, startsWith('This month on Food: ₱180 in 1 expense'));

      final none = await say('How much did I spend in March?', 'spending_summary', {'when': 'March'});
      expect(none!.record.result, 'No expenses recorded for march.');
    });

    test('fix and delete the last expense', () async {
      await say('I spent 250 on gasoline', 'add_expense', {'amount': '250', 'text': 'gasoline'});
      final fix = await say('That was 205 not 250', 'edit_last_expense', {'amount': '205'});
      expect(fix!.record.detail, startsWith('₱250 for gasoline'));
      expect(fix.record.result, 'Changed to ₱205 for gasoline (Transport, today).');
      final del = await say('Delete the last expense', 'delete_last_expense', {});
      expect(del!.record.status, ToolCallStatus.done);
      expect(await repo.expenses(), isEmpty);
      final again = await say('Delete the last expense', 'delete_last_expense', {});
      expect(again!.record.status, ToolCallStatus.failed);
    });
  });

  group('planner', () {
    test('money talk reaches the router', () {
      for (final m in ['I spent 250 pesos on gasoline', 'how much did I spend this week', 'paid the rent']) {
        expect(LlmToolPlanner.mightNeedTool(m), isTrue, reason: m);
      }
    });

    test('"any new gmails today?" reads Gmail notifications without an AI call', () async {
      final p = LlmToolPlanner(keylessAi(), allTools);
      final r = await p.plan('Any new gmails today?');
      expect(r?.tool, 'read_notifications');
      expect(r?.args['app'], 'gmail');
    });
  });
}
