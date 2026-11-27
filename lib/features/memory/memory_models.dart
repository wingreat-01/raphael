import 'dart:typed_data';

import 'package:flutter/material.dart';

/// What a memory is about.
enum MemoryKind {
  preference('Preference', Icons.favorite_border_rounded),
  personal('Personal', Icons.person_outline_rounded),
  project('Project / task', Icons.work_outline_rounded),
  reference('Reference', Icons.bookmark_border_rounded),
  summary('Conversation summary', Icons.forum_outlined),
  instruction('Instruction', Icons.rule_rounded);

  const MemoryKind(this.label, this.icon);
  final String label;
  final IconData icon;

  /// Kinds the automatic extractor may produce.
  static const extractable = [preference, personal, project, reference, instruction];
}

enum MemorySource { manual, auto }

class MemoryItem {
  MemoryItem({
    required this.id,
    required this.kind,
    required this.content,
    required this.source,
    required this.createdAt,
    DateTime? updatedAt,
    this.lastUsedAt,
    this.useCount = 0,
    this.conversationId,
    this.embedding,
    this.embeddingModel,
  }) : updatedAt = updatedAt ?? createdAt;

  final String id;
  MemoryKind kind;
  String content;
  final MemorySource source;
  final DateTime createdAt;
  DateTime updatedAt;
  DateTime? lastUsedAt;
  int useCount;

  /// Conversation a summary (or auto memory) came from.
  final String? conversationId;

  /// L2-normalized sentence embedding, when an embedding model is installed.
  Float32List? embedding;
  String? embeddingModel;

  MemoryItem copy() => MemoryItem(
        id: id,
        kind: kind,
        content: content,
        source: source,
        createdAt: createdAt,
        updatedAt: updatedAt,
        lastUsedAt: lastUsedAt,
        useCount: useCount,
        conversationId: conversationId,
        embedding: embedding,
        embeddingModel: embeddingModel,
      );
}
