import 'dart:convert';

import 'package:drift/drift.dart';

import '../chat_models.dart';
import 'chat_database.dart';

/// Local persistence for conversations and messages.
abstract interface class ChatRepository {
  /// All conversations, most recently updated first (messages not loaded).
  Future<List<Conversation>> conversations();

  Future<List<ChatMessage>> messages(String conversationId);

  /// Inserts or updates a conversation's title/timestamps.
  Future<void> saveConversation(Conversation c);

  /// Inserts or replaces a message at [position] and bumps the
  /// conversation's `updatedAt`.
  Future<void> saveMessage(Conversation c, ChatMessage m, int position);

  Future<void> deleteMessage(String messageId);

  /// Deletes a conversation and all its messages.
  Future<void> deleteConversation(String id);

  /// Case-insensitive search over titles and message text.
  Future<List<ConversationSearchHit>> search(String query);

  Future<void> close();
}

class DriftChatRepository implements ChatRepository {
  DriftChatRepository(this._db);

  final ChatDatabase _db;

  static Conversation _toConversation(ConversationRow r) => Conversation(
        id: r.id,
        title: r.title,
        createdAt: r.createdAt,
        updatedAt: r.updatedAt,
        persisted: true,
      );

  @override
  Future<List<Conversation>> conversations() async {
    final rows = await (_db.select(_db.conversations)
          ..orderBy([(c) => OrderingTerm.desc(c.updatedAt)]))
        .get();
    return rows.map(_toConversation).toList();
  }

  @override
  Future<List<ChatMessage>> messages(String conversationId) async {
    final rows = await (_db.select(_db.messages)
          ..where((m) => m.conversationId.equals(conversationId))
          ..orderBy([(m) => OrderingTerm.asc(m.position)]))
        .get();
    return [
      for (final r in rows)
        ChatMessage(
          id: r.id,
          role: r.role,
          text: r.content,
          createdAt: r.createdAt,
          status: r.status,
          modelName: r.modelName,
          generationMs: r.generationMs,
          tool: r.toolJson == null
              ? null
              : ToolCallRecord.fromJson(
                  (jsonDecode(r.toolJson!) as Map).cast<String, Object?>()),
        ),
    ];
  }

  @override
  Future<void> saveConversation(Conversation c) async {
    await _db.into(_db.conversations).insertOnConflictUpdate(
          ConversationsCompanion.insert(
            id: c.id,
            title: c.title,
            createdAt: c.createdAt,
            updatedAt: c.updatedAt,
          ),
        );
    c.persisted = true;
  }

  @override
  Future<void> saveMessage(Conversation c, ChatMessage m, int position) {
    return _db.transaction(() async {
      if (m.createdAt.isAfter(c.updatedAt)) c.updatedAt = m.createdAt;
      await saveConversation(c);
      await _db.into(_db.messages).insertOnConflictUpdate(
            MessagesCompanion.insert(
              id: m.id,
              conversationId: c.id,
              position: position,
              role: m.role,
              content: m.text,
              createdAt: m.createdAt,
              status: m.status,
              modelName: Value(m.modelName),
              generationMs: Value(m.generationMs),
              toolJson: Value(m.tool == null ? null : jsonEncode(m.tool!.toJson())),
            ),
          );
    });
  }

  @override
  Future<void> deleteMessage(String messageId) =>
      (_db.delete(_db.messages)..where((m) => m.id.equals(messageId))).go();

  @override
  Future<void> deleteConversation(String id) =>
      (_db.delete(_db.conversations)..where((c) => c.id.equals(id))).go();

  @override
  Future<List<ConversationSearchHit>> search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final pattern = '%${q.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_')}%';
    final rows = await _db.customSelect(
      r'''
      SELECT c.*,
        (SELECT m.content FROM messages m
           WHERE m.conversation_id = c.id AND m.content LIKE ?1 ESCAPE '\'
           ORDER BY m.position DESC LIMIT 1) AS snippet
      FROM conversations c
      WHERE c.title LIKE ?1 ESCAPE '\'
         OR EXISTS (SELECT 1 FROM messages m
                    WHERE m.conversation_id = c.id
                      AND m.content LIKE ?1 ESCAPE '\')
      ORDER BY c.updated_at DESC
      LIMIT 50
      ''',
      variables: [Variable.withString(pattern)],
      readsFrom: {_db.conversations, _db.messages},
    ).get();
    return [
      for (final r in rows)
        ConversationSearchHit(
          _toConversation(_db.conversations.map(r.data)),
          _excerpt(r.readNullable<String>('snippet'), q),
        ),
    ];
  }

  /// ~80 characters around the first match.
  static String? _excerpt(String? text, String q) {
    if (text == null) return null;
    final flat = text.replaceAll(RegExp(r'\s+'), ' ');
    final i = flat.toLowerCase().indexOf(q.toLowerCase());
    if (i < 0) return flat.length > 80 ? '${flat.substring(0, 80)}…' : flat;
    final start = (i - 30).clamp(0, flat.length);
    final end = (i + q.length + 50).clamp(0, flat.length);
    return '${start > 0 ? '…' : ''}${flat.substring(start, end)}'
        '${end < flat.length ? '…' : ''}';
  }

  @override
  Future<void> close() => _db.close();
}
