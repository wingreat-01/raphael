import 'package:flutter/material.dart';

import '../../app/services.dart';
import '../../app/theme.dart';
import '../../core/time_format.dart';
import '../../core/ui.dart';
import '../finance/expenses_tab.dart';
import '../finance/income_tab.dart';
import 'core/tool.dart';
import 'data/reminder_service.dart';
import 'data/tools_repository.dart';
import 'tools_services.dart';
import 'util/calculator.dart';
import 'util/unit_converter.dart';
import 'util/when_parser.dart';

/// Notes, reminders, agenda, utilities and documents.
/// Everything here is stored and processed on the device.
class ToolsScreen extends StatelessWidget {
  const ToolsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final tools = AppServices.of(context).tools;
    return DefaultTabController(
      length: 7,
      child: Column(
        children: [
          const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: RaphaelColors.cyan,
            unselectedLabelColor: RaphaelColors.textMuted,
            indicatorColor: RaphaelColors.cyan,
            dividerColor: RaphaelColors.stroke,
            tabs: [
              Tab(text: 'Notes'),
              Tab(text: 'Reminders'),
              Tab(text: 'Agenda'),
              Tab(text: 'Expenses'),
              Tab(text: 'Income & goals'),
              Tab(text: 'Calculator'),
              Tab(text: 'Documents'),
            ],
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: tools.repo,
              builder: (context, _) => TabBarView(
                children: [
                  _NotesTab(tools),
                  _RemindersTab(tools),
                  _AgendaTab(tools),
                  ExpensesTab(tools.repo),
                  IncomeTab(tools.repo),
                  const _UtilitiesTab(),
                  _DocumentsTab(tools),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _page(List<Widget> children) => Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: children),
      ),
    );

Widget _hint(String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Text(text, textAlign: TextAlign.center,
          style: const TextStyle(color: RaphaelColors.textMuted)),
    );

void _toast(BuildContext context, String m) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

/// Shared "async list" helper: rebuilds when the repository notifies.
class _Async<T> extends StatelessWidget {
  const _Async(this.future, this.builder);
  final Future<T> future;
  final Widget Function(T data) builder;

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
        future: future,
        builder: (context, s) => s.hasData
            ? builder(s.data as T)
            : const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              ),
      );
}

// ------------------------------------------------------------------ notes

class _NotesTab extends StatelessWidget {
  const _NotesTab(this.tools);
  final ToolsServices tools;

  Future<void> _edit(BuildContext context, [NoteRow? note]) async {
    final r = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _TwoFieldDialog(
        title: note == null ? 'New note' : 'Edit note',
        first: note?.title ?? '',
        firstLabel: 'Title',
        second: note?.content ?? '',
        secondLabel: 'Note',
      ),
    );
    if (r == null) return;
    final (title, content) = r;
    if (note == null) {
      await tools.repo.addNote(title.isEmpty ? 'Untitled' : title, content);
    } else {
      await tools.repo.updateNote(note.id, title.isEmpty ? 'Untitled' : title, content);
    }
  }

  @override
  Widget build(BuildContext context) => _Async(
        tools.repo.notes(),
        (notes) => _page([
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonalIcon(
              onPressed: () => _edit(context),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('New note'),
            ),
          ),
          const SizedBox(height: 8),
          if (notes.isEmpty) _hint('No notes yet. Try asking RAPHAEL: "Write down that…"'),
          for (final n in notes)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: GlassPanel(
                padding: EdgeInsets.zero,
                child: ListTile(
                  title: Text(n.title),
                  subtitle: Text(
                    '${formatListDate(n.updatedAt)} · ${n.content}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
                  ),
                  onTap: () => _edit(context, n),
                  trailing: IconButton(
                    tooltip: 'Delete note',
                    icon: const Icon(Icons.delete_outline_rounded),
                    color: RaphaelColors.textMuted,
                    onPressed: () => tools.repo.deleteNote(n.id),
                  ),
                ),
              ),
            ),
        ]),
      );
}

// -------------------------------------------------------------- reminders

class _RemindersTab extends StatelessWidget {
  const _RemindersTab(this.tools);
  final ToolsServices tools;

  Future<void> _add(BuildContext context) async {
    final r = await showDialog<(String, String)>(
      context: context,
      builder: (_) => const _TwoFieldDialog(
        title: 'New reminder',
        first: '',
        firstLabel: 'Remind me to…',
        second: '',
        secondLabel: 'When (e.g. "tomorrow 9am", "in 30 minutes")',
        previewWhen: true,
      ),
    );
    if (r == null || !context.mounted) return;
    final when = WhenParser.parse(r.$2, DateTime.now());
    if (when == null) {
      _toast(context, 'I could not understand "${r.$2}".');
      return;
    }
    try {
      await tools.reminders.create(r.$1, when);
      if (context.mounted) _toast(context, 'Reminder set for ${formatWhen(when)}.');
    } on ReminderException catch (e) {
      if (context.mounted) _toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) => _Async(
        tools.repo.reminders(includeDone: true),
        (all) {
          final upcoming = all.where((r) => r.status == ReminderStatus.scheduled).toList();
          final past = all.where((r) => r.status != ReminderStatus.scheduled).toList().reversed;
          final notifier = tools.reminders.notifier;
          return _page([
            GlassPanel(
              child: Row(
                children: [
                  Icon(
                    tools.systemNotifications
                        ? Icons.notifications_active_outlined
                        : Icons.info_outline_rounded,
                    color: RaphaelColors.cyan,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      tools.systemNotifications
                          ? 'Reminders arrive as phone notifications, even when '
                              'RAPHAEL is closed.'
                          : 'This version can only alert you while RAPHAEL is open '
                              '(browsers cannot schedule notifications). Use the '
                              'Android app for reliable reminders.',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  if (notifier is SystemReminderNotifier)
                    TextButton(
                      onPressed: notifier.requestExactAlarms,
                      child: const Text('Exact timing'),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                onPressed: () => _add(context),
                icon: const Icon(Icons.add_alert_outlined, size: 18),
                label: const Text('New reminder'),
              ),
            ),
            const SizedBox(height: 8),
            if (upcoming.isEmpty) _hint('No upcoming reminders.'),
            for (final r in upcoming)
              _reminderTile(context, r, active: true),
            if (past.isNotEmpty) const SectionLabel('Past'),
            for (final r in past.take(20)) _reminderTile(context, r, active: false),
          ]);
        },
      );

  Widget _reminderTile(BuildContext context, ReminderRow r, {required bool active}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: GlassPanel(
          padding: EdgeInsets.zero,
          child: ListTile(
            leading: Icon(
              active ? Icons.alarm_rounded : Icons.alarm_off_rounded,
              color: active ? RaphaelColors.cyan : RaphaelColors.textMuted,
            ),
            title: Text(r.text_),
            subtitle: Text(
              '${formatWhen(r.dueAt)}${active ? '' : ' · ${r.status.name}'}',
              style: const TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
            ),
            trailing: IconButton(
              tooltip: active ? 'Cancel reminder' : 'Remove',
              icon: Icon(active ? Icons.close_rounded : Icons.delete_outline_rounded),
              color: RaphaelColors.textMuted,
              onPressed: () => active
                  ? tools.reminders.cancel(r.id)
                  : tools.repo.deleteReminder(r.id),
            ),
          ),
        ),
      );
}

// ----------------------------------------------------------------- agenda

class _AgendaTab extends StatelessWidget {
  const _AgendaTab(this.tools);
  final ToolsServices tools;

  Future<void> _add(BuildContext context, AgendaKind kind) async {
    final r = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _TwoFieldDialog(
        title: kind == AgendaKind.event ? 'New event' : 'New task',
        first: '',
        firstLabel: kind == AgendaKind.event ? 'Event' : 'Task',
        second: '',
        secondLabel: kind == AgendaKind.event
            ? 'When (e.g. "friday 3pm")'
            : 'Due (optional, e.g. "monday")',
        previewWhen: true,
      ),
    );
    if (r == null || !context.mounted) return;
    DateTime? when;
    if (r.$2.trim().isNotEmpty) {
      when = WhenParser.parse(r.$2, DateTime.now());
      if (when == null) {
        _toast(context, 'I could not understand "${r.$2}".');
        return;
      }
    } else if (kind == AgendaKind.event) {
      _toast(context, 'An event needs a date and time.');
      return;
    }
    await tools.repo.addAgenda(
      kind,
      r.$1,
      when,
      kind == AgendaKind.event ? when!.add(const Duration(hours: 1)) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final from = DateTime(now.year, now.month, now.day);
    return _Async(
      tools.repo.agenda(from: from, to: from.add(const Duration(days: 31))),
      (items) {
        final byDay = <DateTime?, List<AgendaRow>>{};
        for (final i in items) {
          final s = i.startAt;
          byDay.putIfAbsent(s == null ? null : DateTime(s.year, s.month, s.day), () => []).add(i);
        }
        final days = byDay.keys.whereType<DateTime>().toList()..sort();
        return _page([
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => _add(context, AgendaKind.event),
                icon: const Icon(Icons.event_outlined, size: 18),
                label: const Text('Event'),
              ),
              FilledButton.tonalIcon(
                onPressed: () => _add(context, AgendaKind.task),
                icon: const Icon(Icons.add_task_rounded, size: 18),
                label: const Text('Task'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'This calendar lives inside RAPHAEL. Syncing with your phone\'s '
            'calendar is planned for a later phase.',
            style: TextStyle(fontSize: 11, color: RaphaelColors.textMuted),
          ),
          if (items.isEmpty) _hint('Nothing in the next 31 days.'),
          for (final d in days) ...[
            SectionLabel(formatLongDate(d)),
            for (final i in byDay[d]!) _tile(i),
          ],
          if (byDay[null] != null) ...[
            const SectionLabel('Tasks without a date'),
            for (final i in byDay[null]!) _tile(i),
          ],
        ]);
      },
    );
  }

  Widget _tile(AgendaRow i) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: GlassPanel(
          padding: EdgeInsets.zero,
          child: ListTile(
            leading: i.kind == AgendaKind.task
                ? Checkbox(
                    value: i.done,
                    onChanged: (v) => tools.repo.setTaskDone(i.id, v ?? false),
                  )
                : const Icon(Icons.event_rounded, color: RaphaelColors.cyan),
            title: Text(
              i.title,
              style: TextStyle(
                decoration: i.done ? TextDecoration.lineThrough : null,
                color: i.done ? RaphaelColors.textMuted : null,
              ),
            ),
            subtitle: i.startAt == null
                ? null
                : Text(
                    i.kind == AgendaKind.event
                        ? '${formatClock(i.startAt!)}${i.endAt == null ? '' : ' – ${formatClock(i.endAt!)}'}'
                        : 'Due ${formatClock(i.startAt!)}',
                    style: const TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
                  ),
            trailing: IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline_rounded),
              color: RaphaelColors.textMuted,
              onPressed: () => tools.repo.deleteAgenda(i.id),
            ),
          ),
        ),
      );
}

// -------------------------------------------------------------- utilities

class _UtilitiesTab extends StatefulWidget {
  const _UtilitiesTab();
  @override
  State<_UtilitiesTab> createState() => _UtilitiesTabState();
}

class _UtilitiesTabState extends State<_UtilitiesTab> {
  final _expr = TextEditingController();
  final _value = TextEditingController(text: '1');
  final _from = TextEditingController(text: 'mile');
  final _to = TextEditingController(text: 'km');

  @override
  void dispose() {
    for (final c in [_expr, _value, _from, _to]) {
      c.dispose();
    }
    super.dispose();
  }

  String _calc() {
    if (_expr.text.trim().isEmpty) return '';
    try {
      return '= ${Calculator.format(Calculator.evaluate(_expr.text))}';
    } on CalculatorException catch (e) {
      return e.message;
    }
  }

  String _convert() {
    final v = double.tryParse(_value.text.replaceAll(',', ''));
    if (v == null) return 'Enter a number.';
    try {
      final (out, f, t) = UnitConverter.convert(v, _from.text, _to.text);
      return '${Calculator.format(v)} $f = ${Calculator.format(out)} $t';
    } on ConversionException catch (e) {
      return e.message;
    }
  }

  InputDecoration _dec(String label) => InputDecoration(
        labelText: label,
        isDense: true,
        border: const OutlineInputBorder(),
      );

  @override
  Widget build(BuildContext context) => _page([
        const SectionLabel('Calculator'),
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _expr,
                decoration: _dec('Expression, e.g. (1500 * 25) / 3'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              Text(_calc(), style: const TextStyle(fontSize: 18, color: RaphaelColors.cyan)),
            ],
          ),
        ),
        const SectionLabel('Unit converter'),
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(child: TextField(controller: _value, decoration: _dec('Value'), onChanged: (_) => setState(() {}))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: _from, decoration: _dec('From'), onChanged: (_) => setState(() {}))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: _to, decoration: _dec('To'), onChanged: (_) => setState(() {}))),
              ]),
              const SizedBox(height: 10),
              Text(_convert(), style: const TextStyle(fontSize: 16, color: RaphaelColors.cyan)),
              const SizedBox(height: 6),
              const Text(
                'Length, weight, volume, area, speed, time, data and temperature.',
                style: TextStyle(fontSize: 11, color: RaphaelColors.textMuted),
              ),
            ],
          ),
        ),
      ]);
}

// -------------------------------------------------------------- documents

class _DocumentsTab extends StatefulWidget {
  const _DocumentsTab(this.tools);
  final ToolsServices tools;
  @override
  State<_DocumentsTab> createState() => _DocumentsTabState();
}

class _DocumentsTabState extends State<_DocumentsTab> {
  String? _summary;
  bool _busy = false;

  Future<void> _open() async {
    try {
      final doc = await widget.tools.context.pickDocument();
      if (doc == null) return;
      setState(() {
        widget.tools.context.document = doc;
        _summary = null;
      });
    } on ToolFailure catch (e) {
      if (mounted) _toast(context, e.message);
    }
  }

  Future<void> _summarize() async {
    final doc = widget.tools.context.document;
    if (doc == null) return;
    setState(() => _busy = true);
    try {
      final s = await widget.tools.context.summarize(doc.text);
      if (mounted) setState(() => _summary = s);
    } catch (e) {
      if (mounted) _toast(context, 'Summarizing needs a loaded model. ($e)');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.tools.context.document;
    return _page([
      Row(
        children: [
          const Expanded(
            child: Text(
              'RAPHAEL can read only files you choose. Supported: .txt, .md, '
              '.csv, .json, .html, .docx and source code. PDF is not supported yet.',
              style: TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.tonalIcon(
            onPressed: _open,
            icon: const Icon(Icons.file_open_outlined, size: 18),
            label: const Text('Open'),
          ),
        ],
      ),
      const SizedBox(height: 12),
      if (doc == null)
        _hint('No document open.')
      else ...[
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.description_outlined, color: RaphaelColors.cyan),
                  const SizedBox(width: 8),
                  Expanded(child: Text(doc.name)),
                  Text('${doc.wordCount} words',
                      style: const TextStyle(fontSize: 12, color: RaphaelColors.textMuted)),
                  IconButton(
                    tooltip: 'Close document',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => setState(() {
                      widget.tools.context.document = null;
                      _summary = null;
                    }),
                  ),
                ],
              ),
              const Text(
                'While a document is open, you can ask RAPHAEL questions about it in chat.',
                style: TextStyle(fontSize: 11, color: RaphaelColors.textMuted),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: _busy ? null : _summarize,
                  icon: const Icon(Icons.short_text_rounded, size: 18),
                  label: Text(_busy ? 'Summarizing…' : 'Summarize'),
                ),
              ),
              if (_summary != null) ...[
                const SizedBox(height: 10),
                SelectableText(_summary!),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        GlassPanel(
          child: SelectableText(
            doc.text.length > 20000 ? '${doc.text.substring(0, 20000)}\n…' : doc.text,
            style: const TextStyle(fontSize: 13, height: 1.5),
          ),
        ),
      ],
    ]);
  }
}

// ----------------------------------------------------------------- dialog

class _TwoFieldDialog extends StatefulWidget {
  const _TwoFieldDialog({
    required this.title,
    required this.first,
    required this.firstLabel,
    required this.second,
    required this.secondLabel,
    this.previewWhen = false,
  });

  final String title, first, firstLabel, second, secondLabel;

  /// Show how the second field will be understood as a date/time.
  final bool previewWhen;

  @override
  State<_TwoFieldDialog> createState() => _TwoFieldDialogState();
}

class _TwoFieldDialogState extends State<_TwoFieldDialog> {
  late final _a = TextEditingController(text: widget.first);
  late final _b = TextEditingController(text: widget.second);

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final when = widget.previewWhen && _b.text.trim().isNotEmpty
        ? WhenParser.parse(_b.text, DateTime.now())
        : null;
    return AlertDialog(
      backgroundColor: RaphaelColors.surface,
      title: Text(widget.title),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _a,
              autofocus: true,
              decoration: InputDecoration(labelText: widget.firstLabel),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _b,
              minLines: widget.previewWhen ? 1 : 3,
              maxLines: widget.previewWhen ? 1 : 8,
              decoration: InputDecoration(labelText: widget.secondLabel),
              onChanged: (_) => setState(() {}),
            ),
            if (widget.previewWhen && _b.text.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  when == null ? 'Not understood yet' : '→ ${formatWhen(when)}',
                  style: TextStyle(
                    fontSize: 12,
                    color: when == null ? Colors.amber : RaphaelColors.cyan,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ListenableBuilder(
          listenable: _a,
          builder: (_, _) => FilledButton(
            onPressed: _a.text.trim().isEmpty
                ? null
                : () => Navigator.pop(context, (_a.text.trim(), _b.text.trim())),
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }
}
