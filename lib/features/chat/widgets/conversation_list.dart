import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/time_format.dart';
import '../chat_controller.dart';
import '../chat_models.dart';

/// Conversation history (drawer on mobile, sidebar on desktop) with search,
/// rename and delete. Everything is stored locally.
class ConversationList extends StatefulWidget {
  const ConversationList({super.key, this.onSelected});

  /// Called after a selection, e.g. to close the drawer.
  final VoidCallback? onSelected;

  @override
  State<ConversationList> createState() => _ConversationListState();
}

class _ConversationListState extends State<ConversationList> {
  final _search = TextEditingController();
  Timer? _debounce;
  List<ConversationSearchHit>? _results;
  int _searchSeq = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearchChanged(String q) {
    _debounce?.cancel();
    if (q.trim().isEmpty) {
      setState(() => _results = null);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      final seq = ++_searchSeq;
      final hits = await ChatScope.read(context).search(q);
      if (mounted && seq == _searchSeq) setState(() => _results = hits);
    });
  }

  void _clearSearch() {
    _search.clear();
    _onSearchChanged('');
  }

  Future<void> _rename(Conversation c) async {
    final chat = ChatScope.read(context);
    final title = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initial: c.title),
    );
    if (title != null) await chat.rename(c.id, title);
  }

  Future<void> _delete(Conversation c) async {
    final chat = ChatScope.read(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: RaphaelColors.surface,
        title: const Text('Delete conversation?'),
        content: Text('"${c.title}" will be permanently removed from this device.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: RaphaelColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok ?? false) {
      await chat.delete(c.id);
      if (_results != null) _onSearchChanged(_search.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chat = ChatScope.of(context);
    final results = _results;
    final searching = results != null;
    final items = searching
        ? results
        : [
            for (final c in chat.conversations)
              if (c.persisted || c == chat.active) ConversationSearchHit(c, null),
          ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            'CONVERSATIONS',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: RaphaelColors.cyan,
                  letterSpacing: 3,
                ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: OutlinedButton.icon(
            onPressed: () {
              chat.newConversation();
              _clearSearch();
              widget.onSelected?.call();
            },
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('New conversation'),
            style: OutlinedButton.styleFrom(
              foregroundColor: RaphaelColors.cyan,
              side: const BorderSide(color: RaphaelColors.stroke),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            controller: _search,
            onChanged: _onSearchChanged,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search conversations',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: searching
                  ? IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: _clearSearch,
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
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    searching ? 'No matches.' : 'No saved conversations yet.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: RaphaelColors.textMuted),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  itemCount: items.length,
                  itemBuilder: (context, i) => _tile(chat, items[i]),
                ),
        ),
        const Padding(
          padding: EdgeInsets.all(12),
          child: Text(
            'Saved locally on this device.',
            style: TextStyle(fontSize: 11, color: RaphaelColors.textMuted),
          ),
        ),
      ],
    );
  }

  Widget _tile(ChatController chat, ConversationSearchHit hit) {
    final c = hit.conversation;
    final selected = c.id == chat.active.id;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: ListTile(
        dense: true,
        selected: selected,
        selectedTileColor: RaphaelColors.cyan.withValues(alpha: 0.1),
        selectedColor: RaphaelColors.cyan,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        leading: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
        title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          hit.snippet ?? formatListDate(c.updatedAt),
          maxLines: hit.snippet == null ? 1 : 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11, color: RaphaelColors.textMuted),
        ),
        trailing: c.persisted
            ? PopupMenuButton<String>(
                tooltip: 'Conversation options',
                icon: const Icon(Icons.more_vert_rounded, size: 18),
                color: RaphaelColors.surfaceHigh,
                onSelected: (v) => v == 'rename' ? _rename(c) : _delete(c),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('Rename')),
                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              )
            : null,
        onTap: () async {
          await chat.openSearchHit(c);
          widget.onSelected?.call();
        },
      ),
    );
  }
}

/// Owns its controller so it outlives the dialog's closing animation.
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initial});
  final String initial;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _ctrl = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: RaphaelColors.surface,
      title: const Text('Rename conversation'),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        maxLength: 80,
        decoration: const InputDecoration(
          border: UnderlineInputBorder(),
          hintText: 'Title',
        ),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _ctrl.text),
          child: const Text('Rename'),
        ),
      ],
    );
  }
}
