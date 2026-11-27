import 'package:flutter/material.dart';

import '../../../core/time_format.dart';
import '../../finance/finance.dart';
import '../data/tools_repository.dart';
import '../util/day_range.dart';
import 'tool.dart';

String _day(DateTime t, DateTime now) {
  final d = DateTime(t.year, t.month, t.day);
  final today = DateTime(now.year, now.month, now.day);
  if (d == today) return 'Today';
  if (d == today.subtract(const Duration(days: 1))) return 'Yesterday';
  return formatListDate(t, now: now);
}

String _describe(ExpenseRow e, DateTime now) =>
    '${pesos(e.amountCents)}${e.note.isEmpty ? '' : ' for ${e.note}'} (${e.category}, ${_day(e.spentAt, now).toLowerCase()})';

// -------------------------------------------------------------- record

/// "I spent 250 pesos on gasoline": recorded at once (unless "Ask before
/// acting" is on). Stays on the phone.
class AddExpenseTool extends RaphaelTool {
  const AddExpenseTool();
  @override
  String get name => 'add_expense';
  @override
  String get description =>
      'Record money the user spent. args: amount (number), text (what it was for), '
      'category (optional), when (optional, e.g. "yesterday")';
  @override
  String get title => 'Expense';
  @override
  IconData get icon => Icons.payments_outlined;
  @override
  bool get needsConfirmation => true;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final cents = parseAmountCents(RaphaelTool.need(a, 'amount', 'how much you spent'));
    if (cents == null) throw const ToolFailure('I could not tell how much you spent.');
    final what = RaphaelTool.opt(a, 'text') ?? '';
    final said = RaphaelTool.opt(a, 'category');
    final category = knownCategory(said) ?? (said != null ? _title(said) : categorize(what));
    final now = ctx.now();
    var at = now;
    final when = RaphaelTool.opt(a, 'when');
    if (when != null && !RegExp(r'^(now|today|just now)$', caseSensitive: false).hasMatch(when.trim())) {
      final r = DayRange.parse(when, now, preferPast: true);
      if (r == null) throw ToolFailure('I could not tell which day "$when" is.');
      at = DateTime(r.from.year, r.from.month, r.from.day, now.hour, now.minute);
      if (at.isAfter(now)) throw const ToolFailure('That day has not come yet.');
    }
    return ToolPlan(
      {'amount': '$cents', 'category': category, 'text': what, 'when': at.toIso8601String()},
      [pesos(cents), category, if (what.isNotEmpty) what, _day(at, now)].join(' · '),
    );
  }

  static String _title(String s) =>
      s.trim().split(RegExp(r'\s+')).map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final now = ctx.now();
    final at = DateTime.parse(a['when']!);
    final e = await ctx.repo.addExpense(int.parse(a['amount']!), a['category']!, a['text'] ?? '', at);
    final today = DateTime(now.year, now.month, now.day);
    final spentToday = (await ctx.repo.expenses(from: today, to: today.add(const Duration(days: 1))))
        .fold<int>(0, (s, x) => s + x.amountCents);
    return ToolOutput('Recorded ${_describe(e, now)}. Spent today: ${pesos(spentToday)}.');
  }
}

// ------------------------------------------------------------- summary

/// Totals and a breakdown for a period; the AI words the real figures.
class SpendingSummaryTool extends RaphaelTool {
  const SpendingSummaryTool();
  @override
  String get name => 'spending_summary';
  @override
  String get description =>
      'The user\'s own spending: totals, categories, daily average, comparison. '
      'args: when (e.g. "today", "this week", "October", "this month"), category (optional)';
  @override
  String get title => 'Spending';
  @override
  IconData get icon => Icons.pie_chart_outline_rounded;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final r = spendingPeriod(RaphaelTool.opt(a, 'when'), ctx.now());
    final cat = knownCategory(RaphaelTool.opt(a, 'category')) ?? RaphaelTool.opt(a, 'category');
    return ToolPlan(
      {'when': RaphaelTool.opt(a, 'when') ?? 'this month', 'category': ?cat},
      cat == null ? r.label : '${r.label} · $cat',
    );
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final now = ctx.now();
    final r = spendingPeriod(a['when'], now);
    final cat = a['category'];
    bool keep(ExpenseRow e) => cat == null || e.category.toLowerCase() == cat.toLowerCase();
    final rows = (await ctx.repo.expenses(from: r.from, to: r.to)).where(keep).toList();
    final what = cat == null ? '' : ' on $cat';
    if (rows.isEmpty) return ToolOutput('No expenses$what recorded for ${r.label.toLowerCase()}.');

    final s = SpendingSummary(r.label, r.from, r.to, [for (final e in rows) (e.amountCents, e.category)]);
    // The period before, same length (the previous month for a month).
    final isMonth = r.from.day == 1 && r.to == DateTime(r.from.year, r.from.month + 1);
    final prevFrom = isMonth ? DateTime(r.from.year, r.from.month - 1) : r.from.subtract(r.to.difference(r.from));
    final prev = (await ctx.repo.expenses(from: prevFrom, to: r.from))
        .where(keep)
        .fold<int>(0, (t, e) => t + e.amountCents);
    final biggest = rows.reduce((x, y) => y.amountCents > x.amountCents ? y : x);
    final lines = [
      '${r.label}$what: ${pesos(s.total)} in ${s.count} expense${s.count == 1 ? '' : 's'}, '
          'about ${pesos(s.dailyAverage(now))} a day.',
      if (cat == null)
        'By category: ${s.byCategory.take(6).map((c) => '${c.$1} ${pesos(c.$2)} (${(c.$2 * 100 / s.total).round()}%)').join(', ')}.',
      'Biggest: ${_describe(biggest, now)}.',
      'Previous period: ${pesos(prev)}.',
    ];
    return ToolOutput(lines.join('\n'), explain: true, guidance: guidance);
  }

  static const guidance =
      'These are the user\'s real spending records from RAPHAEL. Answer in two to four '
      'short sentences using only these figures: total first, then the main categories. '
      'Do not invent, estimate or round numbers beyond what is given; peso amounts as ₱.';
}

// ------------------------------------------------------------- fix / undo

/// "That was 205, not 250" / "put it under Food".
class EditLastExpenseTool extends RaphaelTool {
  const EditLastExpenseTool();
  @override
  String get name => 'edit_last_expense';
  @override
  String get description =>
      'Correct the most recently recorded expense. args: amount, category, text (any of them)';
  @override
  String get title => 'Fix expense';
  @override
  IconData get icon => Icons.edit_note_rounded;
  @override
  bool get needsConfirmation => true;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final amount = RaphaelTool.opt(a, 'amount');
    final cents = amount == null ? null : parseAmountCents(amount);
    if (amount != null && cents == null) throw const ToolFailure('I could not tell the new amount.');
    final cat = RaphaelTool.opt(a, 'category');
    final text = RaphaelTool.opt(a, 'text');
    if (cents == null && cat == null && text == null) {
      throw const ToolFailure('What should I change: the amount, the category or what it was for?');
    }
    return ToolPlan({
      'amount': ?cents?.toString(),
      'category': ?(cat == null ? null : knownCategory(cat) ?? cat),
      'text': ?text,
    }, 'Last expense');
  }

  @override
  Future<ToolPlan> resolve(ToolPlan plan, ToolContext ctx) async {
    final last = await ctx.repo.lastExpense();
    if (last == null) throw const ToolFailure('There are no expenses to change yet.');
    final a = plan.args;
    final after = [
      if (a['amount'] != null) pesos(int.parse(a['amount']!)),
      ?a['category'],
      ?a['text'],
    ].join(', ');
    return ToolPlan({...a, 'id': '${last.id}'}, '${_describe(last, ctx.now())} → $after');
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final id = int.parse(a['id']!);
    await ctx.repo.updateExpense(
      id,
      cents: a['amount'] == null ? null : int.parse(a['amount']!),
      category: a['category'],
      note: a['text'],
    );
    final e = await ctx.repo.expense(id);
    if (e == null) throw const ToolFailure('That expense no longer exists.');
    return ToolOutput('Changed to ${_describe(e, ctx.now())}.');
  }
}

/// "Delete the last expense".
class DeleteLastExpenseTool extends RaphaelTool {
  const DeleteLastExpenseTool();
  @override
  String get name => 'delete_last_expense';
  @override
  String get description => 'Delete the most recently recorded expense. args: none';
  @override
  String get title => 'Delete expense';
  @override
  IconData get icon => Icons.delete_outline_rounded;
  @override
  bool get needsConfirmation => true;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) => const ToolPlan({}, 'Last expense');

  @override
  Future<ToolPlan> resolve(ToolPlan plan, ToolContext ctx) async {
    final last = await ctx.repo.lastExpense();
    if (last == null) throw const ToolFailure('There are no expenses to delete.');
    return ToolPlan({'id': '${last.id}'}, _describe(last, ctx.now()));
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final e = await ctx.repo.expense(int.parse(a['id']!));
    if (e == null) throw const ToolFailure('That expense was already deleted.');
    await ctx.repo.deleteExpense(e.id);
    return ToolOutput('Deleted ${_describe(e, ctx.now())}.');
  }
}
