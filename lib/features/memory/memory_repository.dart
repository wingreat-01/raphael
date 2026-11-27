import 'dart:typed_data';

import 'package:drift/drift.dart';

import '../chat/data/chat_database.dart';
import 'memory_models.dart';

/// Local persistence for memories (same SQLite database as chats).
abstract interface class MemoryRepository {
  Future<List<MemoryItem>> all();
  Future<void> save(MemoryItem m);
  Future<void> delete(String id);
  Future<void> clear();
}

class DriftMemoryRepository implements MemoryRepository {
  DriftMemoryRepository(this._db);
  final ChatDatabase _db;

  static Uint8List? _encode(Float32List? v) =>
      v == null ? null : Uint8List.view(Float32List.fromList(v).buffer);

  static Float32List? _decode(Uint8List? b) => b == null || b.isEmpty
      ? null
      : Float32List.view(Uint8List.fromList(b).buffer); // copy: aligned buffer

  @override
  Future<List<MemoryItem>> all() async {
    final rows = await (_db.select(_db.memories)
          ..orderBy([(m) => OrderingTerm.desc(m.updatedAt)]))
        .get();
    return [
      for (final r in rows)
        MemoryItem(
          id: r.id,
          kind: r.kind,
          content: r.content,
          source: r.source,
          createdAt: r.createdAt,
          updatedAt: r.updatedAt,
          lastUsedAt: r.lastUsedAt,
          useCount: r.useCount,
          conversationId: r.conversationId,
          embedding: _decode(r.embedding),
          embeddingModel: r.embeddingModel,
        ),
    ];
  }

  @override
  Future<void> save(MemoryItem m) => _db.into(_db.memories).insertOnConflictUpdate(
        MemoriesCompanion.insert(
          id: m.id,
          kind: m.kind,
          content: m.content,
          source: m.source,
          createdAt: m.createdAt,
          updatedAt: m.updatedAt,
          lastUsedAt: Value(m.lastUsedAt),
          useCount: Value(m.useCount),
          conversationId: Value(m.conversationId),
          embedding: Value(_encode(m.embedding)),
          embeddingModel: Value(m.embeddingModel),
        ),
      );

  @override
  Future<void> delete(String id) =>
      (_db.delete(_db.memories)..where((m) => m.id.equals(id))).go();

  @override
  Future<void> clear() => _db.delete(_db.memories).go();
}
