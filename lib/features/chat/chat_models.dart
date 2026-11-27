enum ChatRole { user, assistant }

/// How an assistant reply ended.
enum MessageStatus { complete, stopped, error }

class ChatMessage {
  ChatMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.createdAt,
    this.status = MessageStatus.complete,
    this.modelName,
    this.generationMs,
    this.tool,
  });

  final String id;
  final ChatRole role;
  String text;
  final DateTime createdAt;
  MessageStatus status;

  /// Model that produced an assistant reply.
  String? modelName;

  /// Wall-clock time the reply took.
  int? generationMs;

  /// Tool used for this reply, if any.
  ToolCallRecord? tool;
}

class Conversation {
  Conversation({
    required this.id,
    required this.createdAt,
    DateTime? updatedAt,
    this.title = 'New conversation',
    this.persisted = false,
  }) : updatedAt = updatedAt ?? createdAt;

  final String id;
  final DateTime createdAt;
  DateTime updatedAt;
  String title;

  /// False until the first message is saved (empty chats are not stored).
  bool persisted;

  /// Loaded on demand when the conversation is opened.
  final List<ChatMessage> messages = [];
  bool messagesLoaded = false;
}

/// A conversation matching a search, with an optional matching excerpt.
class ConversationSearchHit {
  const ConversationSearchHit(this.conversation, this.snippet);
  final Conversation conversation;
  final String? snippet;
}

enum ToolCallStatus {
  /// Waiting for the user to confirm (actions that change something).
  pending,
  done,
  failed,
  cancelled,
}

/// A tool RAPHAEL used (or proposes to use) for a message.
class ToolCallRecord {
  ToolCallRecord({
    required this.tool,
    required this.args,
    required this.status,
    required this.title,
    this.detail,
    this.result,
  });

  /// Tool name, e.g. `create_reminder`.
  final String tool;

  /// Validated, normalized arguments (dates as ISO-8601).
  final Map<String, String> args;
  ToolCallStatus status;

  /// Short card heading, e.g. "Reminder".
  final String title;

  /// What will happen / what was asked, e.g. "Check inventory · Tue 9:00 AM".
  final String? detail;

  /// Real outcome from the tool (or the error), shown on the card.
  String? result;

  Map<String, Object?> toJson() => {
        'tool': tool,
        'args': args,
        'status': status.name,
        'title': title,
        'detail': detail,
        'result': result,
      };

  static ToolCallRecord? fromJson(Map<String, Object?>? j) {
    if (j == null) return null;
    return ToolCallRecord(
      tool: j['tool']! as String,
      args: (j['args']! as Map).cast<String, String>(),
      status: ToolCallStatus.values.asNameMap()[j['status']] ?? ToolCallStatus.failed,
      title: j['title']! as String,
      detail: j['detail'] as String?,
      result: j['result'] as String?,
    );
  }
}
