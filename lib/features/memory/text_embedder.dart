import 'dart:typed_data';

/// Turns text into vectors for semantic memory search.
abstract interface class TextEmbedder {
  /// Identifies vectors so they are recomputed if the model changes.
  String get modelId;

  /// True when vectors can be produced right now.
  bool get isReady;

  /// Loads the model if installed. Returns false when unavailable.
  Future<bool> ensureReady();

  Future<Float32List> embedQuery(String text);
  Future<List<Float32List>> embedDocuments(List<String> texts);

  Future<void> dispose();
}
