import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/services.dart';
import '../../app/theme.dart';
import '../../core/ui.dart';
import '../ai/online/ai_service.dart';
import '../avatar/rafael_avatar.dart';
import '../voice/voice_mode_screen.dart';
import 'chat_controller.dart';
import 'chat_models.dart';
import 'widgets/chat_input_bar.dart';
import 'widgets/message_bubble.dart';
import 'widgets/ai_status_banner.dart';
import 'widgets/typing_indicator.dart';

/// Main dashboard: large avatar when idle, compact avatar + messages once
/// a conversation starts. The avatar size animates between the two.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  static const _contentMaxWidth = 820.0;

  /// Within this distance of the end the list keeps following new text.
  static const _followThreshold = 120.0;

  final _scroll = ScrollController();
  StreamSubscription<Object?>? _learnedSub;
  bool _nearBottom = true;
  String? _conversationId;
  int _lastCount = -1;
  int _lastLength = -1;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    // Tell the user (with Undo) whenever a memory is learned automatically.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final memory = AppServices.of(context).memory;
      _learnedSub = memory.learned.listen((m) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Remembered: ${m.content}'),
          duration: const Duration(seconds: 5),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => memory.delete(m.id),
          ),
        ));
      });
    });
  }

  @override
  void dispose() {
    _learnedSub?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final p = _scroll.position;
    final near = p.maxScrollExtent - p.pixels < _followThreshold;
    if (near != _nearBottom) setState(() => _nearBottom = near);
  }

  /// Keeps the newest content visible while the user is at the bottom.
  /// Opening another conversation, or sending, always jumps to the end.
  void _followContent(ChatController chat) {
    final msgs = chat.active.messages;
    final length = msgs.isEmpty ? 0 : msgs.last.text.length;
    final switched = chat.active.id != _conversationId;
    final sent = msgs.isNotEmpty &&
        msgs.length != _lastCount &&
        msgs.last.role == ChatRole.user;
    final changed = msgs.length != _lastCount || length != _lastLength;
    _conversationId = chat.active.id;
    _lastCount = msgs.length;
    _lastLength = length;
    if (!changed && !switched) return;
    if (switched || sent || _nearBottom) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }
  }

  void _jumpToBottom() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      _scroll.position.maxScrollExtent,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  void _openVoice() => Navigator.of(context).push(VoiceModeScreen.route());

  @override
  Widget build(BuildContext context) {
    final ai = AppServices.of(context).ai;
    return ListenableBuilder(
      listenable: ai,
      builder: (context, _) => _build(context, ai),
    );
  }

  Widget _build(BuildContext context, AiService ai) {
    final chat = ChatScope.of(context);
    final messages = chat.active.messages;
    final hasMessages = messages.isNotEmpty || chat.isLoadingMessages;
    _followContent(chat);

    final avatarState = chat.avatarState;

    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              final avatarBox = hasMessages
                  ? 96.0
                  : math.max(140.0, math.min(c.maxHeight - 90, 460.0));
              final hPad = math.max(16.0, (c.maxWidth - _contentMaxWidth) / 2);
              return Column(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 550),
                    curve: Curves.easeOutCubic,
                    height: avatarBox,
                    width: math.min(c.maxWidth * 0.86, avatarBox),
                    margin: EdgeInsets.only(top: hasMessages ? 8 : 0),
                    child: RafaelAvatar(state: avatarState),
                  ),
                  const SizedBox(height: 6),
                  AvatarStatusText(state: avatarState, large: !hasMessages),
                  Expanded(
                    child: !hasMessages
                        ? const SizedBox.shrink()
                        : chat.isLoadingMessages
                            ? const Center(child: CircularProgressIndicator())
                            : Stack(
                                children: [
                                  _messageList(chat, hPad),
                                  if (!_nearBottom)
                                    Positioned(
                                      right: hPad,
                                      bottom: 8,
                                      child: _JumpButton(onTap: _jumpToBottom),
                                    ),
                                ],
                              ),
                  ),
                ],
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _contentMaxWidth),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AiStatusBanner(ai: ai, chatError: chat.lastError),
                  ChatInputBar(
                    enabled: chat.isBusy || chat.isReady,
                    busy: chat.isBusy,
                    onSend: chat.send,
                    onStop: chat.stop,
                    onMic: _openVoice,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _messageList(ChatController chat, double hPad) {
    final messages = chat.active.messages;
    final showTyping = chat.isThinking;
    return ListView.builder(
      controller: _scroll,
      padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 12),
      itemCount: messages.length + (showTyping ? 1 : 0),
      itemBuilder: (_, i) {
        if (i == messages.length) return const TypingIndicator();
        final m = messages[i];
        final isLast = i == messages.length - 1;
        return MessageBubble(
          key: ValueKey(m.id),
          message: m,
          streaming: identical(m, chat.streamingMessage),
          onRegenerate:
              isLast && chat.canRegenerate && m.tool?.status != ToolCallStatus.pending
                  ? () => chat.regenerate()
                  : null,
          onConfirmTool: () => chat.confirmTool(m),
          onCancelTool: () => chat.cancelTool(m),
        );
      },
    );
  }
}

class _JumpButton extends StatelessWidget {
  const _JumpButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: RaphaelColors.surfaceHigh,
      shape: const CircleBorder(side: BorderSide(color: RaphaelColors.stroke)),
      elevation: 4,
      child: IconButton(
        tooltip: 'Scroll to latest',
        onPressed: onTap,
        icon: const Icon(Icons.keyboard_arrow_down_rounded),
        color: RaphaelColors.cyan,
      ),
    );
  }
}
