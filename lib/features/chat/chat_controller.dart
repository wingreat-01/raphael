import 'dart:async';

import 'package:flutter/widgets.dart';

import '../avatar/avatar_state.dart';
import 'assistant_responder.dart';
import 'chat_models.dart';
import '../tools/core/tool_agent.dart';
import 'data/chat_repository.dart';

/// Conversation state, generation and automatic local saving.
///
/// Every user message and every finished (or stopped) reply is written to
/// the [ChatRepository]. Empty conversations are kept in memory only.
class ChatController extends ChangeNotifier {
  ChatController(this._responder, this._repo) {
    _active = _newConversation();
  }

  final AssistantResponder _responder;
  final ChatRepository _repo;
  final List<Conversation> _conversations = [];
  late Conversation _active;

  StreamSubscription<String>? _reply;
  ChatMessage? _streaming;
  Stopwatch? _replyClock;
  AvatarState _avatarState = AvatarState.idle;
  String? _lastError;
  bool _loadingMessages = false;
  bool _disposed = false;
  int _seq = 0;

  List<Conversation> get conversations => List.unmodifiable(_conversations);
  Conversation get active => _active;
  AvatarState get avatarState => _avatarState;
  bool get isBusy => _reply != null || _planning;
  bool get isLoadingMessages => _loadingMessages;

  /// The assistant message currently being streamed, if any.
  ChatMessage? get streamingMessage => _streaming;

  /// Waiting for the first token of a reply.
  bool get isThinking => isBusy && _streaming == null;

  /// Local tools (Phase 6). Null disables tool use.
  ToolAgent? tools;
  bool _planning = false;
  bool _planCancelled = false;

  /// True when the responder can reply (a model is loaded).
  bool get isReady => _responder.isReady;

  /// True when a message can be sent (model loaded and idle).
  bool get canSend => !isBusy && _responder.isReady;

  /// Last generation or storage error, cleared on the next send.
  String? get lastError => _lastError;

  String _id() => '${DateTime.now().microsecondsSinceEpoch}-${_seq++}';

  /// Called after a reply completes, with the user message it answered
  /// (used for memory learning).
  void Function(Conversation c, ChatMessage user)? onTurnComplete;

  /// Called when the user leaves a saved conversation (used for summaries).
  void Function(Conversation c)? onConversationLeft;

  void _left(Conversation c) {
    if (c.persisted && c.messages.isNotEmpty) onConversationLeft?.call(c);
  }

  Conversation _newConversation() {
    final c = Conversation(id: _id(), createdAt: DateTime.now())
      ..messagesLoaded = true;
    _conversations.insert(0, c);
    return c;
  }

  /// Loads saved conversations and opens the most recent one.
  Future<void> init() async {
    try {
      final saved = await _repo.conversations();
      if (_disposed) return;
      _conversations
        ..removeWhere((c) => c.persisted)
        ..addAll(saved);
      if (saved.isNotEmpty && _active.messages.isEmpty) {
        _conversations.remove(_active);
        await _open(saved.first);
      }
    } catch (e) {
      _lastError = 'Could not read saved conversations: $e';
    }
    _notify();
  }

  Future<void> _open(Conversation c) async {
    _active = c;
    if (!c.messagesLoaded) {
      _loadingMessages = true;
      _notify();
      try {
        c.messages
          ..clear()
          ..addAll(await _repo.messages(c.id));
        c.messagesLoaded = true;
      } catch (e) {
        _lastError = 'Could not load this conversation: $e';
      }
      _loadingMessages = false;
    }
    _setState(AvatarState.idle);
  }

  void newConversation() {
    stop();
    _left(_active);
    final empty = _conversations.where((c) => !c.persisted && c.messages.isEmpty);
    _active = empty.isNotEmpty ? empty.first : _newConversation();
    _setState(AvatarState.idle);
  }

  Future<void> select(String id) async {
    if (id == _active.id) return;
    stop();
    _left(_active);
    _dropUnusedEmpty();
    final c = _conversations.firstWhere((c) => c.id == id);
    await _open(c);
  }

  /// Opens a conversation that came from search results.
  Future<void> openSearchHit(Conversation hit) async {
    final known = _conversations.where((c) => c.id == hit.id);
    if (known.isEmpty) _conversations.add(hit);
    await select(hit.id);
  }

  void _dropUnusedEmpty() {
    _conversations.removeWhere(
        (c) => c != _active && !c.persisted && c.messages.isEmpty);
    if (!_active.persisted && _active.messages.isEmpty) {
      _conversations.remove(_active);
    }
  }

  Future<void> rename(String id, String title) async {
    final t = title.trim();
    if (t.isEmpty) return;
    final c = _conversations.firstWhere((c) => c.id == id);
    c.title = t;
    _notify();
    if (c.persisted) await _guard(() => _repo.saveConversation(c));
  }

  Future<void> delete(String id) async {
    final c = _conversations.firstWhere((c) => c.id == id);
    if (c == _active) stop();
    _conversations.remove(c);
    if (c == _active) {
      final next = _conversations.where((x) => x.persisted);
      if (next.isNotEmpty) {
        await _open(next.first);
      } else {
        _active = _newConversation();
      }
    }
    _notify();
    if (c.persisted) await _guard(() => _repo.deleteConversation(c.id));
  }

  Future<List<ConversationSearchHit>> search(String query) =>
      _repo.search(query);

  /// Manually drive the avatar (voice mode visuals, state preview).
  void setAvatarState(AvatarState s) => _setState(s);

  void send(String raw) {
    final text = raw.trim();
    if (text.isEmpty || !canSend) return;
    final convo = _active;
    final msg = ChatMessage(
      id: _id(),
      role: ChatRole.user,
      text: text,
      createdAt: DateTime.now(),
    );
    convo.messages.add(msg);
    if (convo.messages.length == 1) {
      convo.title = text.length > 40 ? '${text.substring(0, 40)}…' : text;
    }
    _bumpToTop(convo);
    unawaited(_guard(
        () => _repo.saveMessage(convo, msg, convo.messages.length - 1)));
    _generate(convo);
  }

  /// Replaces the last assistant reply with a new one.
  Future<void> regenerate() async {
    final convo = _active;
    if (isBusy || !_responder.isReady || convo.messages.isEmpty) return;
    final last = convo.messages.last;
    if (last.role != ChatRole.assistant) return;
    convo.messages.removeLast();
    _notify();
    await _guard(() => _repo.deleteMessage(last.id));
    _generate(convo);
  }

  /// True when the last message is a reply that can be regenerated.
  bool get canRegenerate =>
      !isBusy &&
      _responder.isReady &&
      _active.messages.isNotEmpty &&
      _active.messages.last.role == ChatRole.assistant;

  void _generate(Conversation convo) {
    _lastError = null;
    _streaming = null;
    _replyClock = Stopwatch()..start();
    // Set state without notifying: listeners must first see isBusy == true.
    _avatarState = AvatarState.thinking;

    final agent = tools;
    final last = convo.messages.isEmpty ? null : convo.messages.last;
    if (agent != null && last != null && last.role == ChatRole.user) {
      _planning = true;
      _planCancelled = false;
      _notify();
      unawaited(_answerWithTools(convo, agent, last.text));
      return;
    }
    _stream(convo);
  }

  /// The newest card still waiting for confirmation (within the last eight
  /// replies) and the user message that asked for it.
  (ChatMessage, String)? _waitingCard(Conversation convo) {
    final msgs = convo.messages;
    var assistants = 0;
    for (var i = msgs.length - 1; i >= 0 && assistants < 8; i--) {
      final m = msgs[i];
      if (m.role != ChatRole.assistant) continue;
      assistants++;
      if (m.tool?.status == ToolCallStatus.pending) {
        for (var j = i - 1; j >= 0; j--) {
          if (msgs[j].role == ChatRole.user) return (m, msgs[j].text);
        }
      }
    }
    return null;
  }

  /// Lets the tool agent handle the message; falls back to a normal reply.
  Future<void> _answerWithTools(Conversation convo, ToolAgent agent, String text) async {
    // A card still waiting gives context: "set it to 1pm" updates it.
    final waiting = _waitingCard(convo);
    ToolOutcome? outcome;
    try {
      outcome = await agent.handle(text, earlier: waiting?.$2);
    } catch (_) {
      outcome = null;
    }
    if (_disposed) return;
    if (_planCancelled) {
      _planCancelled = false;
      return;
    }
    _planning = false;
    if (outcome == null) {
      _stream(convo);
      return;
    }

    final rec = outcome.record;
    // A new card for the same action replaces the waiting one.
    if (waiting != null && waiting.$1.tool!.tool == rec.tool &&
        waiting.$1.tool!.status == ToolCallStatus.pending) {
      waiting.$1.tool!.status = ToolCallStatus.cancelled;
      waiting.$1.text = 'Replaced by your newer request below.';
      _saveAt(convo, waiting.$1);
    }
    final msg = ChatMessage(
      id: _id(),
      role: ChatRole.assistant,
      text: '',
      createdAt: DateTime.now(),
      modelName: _responder.modelName,
      tool: rec,
    );
    convo.messages.add(msg);
    switch (rec.status) {
      case ToolCallStatus.pending:
        msg.text = _confirmPrompt(rec);
      case ToolCallStatus.failed:
        msg.text = rec.result ?? 'That did not work.';
      case ToolCallStatus.done when outcome.explain && _responder.isReady:
        // Ask the model to explain the real result in words.
        _avatarState = AvatarState.speaking;
        _stream(convo, into: msg, toolNote: rec.result, toolGuidance: outcome.guidance);
        return;
      case ToolCallStatus.done || ToolCallStatus.cancelled:
        msg.text = rec.result ?? '';
    }
    msg.generationMs = _replyClock?.elapsedMilliseconds;
    _saveAt(convo, msg);
    _setState(AvatarState.idle);
  }

  static String _confirmPrompt(ToolCallRecord r) => switch (r.tool) {
        'create_reminder' => 'Shall I set this reminder?',
        'add_event' => 'Shall I add this event to your calendar?',
        'add_task' => 'Shall I add this task?',
        _ => 'Shall I go ahead?',
      };

  void _stream(Conversation convo, {ChatMessage? into, String? toolNote, String? toolGuidance}) {
    _streaming = into;
    _reply = _responder
        .respond(List.of(convo.messages), toolNote: toolNote, toolGuidance: toolGuidance)
        .listen(
      (chunk) {
        var reply = _streaming;
        if (reply == null) {
          if (chunk.trim().isEmpty) return; // skip leading whitespace
          reply = _streaming = ChatMessage(
            id: _id(),
            role: ChatRole.assistant,
            text: '',
            createdAt: DateTime.now(),
            modelName: _responder.modelName,
          );
          convo.messages.add(reply);
          chunk = chunk.trimLeft();
        } else if (reply.text.isEmpty) {
          if (chunk.trim().isEmpty) return;
          chunk = chunk.trimLeft();
        }
        _avatarState = AvatarState.speaking;
        reply.text += chunk;
        _notify();
      },
      onError: (Object e) {
        _lastError = e.toString();
        _finishReply(convo, MessageStatus.error);
        _setState(AvatarState.error);
      },
      onDone: () {
        _finishReply(convo, MessageStatus.complete);
        _setState(AvatarState.idle);
      },
      cancelOnError: true,
    );
    _notify();
  }

  /// Runs a tool the user confirmed on its card.
  Future<void> confirmTool(ChatMessage m) async {
    final rec = m.tool, agent = tools;
    if (rec == null || agent == null || rec.status != ToolCallStatus.pending || isBusy) return;
    final convo = _active;
    _planning = true;
    _setState(AvatarState.processing);
    await agent.execute(rec);
    _planning = false;
    m.text = rec.status == ToolCallStatus.done
        ? rec.result ?? 'Done.'
        : 'I could not do that: ${rec.result}';
    _saveAt(convo, m);
    _setState(rec.status == ToolCallStatus.done ? AvatarState.idle : AvatarState.error);
  }

  /// Declines a proposed tool action.
  void cancelTool(ChatMessage m) {
    final rec = m.tool;
    if (rec == null || rec.status != ToolCallStatus.pending) return;
    rec.status = ToolCallStatus.cancelled;
    m.text = 'Cancelled. Nothing was created.';
    _saveAt(_active, m);
    _notify();
  }

  void _saveAt(Conversation convo, ChatMessage m) {
    final position = convo.messages.indexOf(m);
    if (position < 0) return;
    unawaited(_guard(() => _repo.saveMessage(convo, m, position)));
  }

  /// Stops the current reply, keeping (and saving) any text generated.
  void stop() {
    if (_planning) {
      _planCancelled = true;
      _planning = false;
      _responder.cancel();
      _setState(AvatarState.idle);
      return;
    }
    final sub = _reply;
    if (sub == null) return;
    _responder.cancel();
    unawaited(sub.cancel());
    _finishReply(_active, MessageStatus.stopped);
    _setState(AvatarState.idle);
  }

  void _finishReply(Conversation convo, MessageStatus status) {
    _reply = null;
    final reply = _streaming;
    _streaming = null;
    if (reply == null) return;
    reply
      ..text = reply.text.trimRight()
      ..status = status
      ..generationMs = _replyClock?.elapsedMilliseconds;
    if (reply.text.isEmpty) {
      // A tool result stands on its own even if the explanation failed.
      if (reply.tool?.result != null) {
        reply.text = reply.tool!.result!;
      } else {
        convo.messages.remove(reply);
        return;
      }
    }
    final position = convo.messages.indexOf(reply);
    unawaited(_guard(() => _repo.saveMessage(convo, reply, position)));
    if (status == MessageStatus.complete && reply.tool == null && position > 0 &&
        convo.messages[position - 1].role == ChatRole.user) {
      onTurnComplete?.call(convo, convo.messages[position - 1]);
    }
  }

  void _bumpToTop(Conversation c) {
    _conversations
      ..remove(c)
      ..insert(0, c);
  }

  Future<void> _guard(Future<void> Function() op) async {
    try {
      await op();
    } catch (e) {
      _lastError = 'Could not save locally: $e';
      _notify();
    }
  }

  void _setState(AvatarState s) {
    _avatarState = s;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _responder.cancel();
    _reply?.cancel();
    _reply = null;
    super.dispose();
  }
}

/// Provides [ChatController] to the widget tree without extra packages.
class ChatScope extends InheritedNotifier<ChatController> {
  const ChatScope({
    super.key,
    required ChatController controller,
    required super.child,
  }) : super(notifier: controller);

  static ChatController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatScope>()!.notifier!;

  /// Access without subscribing to rebuilds (for callbacks).
  static ChatController read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ChatScope>()!.notifier!;
}
