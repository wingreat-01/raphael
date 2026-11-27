import 'package:flutter/material.dart';

import '../../../app/theme.dart';

/// Bottom composer: text field, microphone and send buttons.
class ChatInputBar extends StatefulWidget {
  const ChatInputBar({
    super.key,
    required this.onSend,
    required this.onMic,
    required this.onStop,
    this.busy = false,
    this.enabled = true,
  });

  final ValueChanged<String> onSend;
  final VoidCallback onMic;

  /// Stops the reply being generated.
  final VoidCallback onStop;

  /// A reply is being generated: the send button becomes a stop button.
  final bool busy;

  /// False when no model is ready.
  final bool enabled;

  @override
  State<ChatInputBar> createState() => _ChatInputBarState();
}

class _ChatInputBarState extends State<ChatInputBar> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_refresh);
    _focus.addListener(_refresh);
  }

  void _refresh() => setState(() {});

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool get _canSend =>
      widget.enabled && !widget.busy && _controller.text.trim().isNotEmpty;

  void _submit() {
    if (!_canSend) return;
    widget.onSend(_controller.text);
    _controller.clear();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
      decoration: BoxDecoration(
        color: RaphaelColors.surface.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: _focus.hasFocus
              ? RaphaelColors.cyan.withValues(alpha: 0.5)
              : RaphaelColors.stroke,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          IconButton(
            tooltip: 'Voice mode',
            onPressed: widget.onMic,
            icon: const Icon(Icons.mic_none_rounded),
            color: RaphaelColors.cyan,
          ),
          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focus,
              minLines: 1,
              maxLines: 5,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                hintText: widget.enabled
                    ? 'Message RAPHAEL…'
                    : 'Add an API key to start chatting',
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(4),
            child: widget.busy ? _stopButton() : _sendButton(),
          ),
        ],
      ),
    );
  }

  Widget _sendButton() => AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: _canSend ? RaphaelColors.cyan : RaphaelColors.surfaceHigh,
          boxShadow: _canSend
              ? [
                  BoxShadow(
                    color: RaphaelColors.cyan.withValues(alpha: 0.5),
                    blurRadius: 14,
                  ),
                ]
              : null,
        ),
        child: IconButton(
          tooltip: 'Send',
          onPressed: _canSend ? _submit : null,
          icon: const Icon(Icons.arrow_upward_rounded),
          color: RaphaelColors.void_,
          disabledColor: RaphaelColors.textMuted,
        ),
      );

  Widget _stopButton() => DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: RaphaelColors.cyan.withValues(alpha: 0.6)),
        ),
        child: IconButton(
          tooltip: 'Stop',
          onPressed: widget.onStop,
          icon: const Icon(Icons.stop_rounded),
          color: RaphaelColors.cyan,
        ),
      );
}
