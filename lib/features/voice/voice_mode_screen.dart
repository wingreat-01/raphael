import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/services.dart';
import '../../app/theme.dart';
import '../../core/ui.dart';
import '../ai/ai_indicator.dart';
import '../avatar/rafael_avatar.dart';
import '../chat/chat_controller.dart';
import 'voice_controller.dart';
import 'voice_setup_screen.dart';

/// Full-screen voice conversation.
///
/// Tap the microphone to talk and tap again to finish, or hold it while
/// speaking (push-to-talk). Recognized text is shown before it is sent;
/// replies are spoken aloud with the avatar following the real audio level.
class VoiceModeScreen extends StatefulWidget {
  const VoiceModeScreen({super.key, this.autoListen = false});

  /// Start listening as soon as the models are ready (floating bubble).
  final bool autoListen;

  static Route<void> route({bool autoListen = false}) => PageRouteBuilder<void>(
        settings: const RouteSettings(name: 'voice'),
        transitionDuration: const Duration(milliseconds: 450),
        reverseTransitionDuration: const Duration(milliseconds: 350),
        pageBuilder: (_, _, _) => VoiceModeScreen(autoListen: autoListen),
        transitionsBuilder: (_, anim, _, child) => FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween(begin: 1.06, end: 1.0).animate(
              CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
            ),
            child: child,
          ),
        ),
      );

  @override
  State<VoiceModeScreen> createState() => _VoiceModeScreenState();
}

class _VoiceModeScreenState extends State<VoiceModeScreen> {
  late final VoiceController _voice = AppServices.of(context).voice;
  bool _holding = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _voice.enter();
      if (widget.autoListen && mounted && _voice.phase == VoicePhase.idle) {
        await _voice.startListening();
      }
    });
  }

  @override
  void dispose() {
    unawaited(_voice.leave());
    super.dispose();
  }

  AvatarState _avatarState(ChatController chat) => switch (_voice.phase) {
        VoicePhase.listening => AvatarState.listening,
        VoicePhase.transcribing || VoicePhase.loading => AvatarState.processing,
        VoicePhase.waiting =>
          chat.isThinking ? AvatarState.thinking : AvatarState.processing,
        VoicePhase.speaking => AvatarState.speaking,
        VoicePhase.error => AvatarState.error,
        _ => chat.isBusy ? AvatarState.thinking : AvatarState.idle,
      };

  String _status(ChatController chat) => switch (_voice.phase) {
        VoicePhase.unavailable => 'Voice unavailable',
        VoicePhase.setupNeeded => 'Voice setup needed',
        VoicePhase.loading => 'Preparing voice',
        VoicePhase.idle => 'Standing by',
        VoicePhase.listening => 'Listening',
        VoicePhase.transcribing => 'Recognizing',
        VoicePhase.review => 'Did I hear you correctly?',
        VoicePhase.waiting => chat.isThinking ? 'Analyzing' : 'Composing reply',
        VoicePhase.speaking => 'Responding',
        VoicePhase.error => 'Error',
      };

  void _onMicTap() {
    if (_voice.phase == VoicePhase.listening) {
      _voice.stopListening();
    } else {
      _voice.startListening();
    }
  }

  @override
  Widget build(BuildContext context) {
    final chat = ChatScope.of(context);
    final size = MediaQuery.sizeOf(context);
    final avatarSize = math.min(math.min(size.width * 0.82, size.height * 0.45), 480.0);

    return Scaffold(
      body: HoloBackground(
        child: SafeArea(
          child: ListenableBuilder(
            listenable: _voice,
            builder: (context, _) {
              final phase = _voice.phase;
              final state = _avatarState(chat);
              return Column(
                children: [
                  _topBar(context),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Only the avatar rebuilds on every audio level change.
                        ListenableBuilder(
                          listenable: _voice.levelListenable,
                          builder: (_, _) => RafaelAvatar(
                            state: state,
                            size: avatarSize,
                            audioLevel: phase == VoicePhase.listening ||
                                    phase == VoicePhase.speaking
                                ? _voice.level
                                : null,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          _status(chat).toUpperCase(),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: state.visuals.primary,
                            fontSize: 14,
                            letterSpacing: 5,
                            fontWeight: FontWeight.w300,
                          ),
                        ),
                        const SizedBox(height: 12),
                        _middle(context, phase),
                      ],
                    ),
                  ),
                  _controls(phase),
                  const SizedBox(height: 28),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Close voice mode',
              icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.of(context).pop(),
            ),
            const SizedBox(width: 4),
            Text(
              'VOICE MODE',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: RaphaelColors.cyan,
                    letterSpacing: 4,
                  ),
            ),
            const Spacer(),
            const AiIndicator(compact: true),
            IconButton(
              tooltip: 'Voice settings',
              icon: const Icon(Icons.tune_rounded),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const VoiceSetupScreen()),
              ),
            ),
          ],
        ),
      );

  Widget _middle(BuildContext context, VoicePhase phase) {
    final msg = _voice.message;
    Widget hint(String t, {Color color = RaphaelColors.textMuted}) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(t, textAlign: TextAlign.center, style: TextStyle(color: color)),
        );

    switch (phase) {
      case VoicePhase.review:
        return _ReviewCard(voice: _voice);
      case VoicePhase.setupNeeded:
        return Column(
          children: [
            hint(msg ?? ''),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const VoiceSetupScreen()),
              ),
              icon: const Icon(Icons.download_rounded),
              label: Text('Set up voice  ·  '
                  '${_voice.missingPacks.map((p) => p.name).join(', ')}'),
            ),
          ],
        );
      case VoicePhase.error:
        return hint(msg ?? 'Something went wrong.', color: RaphaelColors.error);
      case VoicePhase.listening:
        final words = _voice.partialText;
        return words.isEmpty
            ? hint('Listening… tap again when you are done.')
            : hint('"$words"', color: RaphaelColors.ice);
      case VoicePhase.idle:
        return hint(msg ?? 'Tap the microphone to speak.');
      default:
        return hint(msg ?? '');
    }
  }

  Widget _controls(VoicePhase phase) {
    final ready = phase != VoicePhase.unavailable &&
        phase != VoicePhase.setupNeeded &&
        phase != VoicePhase.loading;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _RoundAction(
          icon: Icons.replay_rounded,
          tooltip: 'Repeat last reply',
          onTap: ready && _voice.canRepeat && phase != VoicePhase.listening
              ? _voice.repeatLast
              : null,
        ),
        const SizedBox(width: 28),
        Semantics(
          button: true,
          label: phase == VoicePhase.listening ? 'Stop listening' : 'Start listening',
          child: GestureDetector(
            onTap: ready ? _onMicTap : null,
            // Push-to-talk: hold to speak, release to finish.
            onLongPressStart: ready
                ? (_) {
                    _holding = true;
                    if (phase != VoicePhase.listening) _voice.startListening();
                  }
                : null,
            onLongPressEnd: ready
                ? (_) {
                    if (_holding) _voice.stopListening();
                    _holding = false;
                  }
                : null,
            child: _MicButton(active: phase == VoicePhase.listening, enabled: ready),
          ),
        ),
        const SizedBox(width: 28),
        _RoundAction(
          icon: Icons.stop_rounded,
          tooltip: 'Stop speaking',
          color: RaphaelColors.error,
          onTap: phase == VoicePhase.speaking || phase == VoicePhase.waiting
              ? _voice.interrupt
              : null,
        ),
      ],
    );
  }
}

class _ReviewCard extends StatefulWidget {
  const _ReviewCard({required this.voice});
  final VoiceController voice;

  @override
  State<_ReviewCard> createState() => _ReviewCardState();
}

class _ReviewCardState extends State<_ReviewCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _countdown = AnimationController(vsync: this);

  @override
  void initState() {
    super.initState();
    final at = widget.voice.autoSendAt;
    if (at != null) {
      final left = at.difference(DateTime.now());
      if (left > Duration.zero) {
        _countdown
          ..duration = left
          ..forward();
      }
    }
  }

  @override
  void dispose() {
    _countdown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.voice;
    final pending = v.autoSendAt != null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: GlassPanel(
          glow: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'YOU SAID',
                style: TextStyle(fontSize: 10, letterSpacing: 3, color: RaphaelColors.cyan),
              ),
              const SizedBox(height: 6),
              GestureDetector(
                onTap: pending
                    ? () {
                        v.holdTranscript();
                        _countdown.stop();
                      }
                    : null,
                child: Text('"${v.transcript ?? ''}"', style: const TextStyle(fontSize: 17)),
              ),
              if (pending) ...[
                const SizedBox(height: 10),
                AnimatedBuilder(
                  animation: _countdown,
                  builder: (_, _) => LinearProgressIndicator(
                    value: _countdown.value,
                    minHeight: 2,
                    color: RaphaelColors.cyan,
                    backgroundColor: RaphaelColors.surfaceHigh,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Sending… tap the text to wait',
                  style: TextStyle(fontSize: 11, color: RaphaelColors.textMuted),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: v.discardTranscript, child: const Text('Discard')),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: v.send,
                    icon: const Icon(Icons.send_rounded, size: 18),
                    label: const Text('Send'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MicButton extends StatelessWidget {
  const _MicButton({required this.active, required this.enabled});
  final bool active;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      width: 88,
      height: 88,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: active ? RaphaelColors.cyan : RaphaelColors.surfaceHigh,
        border: Border.all(
          color: RaphaelColors.cyan.withValues(alpha: enabled ? (active ? 1 : 0.5) : 0.15),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: RaphaelColors.cyan.withValues(alpha: active ? 0.6 : (enabled ? 0.2 : 0)),
            blurRadius: active ? 36 : 16,
            spreadRadius: active ? 4 : 0,
          ),
        ],
      ),
      child: Icon(
        active ? Icons.stop_rounded : Icons.mic_rounded,
        size: 38,
        color: active
            ? RaphaelColors.void_
            : RaphaelColors.cyan.withValues(alpha: enabled ? 1 : 0.3),
      ),
    );
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color = RaphaelColors.ice,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      iconSize: 24,
      style: IconButton.styleFrom(
        fixedSize: const Size(56, 56),
        backgroundColor: RaphaelColors.surface,
        side: const BorderSide(color: RaphaelColors.stroke),
      ),
      icon: Icon(icon, color: onTap == null ? color.withValues(alpha: 0.3) : color),
    );
  }
}
