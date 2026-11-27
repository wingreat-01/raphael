import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/services.dart';
import '../../app/theme.dart';
import '../../core/time_format.dart';
import '../../core/ui.dart';
import '../ai/ai_settings.dart';
import 'memory_models.dart';
import 'memory_service.dart';

/// View, search, add, edit and delete RAPHAEL's local memories.
class MemoryScreen extends StatefulWidget {
  const MemoryScreen({super.key});

  @override
  State<MemoryScreen> createState() => _MemoryScreenState();
}

class _MemoryScreenState extends State<MemoryScreen> {
  late final AppServices _services = AppServices.of(context);
  MemoryService get _memory => _services.memory;
  AiSettingsController get _settings => _services.settings;

  final _search = TextEditingController();
  Timer? _debounce;
  List<MemoryItem>? _results;
  MemoryKind? _filter;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String q) {
    _debounce?.cancel();
    if (q.trim().isEmpty) {
      setState(() => _results = null);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      final r = await _memory.search(q);
      if (mounted) setState(() => _results = r);
    });
  }

  Future<void> _edit([MemoryItem? item]) async {
    final result = await showDialog<(MemoryKind, String)>(
      context: context,
      builder: (_) => _MemoryDialog(item: item),
    );
    if (result == null) return;
    final (kind, text) = result;
    if (item == null) {
      final (outcome, _) = await _memory.add(kind: kind, content: text);
      if (mounted && outcome != SaveOutcome.added) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(outcome == SaveOutcome.duplicate
              ? 'RAPHAEL already remembers this.'
              : 'Updated a similar existing memory.'),
        ));
      }
    } else {
      await _memory.edit(item, content: text, kind: kind);
    }
    if (_results != null) _onSearch(_search.text);
  }

  Future<void> _clearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: RaphaelColors.surface,
        title: const Text('Clear all memory?'),
        content: const Text(
          'Every memory RAPHAEL has about you will be permanently deleted from '
          'this device. Conversations are not affected.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: RaphaelColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
    if (ok ?? false) {
      await _memory.clearAll();
      setState(() => _results = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_memory, _settings]),
      builder: (context, _) {
        final s = _settings.value;
        final base = _results ?? _memory.items;
        final items = _filter == null ? base : base.where((m) => m.kind == _filter).toList();
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  sliver: SliverList.list(children: [
                    _header(),
                    const SizedBox(height: 12),
                    _togglesCard(s),
                    const SizedBox(height: 12),
                    _searchField(),
                    const SizedBox(height: 8),
                    _filters(),
                    const SizedBox(height: 8),
                  ]),
                ),
                if (items.isEmpty)
                  SliverToBoxAdapter(child: _empty())
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                    sliver: SliverList.builder(
                      itemCount: items.length,
                      itemBuilder: (_, i) => _tile(items[i]),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _header() => Row(
        children: [
          Expanded(
            child: Text(
              '${_memory.items.length} memories · stored only on this device',
              style: const TextStyle(color: RaphaelColors.textMuted, fontSize: 12),
            ),
          ),
          FilledButton.tonalIcon(
            onPressed: () => _edit(),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Add'),
          ),
          PopupMenuButton<String>(
            tooltip: 'More',
            color: RaphaelColors.surfaceHigh,
            onSelected: (_) => _clearAll(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'clear',
                enabled: _memory.items.isNotEmpty,
                child: const Text('Clear all memory'),
              ),
            ],
          ),
        ],
      );

  Widget _togglesCard(AiSettings s) => GlassPanel(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          children: [
            SwitchListTile(
              secondary: const Icon(Icons.psychology_alt_outlined, color: RaphaelColors.cyan),
              title: const Text('Use memories in replies'),
              subtitle: const Text('RAPHAEL recalls relevant notes when answering'),
              value: s.memoryEnabled,
              onChanged: (v) => _settings.update(s.copyWith(memoryEnabled: v)),
            ),
            const Divider(indent: 56),
            SwitchListTile(
              secondary: const Icon(Icons.auto_awesome_outlined, color: RaphaelColors.cyan),
              title: const Text('Learn automatically'),
              subtitle: const Text(
                'Saves facts, preferences and projects you mention, and '
                'summarizes longer conversations',
              ),
              value: s.autoMemory,
              onChanged: (v) => _settings.update(s.copyWith(autoMemory: v)),
            ),
          ],
        ),
      );

  Widget _searchField() => TextField(
        controller: _search,
        onChanged: _onSearch,
        decoration: InputDecoration(
          isDense: true,
          hintText: 'Search memories',
          prefixIcon: const Icon(Icons.search_rounded, size: 20),
          suffixIcon: _results != null
              ? IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () {
                    _search.clear();
                    _onSearch('');
                  },
                )
              : null,
          filled: true,
          fillColor: RaphaelColors.surface,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: RaphaelColors.stroke),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: RaphaelColors.stroke),
          ),
        ),
      );

  Widget _filters() => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final k in [null, ...MemoryKind.values])
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(k?.label ?? 'All', style: const TextStyle(fontSize: 12)),
                  selected: _filter == k,
                  showCheckmark: false,
                  selectedColor: RaphaelColors.cyan.withValues(alpha: 0.25),
                  backgroundColor: RaphaelColors.surface,
                  side: const BorderSide(color: RaphaelColors.stroke),
                  onSelected: (_) => setState(() => _filter = k),
                ),
              ),
          ],
        ),
      );

  Widget _empty() => Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          _results != null
              ? 'No matching memories.'
              : 'Nothing remembered yet. Tell RAPHAEL about yourself, or add a memory.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: RaphaelColors.textMuted),
        ),
      );

  Widget _tile(MemoryItem m) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: GlassPanel(
          padding: EdgeInsets.zero,
          child: ListTile(
            leading: Icon(m.kind.icon, color: RaphaelColors.cyan),
            title: Text(m.content),
            subtitle: Text(
              [
                m.kind.label,
                if (m.source == MemorySource.auto) 'Learned' else 'Added by you',
                formatListDate(m.updatedAt),
                if (m.useCount > 0) 'used ${m.useCount}×',
              ].join('  ·  '),
              style: const TextStyle(fontSize: 11, color: RaphaelColors.textMuted),
            ),
            onTap: () => _edit(m),
            trailing: IconButton(
              tooltip: 'Delete memory',
              icon: const Icon(Icons.delete_outline_rounded),
              color: RaphaelColors.textMuted,
              onPressed: () => _memory.delete(m.id),
            ),
          ),
        ),
      );
}

class _MemoryDialog extends StatefulWidget {
  const _MemoryDialog({this.item});
  final MemoryItem? item;

  @override
  State<_MemoryDialog> createState() => _MemoryDialogState();
}

class _MemoryDialogState extends State<_MemoryDialog> {
  late final _text = TextEditingController(text: widget.item?.content ?? '');
  late MemoryKind _kind = widget.item?.kind ?? MemoryKind.personal;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: RaphaelColors.surface,
      title: Text(widget.item == null ? 'Add memory' : 'Edit memory'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<MemoryKind>(
              initialValue: _kind,
              dropdownColor: RaphaelColors.surfaceHigh,
              decoration: const InputDecoration(labelText: 'Type'),
              items: [
                for (final k in MemoryKind.values)
                  DropdownMenuItem(value: k, child: Text(k.label)),
              ],
              onChanged: (k) => setState(() => _kind = k ?? _kind),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _text,
              autofocus: true,
              minLines: 2,
              maxLines: 5,
              maxLength: 300,
              decoration: const InputDecoration(
                hintText: 'e.g. The user prefers concise answers.',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ListenableBuilder(
          listenable: _text,
          builder: (_, _) => FilledButton(
            onPressed: _text.text.trim().length < 3
                ? null
                : () => Navigator.pop(context, (_kind, _text.text.trim())),
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }
}
