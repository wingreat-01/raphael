import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../../core/time_format.dart';
import '../../core/ui.dart';
import '../tools/data/tools_repository.dart';
import 'finance.dart';

/// Spending: totals for a period, a breakdown by category, and the list.
/// Recorded by voice ("I spent 250 pesos on gasoline") or by hand here.
class ExpensesTab extends StatefulWidget {
  const ExpensesTab(this.repo, {super.key});
  final ToolsRepository repo;

  @override
  State<ExpensesTab> createState() => _ExpensesTabState();
}

class _ExpensesTabState extends State<ExpensesTab> {
  String _period = 'this month';

  Future<void> _edit([ExpenseRow? e]) async {
    final r = await showDialog<(int, String, String)>(
      context: context,
      builder: (_) => _ExpenseDialog(expense: e),
    );
    if (r == null) return;
    final (cents, category, note) = r;
    if (e == null) {
      await widget.repo.addExpense(cents, category, note, DateTime.now());
    } else {
      await widget.repo.updateExpense(e.id, cents: cents, category: category, note: note);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final range = spendingPeriod(_period, now);
    final today = DateTime(now.year, now.month, now.day);
    return FutureBuilder(
      future: Future.wait([
        widget.repo.expenses(from: range.from, to: range.to),
        widget.repo.expenses(from: today, to: today.add(const Duration(days: 1))),
      ]),
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()));
        }
        final rows = snap.data![0];
        final todayTotal = snap.data![1].fold<int>(0, (s, e) => s + e.amountCents);
        final s = SpendingSummary(range.label, range.from, range.to,
            [for (final e in rows) (e.amountCents, e.category)]);
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: 'today', label: Text('Today')),
                          ButtonSegment(value: 'this week', label: Text('Week')),
                          ButtonSegment(value: 'this month', label: Text('Month')),
                          ButtonSegment(value: 'last month', label: Text('Last')),
                        ],
                        selected: {_period},
                        onSelectionChanged: (v) => setState(() => _period = v.first),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'Add expense',
                      onPressed: _edit,
                      icon: const Icon(Icons.add_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                GlassPanel(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(range.label.toUpperCase(),
                          style: const TextStyle(fontSize: 11, letterSpacing: 2, color: RaphaelColors.cyan)),
                      const SizedBox(height: 4),
                      Text(pesos(s.total),
                          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600, color: Colors.white)),
                      Text(
                        '${s.count} expense${s.count == 1 ? '' : 's'}'
                        '${s.count == 0 ? '' : '  ·  about ${pesos(s.dailyAverage(now))} a day'}'
                        '${_period == 'today' ? '' : '  ·  today ${pesos(todayTotal)}'}',
                        style: const TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
                      ),
                      if (s.byCategory.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        for (final (cat, cents) in s.byCategory)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              children: [
                                Expanded(child: Text(cat, style: const TextStyle(fontSize: 14))),
                                Text('${(cents * 100 / s.total).round()}%',
                                    style: const TextStyle(fontSize: 12, color: RaphaelColors.textMuted)),
                                const SizedBox(width: 12),
                                SizedBox(
                                  width: 96,
                                  child: Text(pesos(cents),
                                      textAlign: TextAlign.right,
                                      style: const TextStyle(fontSize: 14, color: RaphaelColors.ice)),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (rows.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      'Nothing recorded for this period. Try telling RAPHAEL: '
                      '"I spent 250 pesos on gasoline."',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: RaphaelColors.textMuted),
                    ),
                  ),
                for (final e in rows)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: GlassPanel(
                      padding: EdgeInsets.zero,
                      child: ListTile(
                        title: Text(e.note.isEmpty ? e.category : e.note),
                        subtitle: Text(
                          '${e.category}  ·  ${formatListDate(e.spentAt)}',
                          style: const TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
                        ),
                        onTap: () => _edit(e),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(pesos(e.amountCents),
                                style: const TextStyle(fontSize: 15, color: RaphaelColors.ice)),
                            IconButton(
                              tooltip: 'Delete expense',
                              icon: const Icon(Icons.delete_outline_rounded),
                              color: RaphaelColors.textMuted,
                              onPressed: () => widget.repo.deleteExpense(e.id),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ExpenseDialog extends StatefulWidget {
  const _ExpenseDialog({this.expense});
  final ExpenseRow? expense;

  @override
  State<_ExpenseDialog> createState() => _ExpenseDialogState();
}

class _ExpenseDialogState extends State<_ExpenseDialog> {
  late final _amount = TextEditingController(
      text: widget.expense == null ? '' : pesos(widget.expense!.amountCents).substring(1));
  late final _note = TextEditingController(text: widget.expense?.note ?? '');
  late String? _category = widget.expense?.category;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cents = parseAmountCents(_amount.text);
    final guess = _category ?? categorize(_note.text);
    final cats = {...expenseCategories, guess}.toList();
    return AlertDialog(
      backgroundColor: RaphaelColors.surface,
      title: Text(widget.expense == null ? 'New expense' : 'Edit expense'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _amount,
              autofocus: widget.expense == null,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.,]'))],
              decoration: const InputDecoration(labelText: 'Amount', prefixText: '₱ '),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _note,
              decoration: const InputDecoration(labelText: 'For (e.g. gasoline)'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: guess,
              items: [for (final c in cats) DropdownMenuItem(value: c, child: Text(c))],
              decoration: const InputDecoration(labelText: 'Category'),
              onChanged: (v) => setState(() => _category = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: cents == null ? null : () => Navigator.pop(context, (cents, guess, _note.text.trim())),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
