import 'dart:async';

import 'package:flutter/foundation.dart';

import '../chat/chat_models.dart';
import 'memory_extractor.dart';
import 'memory_models.dart';
import 'memory_repository.dart';
import 'memory_text.dart';
import 'text_embedder.dart';

/// Produces memory candidates and summaries (the LLM, or a fake in tests).
abstract interface class MemoryLearner {
  Future<List<MemoryCandidate>?> extract(String userMessage);
  Future<String?> summarize(String transcript);
}

/// The real learner: the local chat model via [MemoryExtractor].
class LlmMemoryLearner implements MemoryLearner {
  LlmMemoryLearner(this._x);
  final MemoryExtractor _x;
  @override
  Future<List<MemoryCandidate>?> extract(String m) => _x.extract(m);
  @override
  Future<String?> summarize(String t) => _x.summarize(t);
}

/// What the assistant should know for the current message.
class MemoryContext {
  const MemoryContext(this.instructions, this.notes);
  final List<MemoryItem> instructions;
  final List<MemoryItem> notes;
  bool get isEmpty => instructions.isEmpty && notes.isEmpty;
}

/// Result of saving: new, merged into an existing memory, or a duplicate.
enum SaveOutcome { added, updated, duplicate }

/// Local long-term memory: storage, de-duplication, retrieval and learning.
/// Nothing here leaves the device.
class MemoryService extends ChangeNotifier {
  MemoryService({
    required MemoryRepository repository,
    required this._learner,
    this._embedder,
    required this._autoLearn,
  }) : _repo = repository;

  /// Convenience constructor wiring the real LLM extractor.
  factory MemoryService.withExtractor({
    required MemoryRepository repository,
    required MemoryExtractor extractor,
    TextEmbedder? embedder,
    required bool Function() autoLearn,
  }) =>
      MemoryService(
        repository: repository,
        learner: LlmMemoryLearner(extractor),
        embedder: embedder,
        autoLearn: autoLearn,
      );

  final MemoryRepository _repo;
  final MemoryLearner _learner;
  final TextEmbedder? _embedder;
  /// Whether automatic learning is enabled (read from settings).
  final bool Function() _autoLearn;

  final List<MemoryItem> _items = [];
  final _learned = StreamController<MemoryItem>.broadcast();
  bool _loaded = false;
  bool _disposed = false;
  int _seq = 0;

  /// Size budget for memory text injected into the prompt (~220 tokens).
  static const promptBudgetChars = 900;

  List<MemoryItem> get items => List.unmodifiable(_items);
  bool get isLoaded => _loaded;

  /// Memories saved automatically, for the "Remembered … Undo" notice.
  Stream<MemoryItem> get learned => _learned.stream;

  bool get semanticSearchReady => _embedder?.isReady ?? false;

  String _id() => 'mem-${DateTime.now().microsecondsSinceEpoch}-${_seq++}';

  Future<void> load() async {
    _items
      ..clear()
      ..addAll(await _repo.all());
    _loaded = true;
    _notify();
    unawaited(reindex());
  }

  /// Embeds memories that have no vector (or one from another model).
  Future<void> reindex() async {
    final e = _embedder;
    if (e == null || !await e.ensureReady()) return;
    final stale = _items.where((m) => m.embedding == null || m.embeddingModel != e.modelId).toList();
    if (stale.isEmpty) return;
    try {
      final vecs = await e.embedDocuments([for (final m in stale) m.content]);
      for (var i = 0; i < stale.length; i++) {
        stale[i]
          ..embedding = vecs[i]
          ..embeddingModel = e.modelId;
        await _repo.save(stale[i]);
      }
    } catch (_) {
      // Keyword search keeps working without vectors.
    }
    _notify();
  }

  Future<Float32List?> _embedDoc(String text) async {
    final e = _embedder;
    if (e == null || !await e.ensureReady()) return null;
    try {
      return (await e.embedDocuments([text])).single;
    } catch (_) {
      return null;
    }
  }

  // ------------------------------------------------------------ editing

  /// Saves a memory unless it duplicates an existing one. A near-duplicate
  /// of the same kind replaces the older wording (newer information wins).
  Future<(SaveOutcome, MemoryItem)> add({
    required MemoryKind kind,
    required String content,
    MemorySource source = MemorySource.manual,
    String? conversationId,
  }) async {
    final text = content.trim();
    final vec = await _embedDoc(text);
    final now = DateTime.now();

    final match = _closest(text, vec, exclude: null);
    if (match != null) {
      final (existing, sim, semantic) = match;
      final dupAt = semantic ? 0.93 : 0.8;
      final mergeAt = semantic ? 0.85 : 0.6;
      if (normalizeMemory(existing.content) == normalizeMemory(text) || sim >= dupAt) {
        existing.updatedAt = now;
        await _repo.save(existing);
        _sort();
        _notify();
        return (SaveOutcome.duplicate, existing);
      }
      if (sim >= mergeAt && existing.kind == kind) {
        existing
          ..content = text
          ..updatedAt = now
          ..embedding = vec
          ..embeddingModel = vec == null ? null : _embedder?.modelId;
        await _repo.save(existing);
        _sort();
        _notify();
        return (SaveOutcome.updated, existing);
      }
    }

    final item = MemoryItem(
      id: _id(),
      kind: kind,
      content: text,
      source: source,
      createdAt: now,
      conversationId: conversationId,
      embedding: vec,
      embeddingModel: vec == null ? null : _embedder?.modelId,
    );
    _items.insert(0, item);
    await _repo.save(item);
    _notify();
    return (SaveOutcome.added, item);
  }

  Future<void> edit(MemoryItem item, {required String content, required MemoryKind kind}) async {
    item
      ..content = content.trim()
      ..kind = kind
      ..updatedAt = DateTime.now();
    final vec = await _embedDoc(item.content);
    item
      ..embedding = vec
      ..embeddingModel = vec == null ? null : _embedder?.modelId;
    await _repo.save(item);
    _sort();
    _notify();
  }

  Future<void> delete(String id) async {
    _items.removeWhere((m) => m.id == id);
    _notify();
    await _repo.delete(id);
  }

  Future<void> clearAll() async {
    _items.clear();
    _notify();
    await _repo.clear();
  }

  // ------------------------------------------------------------ retrieval

  /// Closest existing memory: (item, similarity, isSemantic).
  (MemoryItem, double, bool)? _closest(String text, Float32List? vec, {String? exclude}) {
    (MemoryItem, double, bool)? best;
    for (final m in _items) {
      if (m.id == exclude || m.kind == MemoryKind.summary) continue;
      final semantic = vec != null && m.embedding != null &&
          m.embeddingModel == _embedder?.modelId;
      final sim = semantic ? cosine(vec, m.embedding!) : jaccard(text, m.content);
      if (best == null || sim > best.$2) best = (m, sim, semantic);
    }
    return best;
  }

  /// Ranks memories for [query] (keyword + semantic when available).
  Future<List<(MemoryItem, double, bool)>> _rank(String query) async {
    final qk = keywords(query);
    Float32List? qv;
    final e = _embedder;
    if (e != null && await e.ensureReady()) {
      try {
        qv = await e.embedQuery(query);
      } catch (_) {}
    }
    final out = <(MemoryItem, double, bool)>[];
    for (final m in _items) {
      final lex = keywordScore(qk, m.content);
      final sem = qv != null && m.embedding != null && m.embeddingModel == e?.modelId
          ? cosine(qv, m.embedding!)
          : null;
      final score = sem == null ? lex : 0.75 * sem + 0.25 * lex;
      final relevant = sem == null ? lex >= 0.34 : (sem >= 0.55 || lex >= 0.5);
      out.add((m, score, relevant));
    }
    out.sort((a, b) => b.$2.compareTo(a.$2));
    return out;
  }

  /// Memory search for the Memory screen.
  Future<List<MemoryItem>> search(String query) async {
    if (query.trim().isEmpty) return items;
    final ranked = await _rank(query);
    final q = query.toLowerCase();
    return [
      for (final (m, _, relevant) in ranked)
        if (relevant || m.content.toLowerCase().contains(q)) m,
    ];
  }

  /// Memories to give the assistant for [userMessage]:
  /// - all standing instructions;
  /// - personal facts and preferences, best matches first, within budget;
  /// - projects, references and summaries only when relevant.
  Future<MemoryContext> contextFor(String userMessage) async {
    if (_items.isEmpty) return const MemoryContext([], []);
    final instructions = _items.where((m) => m.kind == MemoryKind.instruction).take(8).toList();
    var budget = promptBudgetChars - instructions.fold<int>(0, (a, m) => a + m.content.length);

    final notes = <MemoryItem>[];
    final ranked = await _rank(userMessage);
    var summaries = 0;
    for (final (m, _, relevant) in ranked) {
      if (m.kind == MemoryKind.instruction) continue;
      final profile = m.kind == MemoryKind.personal || m.kind == MemoryKind.preference;
      if (!relevant && !profile) continue;
      if (m.kind == MemoryKind.summary && ++summaries > 2) continue;
      if (m.content.length > budget) continue;
      budget -= m.content.length;
      notes.add(m);
    }

    final now = DateTime.now();
    for (final m in [...instructions, ...notes]) {
      m
        ..lastUsedAt = now
        ..useCount += 1;
      unawaited(_repo.save(m));
    }
    return MemoryContext(instructions, notes);
  }

  // ------------------------------------------------------------ learning

  /// Called after each completed reply. Runs extraction in the background
  /// only for messages that look like they contain personal information.
  Future<List<MemoryItem>> learnFromTurn(String userMessage, String conversationId) async {
    if (!_autoLearn() || !worthExtracting(userMessage)) return const [];
    final candidates = await _learner.extract(userMessage);
    if (candidates == null || _disposed) return const [];
    final saved = <MemoryItem>[];
    for (final c in candidates) {
      final (outcome, item) = await add(
        kind: c.kind,
        content: c.content,
        source: MemorySource.auto,
        conversationId: conversationId,
      );
      if (outcome != SaveOutcome.duplicate) {
        saved.add(item);
        if (!_learned.isClosed) _learned.add(item);
      }
    }
    return saved;
  }

  /// Stores (or refreshes) a short summary of [c] when it has enough content.
  Future<MemoryItem?> summarizeConversation(Conversation c) async {
    if (!_autoLearn() || c.messages.length < 6) return null;
    final buf = StringBuffer();
    for (final m in c.messages.reversed.take(16).toList().reversed) {
      final who = m.role == ChatRole.user ? 'User' : 'Assistant';
      final t = m.text.length > 400 ? '${m.text.substring(0, 400)}…' : m.text;
      buf.writeln('$who: $t');
    }
    final summary = await _learner.summarize(buf.toString());
    if (summary == null || _disposed) return null;

    final existing = _items.where((m) => m.kind == MemoryKind.summary && m.conversationId == c.id);
    final vec = await _embedDoc(summary);
    final item = existing.isNotEmpty
        ? (existing.first
          ..content = summary
          ..updatedAt = DateTime.now())
        : MemoryItem(
            id: _id(),
            kind: MemoryKind.summary,
            content: summary,
            source: MemorySource.auto,
            createdAt: DateTime.now(),
            conversationId: c.id,
          );
    item
      ..embedding = vec
      ..embeddingModel = vec == null ? null : _embedder?.modelId;
    if (existing.isEmpty) _items.insert(0, item);
    await _repo.save(item);
    _sort();
    _notify();
    return item;
  }

  void _sort() => _items.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _learned.close();
    super.dispose();
  }
}
