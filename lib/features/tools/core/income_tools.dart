import 'package:flutter/material.dart';

import '../../../core/time_format.dart';
import '../../finance/exchange_rates.dart';
import '../../finance/finance.dart';
import '../data/tools_repository.dart';
import '../util/day_range.dart';
import '../util/when_parser.dart';
import 'tool.dart';

String _amount(IncomeRow i) => i.currency == 'PHP'
    ? pesos(i.phpCents)
    : '${money(i.amountCents, i.currency)} (${pesos(i.phpCents)})';

/// Progress of every goal, one line each (empty when there are none).
Future<List<String>> _goalLines(ToolContext ctx) async {
  final now = ctx.now();
  return [
    for (final g in await ctx.repo.goals())
      (await progressOf(g, ctx.repo, now)).describe(),
  ];
}

Future<GoalProgress> progressOf(GoalRow g, ToolsRepository repo, DateTime now) async => GoalProgress(
      name: g.name,
      target: g.targetCents,
      earned: await repo.incomeTotal(from: g.startAt, to: now.add(const Duration(minutes: 1))),
      start: g.startAt,
      due: g.dueAt,
      now: now,
    );

// -------------------------------------------------------------- record

/// "Add $5 income from Loggy", "add P500 income from repair".
class AddIncomeTool extends RaphaelTool {
  const AddIncomeTool();
  @override
  String get name => 'add_income';
  @override
  String get description =>
      'Record money the user earned or received. args: amount (with its currency sign, '
      'e.g. "\$5" or "₱500"), text (the source, e.g. "Loggy", "repair"), when (optional)';
  @override
  String get title => 'Income';
  @override
  IconData get icon => Icons.savings_outlined;
  @override
  bool get needsConfirmation => true;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final m = parseMoney(RaphaelTool.need(a, 'amount', 'how much you earned'));
    if (m == null) throw const ToolFailure('I could not tell how much you earned.');
    final source = incomeSource(RaphaelTool.opt(a, 'text') ?? 'Other');
    final now = ctx.now();
    var at = now;
    final when = RaphaelTool.opt(a, 'when');
    if (when != null && !RegExp(r'^(now|today)$', caseSensitive: false).hasMatch(when.trim())) {
      final r = DayRange.parse(when, now, preferPast: true);
      if (r == null) throw ToolFailure('I could not tell which day "$when" is.');
      at = DateTime(r.from.year, r.from.month, r.from.day, now.hour, now.minute);
      if (at.isAfter(now)) throw const ToolFailure('That day has not come yet.');
    }
    return ToolPlan(
      {'amount': '${m.$1}', 'currency': m.$2, 'text': source, 'when': at.toIso8601String()},
      '${money(m.$1, m.$2)} · $source · ${formatListDate(at, now: now)}',
    );
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final cents = int.parse(a['amount']!);
    final currency = a['currency']!;
    var rate = 1.0;
    var note = '';
    if (currency == 'USD') {
      final UsdRate r;
      try {
        r = await ctx.fx.usdToPhp();
      } on RateException catch (e) {
        throw ToolFailure(e.message);
      }
      rate = r.pesos;
      note = ' at ₱${rate.toStringAsFixed(2)} per \$1'
          '${r.fresh ? '' : ' (last saved rate, from ${formatListDate(r.day)})'}';
    }
    final php = (cents * rate).round();
    final i = await ctx.repo.addIncome(cents, currency, php, rate, a['text']!, DateTime.parse(a['when']!));
    final now = ctx.now();
    final month = await ctx.repo.incomeTotal(
        from: DateTime(now.year, now.month), to: DateTime(now.year, now.month + 1));
    final goals = await _goalLines(ctx);
    return ToolOutput([
      'Recorded ${_amount(i)} from ${i.source}$note. Income this month: ${pesos(month)}.',
      ...goals,
    ].join('\n'));
  }
}

/// "How much did I earn this month?", "income from repair in October".
class IncomeSummaryTool extends RaphaelTool {
  const IncomeSummaryTool();
  @override
  String get name => 'income_summary';
  @override
  String get description =>
      'The user\'s recorded income: totals by source. args: when (e.g. "this month", '
      '"October"), text (optional source)';
  @override
  String get title => 'Income';
  @override
  IconData get icon => Icons.account_balance_wallet_outlined;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final r = spendingPeriod(RaphaelTool.opt(a, 'when'), ctx.now());
    final src = RaphaelTool.opt(a, 'text');
    final source = src == null ? null : incomeSource(src);
    return ToolPlan({'when': RaphaelTool.opt(a, 'when') ?? 'this month', 'text': ?source},
        source == null ? r.label : '${r.label} · $source');
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final now = ctx.now();
    final r = spendingPeriod(a['when'], now);
    final source = a['text'];
    final rows = (await ctx.repo.incomes(from: r.from, to: r.to))
        .where((i) => source == null || i.source.toLowerCase() == source.toLowerCase())
        .toList();
    final from = source == null ? '' : ' from $source';
    if (rows.isEmpty) return ToolOutput('No income$from recorded for ${r.label.toLowerCase()}.');
    final s = SpendingSummary(r.label, r.from, r.to, [for (final i in rows) (i.phpCents, i.source)]);
    final spent = (await ctx.repo.expenses(from: r.from, to: r.to)).fold<int>(0, (t, e) => t + e.amountCents);
    final usd = rows.where((i) => i.currency == 'USD').fold<int>(0, (t, i) => t + i.amountCents);
    return ToolOutput([
      '${r.label}$from: ${pesos(s.total)} in ${s.count} entr${s.count == 1 ? 'y' : 'ies'}'
          '${usd == 0 ? '' : ' (including ${money(usd, 'USD')} converted to pesos)'}.',
      if (source == null)
        'By source: ${s.byCategory.take(9).map((c) => '${c.$1} ${pesos(c.$2)}').join(', ')}.',
      if (source == null) 'Spent in the same period: ${pesos(spent)}; left over: ${pesos(s.total - spent)}.',
      ...await _goalLines(ctx),
    ].join('\n'), explain: true, guidance: _guidance);
  }

  static const _guidance =
      'These are the user\'s real income records from RAPHAEL. Answer in two to four short '
      'sentences using only these figures (total first, then the main sources, then any goal). '
      'Do not invent or estimate numbers; peso amounts as ₱.';
}

/// "Delete the last income".
class DeleteLastIncomeTool extends RaphaelTool {
  const DeleteLastIncomeTool();
  @override
  String get name => 'delete_last_income';
  @override
  String get description => 'Delete the most recently recorded income. args: none';
  @override
  String get title => 'Delete income';
  @override
  IconData get icon => Icons.delete_outline_rounded;
  @override
  bool get needsConfirmation => true;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) => const ToolPlan({}, 'Last income');

  @override
  Future<ToolPlan> resolve(ToolPlan plan, ToolContext ctx) async {
    final last = await ctx.repo.lastIncome();
    if (last == null) throw const ToolFailure('There is no income to delete.');
    return ToolPlan({'id': '${last.id}'}, '${_amount(last)} from ${last.source}');
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final i = await ctx.repo.income(int.parse(a['id']!));
    if (i == null) throw const ToolFailure('That income was already deleted.');
    await ctx.repo.deleteIncome(i.id);
    return ToolOutput('Deleted ${_amount(i)} from ${i.source}.');
  }
}

// --------------------------------------------------------------- goals

/// "Set a goal of ₱100,000 for a new laptop by March 31".
class SetGoalTool extends RaphaelTool {
  const SetGoalTool();
  @override
  String get name => 'set_goal';
  @override
  String get description =>
      'Set a money goal to reach with income by a date or for a whole year. args: amount, '
      'when (a date like "March 31", or a year like "2027" / "this year"), '
      'title (only if the user named it)';
  @override
  String get title => 'Goal';
  @override
  IconData get icon => Icons.flag_outlined;
  @override
  bool get needsConfirmation => true;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final m = parseMoney(RaphaelTool.need(a, 'amount', 'the goal amount'));
    if (m == null) throw const ToolFailure('I could not tell the goal amount.');
    if (m.$2 != 'PHP') throw const ToolFailure('Please give the goal in pesos.');
    final now = ctx.now();
    final phrase = RaphaelTool.need(a, 'when', 'the date or year to reach it by');
    // A whole year: all income from January 1 to December 31 counts.
    final year = goalYear(phrase, now);
    if (year != null) {
      final name = RaphaelTool.opt(a, 'title') ?? '$year goal';
      return ToolPlan(
        {
          'amount': '${m.$1}',
          'title': name,
          'start': DateTime(year).toIso8601String(),
          'when': DateTime(year, 12, 31).toIso8601String(),
        },
        '$name · ${pesos(m.$1)} for $year',
      );
    }
    final due = goalDate(phrase, now) ?? WhenParser.parse(phrase, now);
    if (due == null) throw ToolFailure('I could not tell the date from "$phrase". Try "by March 31".');
    if (!due.isAfter(now)) throw const ToolFailure('That date has already passed.');
    final name = RaphaelTool.opt(a, 'title') ?? 'Goal';
    final day = DateTime(due.year, due.month, due.day);
    return ToolPlan(
      {'amount': '${m.$1}', 'title': name, 'when': day.toIso8601String()},
      '$name · ${pesos(m.$1)} by ${formatListDate(day, now: now)}',
    );
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final now = ctx.now();
    final start = a['start'] == null ? now : DateTime.parse(a['start']!);
    final g = await ctx.repo.addGoal(a['title']!, int.parse(a['amount']!), start, DateTime.parse(a['when']!));
    final p = await progressOf(g, ctx.repo, now);
    if (isYearGoal(g.startAt, g.dueAt)) {
      final y = g.startAt.year;
      final so = p.started
          ? 'All income recorded in $y counts, so you are at ${pesos(p.earned)} (${p.percent}%) already. '
              'About ${pesos(p.perDayNeeded)} a day for the rest of the year.'
          : 'All income recorded in $y counts: about ${pesos(p.perDayNeeded)} a day.';
      return ToolOutput('Goal set: ${pesos(g.targetCents)} for $y. $so');
    }
    return ToolOutput('Goal set: ${pesos(g.targetCents)} by ${formatListDate(g.dueAt, now: now)}. '
        'Income you record from now on counts toward it: about ${pesos(p.perDayNeeded)} a day.');
  }
}

/// "How is my goal?", "how far am I from my laptop goal?".
class GoalProgressTool extends RaphaelTool {
  const GoalProgressTool();
  @override
  String get name => 'goal_progress';
  @override
  String get description => 'Progress toward the user\'s money goals. args: none';
  @override
  String get title => 'Goals';
  @override
  IconData get icon => Icons.flag_circle_outlined;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) => const ToolPlan({}, 'Your goals');

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final lines = await _goalLines(ctx);
    if (lines.isEmpty) {
      return const ToolOutput('You have no goals yet. Try: "Set a goal of ₱50,000 by March 31".');
    }
    return ToolOutput(lines.join('\n'));
  }
}

/// "Delete my laptop goal".
class DeleteGoalTool extends RaphaelTool {
  const DeleteGoalTool();
  @override
  String get name => 'delete_goal';
  @override
  String get description => 'Remove a money goal. args: title (its name, if the user said it)';
  @override
  String get title => 'Delete goal';
  @override
  IconData get icon => Icons.delete_outline_rounded;
  @override
  bool get needsConfirmation => true;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) =>
      ToolPlan({'title': ?RaphaelTool.opt(a, 'title')}, RaphaelTool.opt(a, 'title') ?? 'Goal');

  @override
  Future<ToolPlan> resolve(ToolPlan plan, ToolContext ctx) async {
    final goals = await ctx.repo.goals();
    final name = plan.args['title']?.toLowerCase();
    final match = name == null ? goals : goals.where((g) => g.name.toLowerCase().contains(name)).toList();
    if (match.isEmpty) throw const ToolFailure('I could not find that goal.');
    if (match.length > 1) {
      throw ToolFailure('Which goal: ${match.map((g) => g.name).join(', ')}? Say its name.');
    }
    final g = match.single;
    final when = isYearGoal(g.startAt, g.dueAt) ? 'for ${g.startAt.year}' : 'by ${formatListDate(g.dueAt)}';
    return ToolPlan({'id': '${g.id}'}, '${g.name} · ${pesos(g.targetCents)} $when');
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final g = await ctx.repo.goal(int.parse(a['id']!));
    if (g == null) throw const ToolFailure('That goal was already removed.');
    await ctx.repo.deleteGoal(g.id);
    return ToolOutput('Removed the goal "${g.name}". Your income records are kept.');
  }
}
