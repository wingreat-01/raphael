import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/services.dart';
import '../../app/theme.dart';
import '../../core/time_format.dart';
import '../../core/ui.dart';
import '../tools/core/income_tools.dart' show progressOf;
import '../tools/data/tools_repository.dart';
import 'exchange_rates.dart';
import 'finance.dart';

/// Goals with progress, income by source, and the income list.
class IncomeTab extends StatefulWidget {
  const IncomeTab(this.repo, {super.key});
  final ToolsRepository repo;

  @override
  State<IncomeTab> createState() => _IncomeTabState();
}

class _IncomeTabState extends State<IncomeTab> {
  String _period = 'this month';

  Future<void> _addIncome() async {
    final fx = AppServices.of(context).tools.context.fx;
    final r = await showDialog<(int, String, String)>(
      context: context,
      builder: (_) => const _IncomeDialog(),
    );
    if (r == null) return;
    final (cents, currency, source) = r;
    var rate = 1.0;
    if (currency == 'USD') {
      try {
        rate = (await fx.usdToPhp()).pesos;
      } on RateException catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
        }
        return;
      }
    }
    await widget.repo.addIncome(
      cents,
      currency,
      (cents * rate).round(),
      rate,
      source,
      DateTime.now(),
    );
  }

  Future<void> _addGoal() async {
    final r = await showDialog<(String, int, DateTime?, DateTime)>(
      context: context,
      builder: (_) => const _GoalDialog(),
    );
    if (r == null) return;
    await widget.repo.addGoal(r.$1, r.$2, r.$3 ?? DateTime.now(), r.$4);
  }

  Future<(List<IncomeRow>, List<GoalProgress>, List<GoalRow>)> _load() async {
    final now = DateTime.now();
    final range = spendingPeriod(_period, now);
    final goals = await widget.repo.goals();
    return (
      await widget.repo.incomes(from: range.from, to: range.to),
      [for (final g in goals) await progressOf(g, widget.repo, now)],
      goals,
    );
  }

  @override
  Widget build(BuildContext context) {
    final range = spendingPeriod(_period, DateTime.now());
    return FutureBuilder(
      future: _load(),
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final (rows, progress, goals) = snap.data!;
        final s = SpendingSummary(range.label, range.from, range.to, [
          for (final i in rows) (i.phpCents, i.source),
        ]);
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'GOALS',
                        style: TextStyle(
                          fontSize: 11,
                          letterSpacing: 2,
                          color: RaphaelColors.cyan,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _addGoal,
                      icon: const Icon(Icons.flag_outlined, size: 18),
                      label: const Text('New goal'),
                    ),
                  ],
                ),
                if (progress.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(
                      'No goals yet. Try: "Set a goal of ₱50,000 by March 31".',
                      style: TextStyle(
                        fontSize: 13,
                        color: RaphaelColors.textMuted,
                      ),
                    ),
                  ),
                for (final (i, p) in progress.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: GlassPanel(
                      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  p.name,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Text(
                                '${p.percent}%',
                                style: const TextStyle(
                                  color: RaphaelColors.gold,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Remove goal',
                                icon: const Icon(Icons.close_rounded, size: 18),
                                color: RaphaelColors.textMuted,
                                onPressed: () =>
                                    widget.repo.deleteGoal(goals[i].id),
                              ),
                            ],
                          ),
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: p.percent / 100,
                                minHeight: 8,
                                color: p.reached || p.onPace
                                    ? RaphaelColors.gold
                                    : RaphaelColors.error,
                                backgroundColor: RaphaelColors.stroke,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${pesos(p.earned)} of ${pesos(p.target)} · '
                            '${isYearGoal(p.start, p.due) ? 'for ${p.start.year}' : 'due ${formatListDate(p.due)}'}\n'
                            '${p.reached
                                ? 'Goal reached!'
                                : !p.started
                                ? 'Starts January 1 · about ${pesos(p.perDayNeeded)} a day'
                                : p.daysLeft < 0
                                ? 'Past due, ${pesos(p.remaining)} short'
                                : '${pesos(p.remaining)} to go · about ${pesos(p.perDayNeeded)} a day · ${p.onPace ? 'on pace' : 'behind pace'}'}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: RaphaelColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: 'today', label: Text('Today')),
                          ButtonSegment(
                            value: 'this week',
                            label: Text('Week'),
                          ),
                          ButtonSegment(
                            value: 'this month',
                            label: Text('Month'),
                          ),
                          ButtonSegment(
                            value: 'last month',
                            label: Text('Last'),
                          ),
                        ],
                        selected: {_period},
                        onSelectionChanged: (v) =>
                            setState(() => _period = v.first),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'Add income',
                      onPressed: _addIncome,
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
                      Text(
                        'INCOME · ${range.label.toUpperCase()}',
                        style: const TextStyle(
                          fontSize: 11,
                          letterSpacing: 2,
                          color: RaphaelColors.cyan,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        pesos(s.total),
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                      for (final (src, cents) in s.byCategory)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            children: [
                              Expanded(child: Text(src)),
                              Text(
                                pesos(cents),
                                style: const TextStyle(
                                  color: RaphaelColors.ice,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (rows.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      'No income recorded for this period. Try: "Add \$5 income from Loggy".',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: RaphaelColors.textMuted),
                    ),
                  ),
                for (final i in rows)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: GlassPanel(
                      padding: EdgeInsets.zero,
                      child: ListTile(
                        title: Text(i.source),
                        subtitle: Text(
                          '${formatListDate(i.receivedAt)}'
                          '${i.currency == 'USD' ? '  ·  ${money(i.amountCents, 'USD')} at ₱${i.rate.toStringAsFixed(2)}' : ''}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: RaphaelColors.textMuted,
                          ),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              pesos(i.phpCents),
                              style: const TextStyle(
                                fontSize: 15,
                                color: RaphaelColors.ice,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Delete income',
                              icon: const Icon(Icons.delete_outline_rounded),
                              color: RaphaelColors.textMuted,
                              onPressed: () => widget.repo.deleteIncome(i.id),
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

class _IncomeDialog extends StatefulWidget {
  const _IncomeDialog();
  @override
  State<_IncomeDialog> createState() => _IncomeDialogState();
}

class _IncomeDialogState extends State<_IncomeDialog> {
  final _amount = TextEditingController();
  final _source = TextEditingController();
  String _currency = 'PHP';

  @override
  void dispose() {
    _amount.dispose();
    _source.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cents = parseAmountCents(_amount.text);
    return AlertDialog(
      backgroundColor: RaphaelColors.surface,
      title: const Text('New income'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'PHP', label: Text('₱')),
                    ButtonSegment(value: 'USD', label: Text(r'$')),
                  ],
                  selected: {_currency},
                  onSelectionChanged: (v) =>
                      setState(() => _currency = v.first),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _amount,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')),
                    ],
                    decoration: const InputDecoration(labelText: 'Amount'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            Autocomplete<String>(
              optionsBuilder: (v) => {
                ...incomeSources.values,
              }.where((s) => s.toLowerCase().contains(v.text.toLowerCase())),
              onSelected: (s) => _source.text = s,
              fieldViewBuilder: (context, ctl, focus, submit) => TextField(
                controller: ctl,
                focusNode: focus,
                decoration: const InputDecoration(
                  labelText: 'From (e.g. Repair)',
                ),
                onChanged: (t) => _source.text = t,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: cents == null
              ? null
              : () => Navigator.pop(context, (
                  cents,
                  _currency,
                  incomeSource(_source.text),
                )),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _GoalDialog extends StatefulWidget {
  const _GoalDialog();
  @override
  State<_GoalDialog> createState() => _GoalDialogState();
}

class _GoalDialogState extends State<_GoalDialog> {
  final _name = TextEditingController();
  final _amount = TextEditingController();
  DateTime? _due;
  bool _byYear = false;
  late int _year = DateTime.now().year;

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cents = parseAmountCents(_amount.text);
    return AlertDialog(
      backgroundColor: RaphaelColors.surface,
      title: const Text('New goal'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'Name (e.g. New laptop)',
              ),
            ),
            TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')),
              ],
              decoration: const InputDecoration(
                labelText: 'Amount',
                prefixText: '₱ ',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('By date')),
                ButtonSegment(value: true, label: Text('By year')),
              ],
              selected: {_byYear},
              onSelectionChanged: (v) => setState(() => _byYear = v.first),
            ),
            const SizedBox(height: 8),
            if (_byYear)
              DropdownButtonFormField<int>(
                initialValue: _year,
                decoration: const InputDecoration(
                  labelText: 'Year (all income Jan 1 – Dec 31)',
                ),
                items: [
                  for (
                    var y = DateTime.now().year;
                    y <= DateTime.now().year + 5;
                    y++
                  )
                    DropdownMenuItem(value: y, child: Text('$y')),
                ],
                onChanged: (v) => setState(() => _year = v ?? _year),
              )
            else
              OutlinedButton.icon(
                icon: const Icon(Icons.event_rounded, size: 18),
                label: Text(
                  _due == null ? 'Reach it by…' : 'By ${formatListDate(_due!)}',
                ),
                onPressed: () async {
                  final now = DateTime.now();
                  final d = await showDatePicker(
                    context: context,
                    firstDate: now.add(const Duration(days: 1)),
                    lastDate: DateTime(now.year + 10),
                    initialDate:
                        _due ?? DateTime(now.year, now.month + 3, now.day),
                  );
                  if (d != null) setState(() => _due = d);
                },
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: cents == null || (!_byYear && _due == null)
              ? null
              : () {
                  final typed = _name.text.trim();
                  Navigator.pop(
                    context,
                    _byYear
                        ? (
                            typed.isEmpty ? '$_year goal' : typed,
                            cents,
                            DateTime(_year),
                            DateTime(_year, 12, 31),
                          )
                        : (typed.isEmpty ? 'Goal' : typed, cents, null, _due!),
                  );
                },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
