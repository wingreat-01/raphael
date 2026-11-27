import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../../../app/theme.dart';
import '../../../core/time_format.dart';
import '../../tools/core/web_tools.dart';
import '../../tools/ui/source_chips.dart';
import '../../tools/ui/tool_card.dart';
import '../chat_models.dart';
import '../report.dart';

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    this.streaming = false,
    this.onRegenerate,
    this.onConfirmTool,
    this.onCancelTool,
  });

  final ChatMessage message;

  /// The reply is still being generated.
  final bool streaming;

  /// Shown on the latest reply when it can be regenerated.
  final VoidCallback? onRegenerate;

  /// Confirm / cancel a tool action waiting on the user.
  final VoidCallback? onConfirmTool;
  final VoidCallback? onCancelTool;

  bool get _isUser => message.role == ChatRole.user;

  /// Sources of a finished web search (shown as chips under the answer).
  List<(String, String)> get _sources =>
      message.tool?.tool == 'web_search' && message.tool?.status == ToolCallStatus.done
          ? WebSearchTool.sources(message.tool!.result)
          : const [];

  void _copy(BuildContext context) {
    Clipboard.setData(ClipboardData(text: message.text));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(
        content: Text('Copied to clipboard'),
        duration: Duration(seconds: 2),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final maxW = (width * (_isUser ? 0.78 : 0.9)).clamp(0.0, 720.0);

    return Align(
      alignment: _isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxW),
        child: Column(
          crossAxisAlignment:
              _isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(18),
                  topRight: const Radius.circular(18),
                  bottomLeft: Radius.circular(_isUser ? 18 : 4),
                  bottomRight: Radius.circular(_isUser ? 4 : 18),
                ),
                color: _isUser
                    ? RaphaelColors.electric.withValues(alpha: 0.22)
                    : RaphaelColors.surface.withValues(alpha: 0.82),
                border: Border.all(
                  color: _isUser
                      ? RaphaelColors.electric.withValues(alpha: 0.45)
                      : RaphaelColors.stroke,
                ),
              ),
              child: _isUser
                  ? SelectableText(
                      message.text,
                      style: const TextStyle(height: 1.45, fontSize: 15),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (message.tool != null)
                          ToolCard(
                            record: message.tool!,
                            onConfirm: onConfirmTool,
                            onCancel: onCancelTool,
                          ),
                        if (message.text.isNotEmpty || streaming)
                          _AssistantBody(
                            text: _sources.isEmpty
                                ? message.text
                                : WebSearchTool.withoutSourcesList(message.text),
                            streaming: streaming,
                          ),
                        if (_sources.isNotEmpty && !streaming) SourceChips(sources: _sources),
                      ],
                    ),
            ),
            _Footer(
              message: message,
              onCopy: _isUser || streaming ? null : () => _copy(context),
              onReport: _isUser || streaming || message.text.trim().isEmpty
                  ? null
                  : () => ReplyReports.ask(context, message),
              onRegenerate: onRegenerate,
            ),
          ],
        ),
      ),
    );
  }
}

class _AssistantBody extends StatelessWidget {
  const _AssistantBody({required this.text, required this.streaming});
  final String text;
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const body = TextStyle(
      fontSize: 15,
      height: 1.5,
      color: RaphaelColors.textPrimary,
    );
    const mono = TextStyle(
      fontFamily: 'monospace',
      fontSize: 13.5,
      color: RaphaelColors.ice,
    );
    final sheet = MarkdownStyleSheet.fromTheme(theme).copyWith(
      p: body,
      listBullet: body,
      strong: const TextStyle(fontWeight: FontWeight.w600, color: Colors.white),
      a: const TextStyle(
        color: RaphaelColors.cyan,
        decoration: TextDecoration.underline,
      ),
      h1: body.copyWith(fontSize: 21, fontWeight: FontWeight.w600),
      h2: body.copyWith(fontSize: 18, fontWeight: FontWeight.w600),
      h3: body.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
      code: mono.copyWith(backgroundColor: const Color(0x33000000)),
      codeblockPadding: const EdgeInsets.all(12),
      codeblockDecoration: BoxDecoration(
        color: const Color(0xFF050A14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: RaphaelColors.stroke),
      ),
      blockquoteDecoration: BoxDecoration(
        color: RaphaelColors.surfaceHigh.withValues(alpha: 0.6),
        border: const Border(
          left: BorderSide(color: RaphaelColors.cyan, width: 3),
        ),
      ),
      tableBorder: TableBorder.all(color: RaphaelColors.stroke),
      tableBody: body.copyWith(fontSize: 14),
      horizontalRuleDecoration: const BoxDecoration(
        border: Border(top: BorderSide(color: RaphaelColors.stroke)),
      ),
    );

    return MarkdownBody(
      // A block cursor marks a reply that is still streaming.
      data: streaming ? '$text ▍' : text,
      selectable: !streaming,
      styleSheet: sheet,
      onTapLink: (_, href, _) {
        if (href != null) openLink(context, href);
      },
      // Never fetch remote images: RAPHAEL stays offline.
      imageBuilder: (uri, title, alt) => Text(
        '[image: ${alt ?? uri}]',
        style: const TextStyle(color: RaphaelColors.textMuted),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({required this.message, this.onCopy, this.onRegenerate, this.onReport});

  final ChatMessage message;
  final VoidCallback? onCopy;
  final VoidCallback? onRegenerate;

  /// Flags an AI reply as offensive or harmful.
  final VoidCallback? onReport;

  @override
  Widget build(BuildContext context) {
    const muted = TextStyle(fontSize: 11, color: RaphaelColors.textMuted);
    final isUser = message.role == ChatRole.user;
    final details = [
      formatMessageTime(message.createdAt),
      if (!isUser && message.modelName != null) message.modelName!,
      if (!isUser && message.generationMs != null)
        '${(message.generationMs! / 1000).toStringAsFixed(1)} s',
    ].join('  ·  ');

    return Padding(
      padding: EdgeInsets.only(
        top: 2,
        left: isUser ? 0 : 6,
        right: isUser ? 6 : 0,
        bottom: 4,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(details, style: muted, overflow: TextOverflow.ellipsis),
          ),
          if (message.status == MessageStatus.stopped) ...[
            const SizedBox(width: 8),
            const Text('Stopped',
                style: TextStyle(fontSize: 11, color: Colors.amber)),
          ],
          if (message.status == MessageStatus.error) ...[
            const SizedBox(width: 8),
            const Text('Incomplete',
                style: TextStyle(fontSize: 11, color: RaphaelColors.error)),
          ],
          if (onCopy != null)
            _Action(icon: Icons.copy_rounded, tooltip: 'Copy', onTap: onCopy!),
          if (onRegenerate != null)
            _Action(
              icon: Icons.refresh_rounded,
              tooltip: 'Regenerate',
              onTap: onRegenerate!,
            ),
          if (onReport != null)
            _Action(icon: Icons.outlined_flag_rounded, tooltip: 'Report reply', onTap: onReport!),
        ],
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        icon: Icon(icon, size: 16),
        color: RaphaelColors.textMuted,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        padding: EdgeInsets.zero,
      );
}
