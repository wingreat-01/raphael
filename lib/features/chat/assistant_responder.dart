import 'chat_models.dart';

/// Contract for anything that produces assistant replies.
abstract interface class AssistantResponder {
  /// Whether a reply can be produced right now (e.g. a model is loaded).
  bool get isReady;

  /// Name of the model producing replies, stored with each reply.
  String? get modelName;

  /// Streams reply text chunks for the conversation [history], whose last
  /// item is the new user message.
  ///
  /// [toolNote] is the real result of a tool used for that message; the
  /// reply should explain it without changing it. [toolGuidance] says how
  /// (e.g. summarize web results and cite their links).
  Stream<String> respond(List<ChatMessage> history, {String? toolNote, String? toolGuidance});

  /// Stops an in-progress reply.
  void cancel();
}
