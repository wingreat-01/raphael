import 'dart:async';

import '../chat/chat_models.dart';
import '../voice/voice_controller.dart';
import 'floating_bubble.dart';

/// Push-to-talk on the floating bubble, without opening RAPHAEL's screen:
/// hold the orb -> listen; let go -> the words go to the current chat and
/// the reply is spoken. The orb shows what is happening and a short caption.
class BubbleVoice {
  BubbleVoice({required this.bubble, required this.voice, this.linger = const Duration(seconds: 6)});

  final FloatingBubble bubble;
  final VoiceController voice;

  /// How long the last caption stays after a turn ends.
  final Duration linger;

  StreamSubscription<void>? _press, _release;
  bool _session = false;
  bool _entered = false; // this session opened the voice loop itself
  bool _released = false;
  bool _listened = false;
  String _last = '';

  /// Messages in the chat before this turn: older replies are never shown.
  int _before = 0;

  /// True while a bubble turn is running.
  bool get busy => _session;

  void start() {
    _press = bubble.pressStarts.listen((_) => unawaited(_onPress()));
    _release = bubble.pressEnds.listen((_) => unawaited(_onRelease()));
  }

  Future<void> _onPress() async {
    // Voice mode is open inside RAPHAEL: just bring it forward.
    if (voice.isActive && !_session) {
      await bubble.sendState('open', '');
      return;
    }
    if (_session) {
      // Held again while it talks: stop talking and listen again.
      await voice.interrupt();
    } else {
      _session = true;
      _entered = !voice.isActive;
      _before = voice.chat.active.messages.length;
      voice.addListener(_report);
    }
    _released = false;
    _listened = false;
    voice.oneShot = true;
    await _state('listening', 'Listening…');
    if (_entered && !voice.isActive) await voice.enter();
    if (!_session) return;
    final p = voice.phase;
    if (p == VoicePhase.unavailable || p == VoicePhase.setupNeeded || p == VoicePhase.error) {
      await _state('error', voice.message ?? 'Voice is not ready. Open RAPHAEL → Voice settings.');
      await _end();
      return;
    }
    await voice.startListening();
    if (_released) await voice.stopListening();
  }

  Future<void> _onRelease() async {
    _released = true;
    if (voice.phase == VoicePhase.listening) await voice.stopListening();
  }

  void _report() {
    if (!_session) return;
    switch (voice.phase) {
      case VoicePhase.listening:
        _listened = true;
        unawaited(_state('listening', voice.partialText.isEmpty ? 'Listening…' : voice.partialText));
      case VoicePhase.transcribing:
        unawaited(_state('thinking', voice.partialText.isEmpty ? '…' : voice.partialText));
      case VoicePhase.review:
      case VoicePhase.waiting:
        unawaited(_state('thinking', 'Thinking…'));
      case VoicePhase.loading:
        unawaited(_state('thinking', 'Getting ready…'));
      case VoicePhase.speaking:
        unawaited(_state('speaking', _reply() ?? ''));
      case VoicePhase.idle:
        if (!_listened) return; // still starting up
        unawaited(_state('idle', _reply() ?? voice.message ?? ''));
        unawaited(_end());
      case VoicePhase.error:
      case VoicePhase.unavailable:
      case VoicePhase.setupNeeded:
        unawaited(_state('error', voice.message ?? 'Something went wrong.'));
        unawaited(_end());
    }
  }

  /// The reply to show, or a hint when an action waits for Confirm.
  String? _reply() {
    final msgs = voice.chat.active.messages;
    if (msgs.length <= _before || msgs.last.role != ChatRole.assistant) return null;
    final m = msgs.last;
    if (m.tool?.status == ToolCallStatus.pending) {
      return '${m.tool!.detail ?? m.tool!.title} — tap me to open RAPHAEL and confirm.';
    }
    final t = plainCaption(m.text);
    if (t.isEmpty) return m.tool?.result;
    return t.length > 220 ? '${t.substring(0, 217)}…' : t;
  }

  Future<void> _end() async {
    if (!_session) return;
    _session = false;
    voice
      ..removeListener(_report)
      ..oneShot = false;
    if (_entered) await voice.leave();
    await bubble.sendState('done', _last, linger: linger);
  }

  Future<void> _state(String phase, String text) {
    _last = text;
    return bubble.sendState(phase, text);
  }

  /// Markdown to one short line for the caption (numbers stay as digits).
  static String plainCaption(String markdown) => markdown
      .replaceAll(RegExp(r'```[\s\S]*?(```|$)'), ' ')
      .replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
      .replaceAll(RegExp(r'(\*\*|__|`|^#+\s*|^\s*[-*]\s+)', multiLine: true), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  void dispose() {
    unawaited(_press?.cancel());
    unawaited(_release?.cancel());
    voice.removeListener(_report);
  }
}
