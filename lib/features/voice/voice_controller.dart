import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../chat/chat_controller.dart';
import '../chat/chat_models.dart';
import 'audio/audio_output.dart';
import 'audio/audio_utils.dart';
import 'speech/phone_voice.dart';
import 'speech/speech_catalog.dart';
import 'speech/speech_engine.dart';
import 'speech/speech_pack_store.dart';
import 'speech/speech_recognizer.dart';
import 'voice_settings.dart';
import 'voice_text.dart';

enum VoicePhase {
  /// Speech recognition is not available on this device.
  unavailable,

  /// A voice must be downloaded for spoken replies.
  setupNeeded,

  /// Loading the voice.
  loading,
  idle,
  listening,

  /// Waiting for the recognizer's final words.
  transcribing,

  /// Showing the recognized text before it is sent.
  review,

  /// Waiting for RAPHAEL's reply.
  waiting,
  speaking,
  error,
}

/// Voice conversation loop: listen (phone's speech recognizer) -> review ->
/// send -> speak the streamed reply (Piper voice) -> (hands-free) listen
/// again.
class VoiceController extends ChangeNotifier {
  VoiceController({
    required this.engine,
    required this.packs,
    required this.recognizer,
    required this.output,
    required this.settings,
    required this.chat,
    this.phoneVoice = const UnsupportedPhoneVoice(),
    this.reviewDelay = const Duration(seconds: 2),
  });

  /// The phone's own voices (Filipino, or everything with "Phone voice").
  final PhoneVoice phoneVoice;

  final SpeechEngine engine;
  final SpeechPackStore packs;
  final SpeechRecognizer recognizer;
  final AudioOutput output;
  final VoiceSettingsController settings;
  final ChatController chat;
  final Duration reviewDelay;

  VoicePhase _phase = VoicePhase.idle;
  String? _transcript;
  String _partial = '';
  String? _message;
  List<SpeechPack> _missing = const [];
  bool _active = false;
  bool _disposed = false;

  // Loaded voice, to reload only when settings change.
  String? _loadedVoice;

  // Listening.
  StreamSubscription<RecognitionEvent>? _recSub;
  final _micLevel = ValueNotifier<double>(0);

  // Review / auto-send.
  Timer? _autoSend;
  DateTime? _autoSendAt;

  // Speaking.
  final Queue<String> _queue = Queue();
  bool _speaking = false;
  int _replyIndex = -1;
  int _consumed = 0;
  bool _replyDone = true;
  bool _muted = false;
  String? _lastSpoken;

  VoicePhase get phase => _phase;

  /// One turn only (floating bubble): send as soon as the words are in,
  /// and do not listen again after the reply.
  bool oneShot = false;

  /// True while voice mode is open.
  bool get isActive => _active;
  String? get transcript => _transcript;

  /// Words recognized so far while listening.
  String get partialText => _partial;

  /// Short status or error message for the UI.
  String? get message => _message;

  /// Packs that must be downloaded before replies can be spoken.
  List<SpeechPack> get missingPacks => _missing;

  /// When the reviewed transcript will be sent automatically, if scheduled.
  DateTime? get autoSendAt => _autoSendAt;

  /// Live loudness for the avatar: microphone while listening, playback
  /// while speaking.
  double get level =>
      _phase == VoicePhase.listening ? _micLevel.value : output.level.value;

  Listenable get levelListenable => Listenable.merge([_micLevel, output.level]);

  bool get canRepeat => _lastReplyText() != null;

  void _set(VoicePhase p, {String? message}) {
    _phase = p;
    _message = message;
    if (!_disposed) notifyListeners();
  }

  // ------------------------------------------------------------ lifecycle

  /// Called when voice mode opens: checks the recognizer, loads the voice.
  Future<void> enter() async {
    _active = true;
    await prepare();
  }

  /// Called when voice mode closes: stops listening and speaking.
  Future<void> leave() async {
    _active = false;
    _cancelAutoSend();
    await _stopRecognizer();
    await interrupt();
    if (_phase != VoicePhase.unavailable && _phase != VoicePhase.setupNeeded) {
      _set(VoicePhase.idle);
    }
  }

  /// The app went to the background: release the microphone and stop
  /// speaking. Voice mode stays open; the user taps the microphone again.
  Future<void> suspend() async {
    _cancelAutoSend();
    final wasListening =
        _phase == VoicePhase.listening || _phase == VoicePhase.transcribing;
    await _stopRecognizer();
    await interrupt();
    if (wasListening || _phase == VoicePhase.speaking) _set(VoicePhase.idle);
  }

  /// Frees the voice model (low memory). It reloads the next time voice
  /// mode opens. Returns false while voice mode is open or busy.
  Future<bool> releaseModels() async {
    if (_active || _speaking || _phase == VoicePhase.loading) return false;
    if (!engine.hasVoice) return true;
    await engine.dispose();
    _loadedVoice = null;
    return true;
  }

  Future<void> prepare() async {
    final problem = await recognizer.init();
    if (problem != null) {
      _set(VoicePhase.error, message: problem);
      return;
    }
    final s = settings.value;
    void ready([String? note]) {
      if (_phase == VoicePhase.setupNeeded || _phase == VoicePhase.loading ||
          _phase == VoicePhase.error || _phase == VoicePhase.unavailable ||
          note != null) {
        _set(VoicePhase.idle, message: note);
      }
    }

    _missing = const [];
    if (!s.speakReplies) return ready();
    if (s.voiceId == SpeechCatalog.phoneVoiceId) {
      return ready(phoneVoice.isSupported ? null : 'The phone voice is not available here.');
    }
    if (!engine.isSupported || !packs.isSupported) {
      return ready('Spoken replies are not available here; replies appear as text.');
    }
    final voice = SpeechCatalog.byId(s.voiceId) ?? SpeechCatalog.voices.first;
    final missing = <SpeechPack>[];
    for (final p in SpeechCatalog.withRequirements(voice)) {
      if (!await packs.isInstalled(p)) missing.add(p);
    }
    _missing = missing;
    if (missing.isNotEmpty) {
      _set(VoicePhase.setupNeeded,
          message: 'Download a voice so RAPHAEL can speak its replies.');
      return;
    }
    if (engine.hasVoice && _loadedVoice == voice.id) return ready();

    _set(VoicePhase.loading, message: 'Loading voice…');
    try {
      await engine.loadVoice({
        ...(await packs.paths(voice))!,
        ...(await packs.paths(SpeechCatalog.lexiconEn))!,
      });
      _loadedVoice = voice.id;
      _set(VoicePhase.idle);
    } catch (e) {
      _loadedVoice = null;
      _set(VoicePhase.error, message: 'Could not load the voice: $e');
    }
  }

  /// Records [text] with the chosen voice, for spoken reminders. Loads the
  /// voice if needed (the microphone is not touched). Null when no voice is
  /// downloaded or this platform cannot speak.
  Future<SpeechAudio?> renderSpeech(String text) async {
    if (settings.value.voiceId != SpeechCatalog.phoneVoiceId &&
        engine.isSupported &&
        packs.isSupported) {
      final voice = SpeechCatalog.byId(settings.value.voiceId) ?? SpeechCatalog.voices.first;
      var installed = true;
      for (final p in SpeechCatalog.withRequirements(voice)) {
        if (!await packs.isInstalled(p)) installed = false;
      }
      if (installed && (!engine.hasVoice || _loadedVoice != voice.id)) {
        await engine.loadVoice({
          ...(await packs.paths(voice))!,
          ...(await packs.paths(SpeechCatalog.lexiconEn))!,
        });
        _loadedVoice = voice.id;
      }
    }
    if (!engine.hasVoice && !phoneVoice.isSupported) return null;
    try {
      return await _synth(text);
    } on SpeechException {
      return null;
    }
  }

  // ------------------------------------------------------------ listening

  bool get _ready =>
      _phase != VoicePhase.unavailable &&
      _phase != VoicePhase.setupNeeded &&
      _phase != VoicePhase.loading;

  /// Tap / press: start listening. Interrupts speech first.
  Future<void> startListening() async {
    if (!_ready || _phase == VoicePhase.listening || _phase == VoicePhase.transcribing) {
      return;
    }
    if (_phase == VoicePhase.error) {
      await prepare();
      if (!_ready || _phase == VoicePhase.error) return;
    }
    _cancelAutoSend();
    await interrupt();
    await _stopRecognizer();
    _transcript = null;
    _partial = '';
    final handsFree = settings.value.handsFree;
    _set(VoicePhase.listening);

    _recSub = recognizer
        .listen(
          localeId: settings.value.language,
          // Hands-free ends a turn sooner after you stop talking.
          pauseFor: Duration(seconds: handsFree ? 2 : 4),
        )
        .listen(
          (e) {
            switch (e) {
              case SoundLevel(:final level):
                if (!_disposed) _micLevel.value = level;
              case RecognizedText(:final text, isFinal: false):
                _partial = text;
                if (!_disposed) notifyListeners();
              case RecognizedText(:final text, isFinal: true):
                _finish(text);
              case RecognitionFailed(:final message, :final noSpeech):
                _recSub = null;
                _micLevel.value = 0;
                if (!noSpeech) {
                  _set(VoicePhase.error, message: message);
                } else if (handsFree && _active) {
                  // Do not keep the microphone open forever.
                  _set(VoicePhase.idle, message: 'Listening paused. Tap the microphone to talk.');
                } else {
                  _set(VoicePhase.idle, message: "I didn't catch that. Please try again.");
                }
            }
          },
          onDone: () {
            _recSub = null;
            if (!_disposed) _micLevel.value = 0;
            if (_phase == VoicePhase.listening || _phase == VoicePhase.transcribing) {
              _set(VoicePhase.idle);
            }
          },
        );
  }

  /// Second tap / release: finish now and use what was heard.
  Future<void> stopListening() async {
    if (_phase != VoicePhase.listening) return;
    _set(VoicePhase.transcribing);
    await recognizer.stop(); // the final words arrive through the stream
  }

  void _finish(String text) {
    unawaited(_recSub?.cancel());
    _recSub = null;
    if (!_disposed) _micLevel.value = 0;
    final t = text.trim();
    if (t.isEmpty) {
      _set(VoicePhase.idle, message: "I didn't catch that. Please try again.");
      return;
    }
    _transcript = t;
    _partial = '';
    _set(VoicePhase.review);
    if (oneShot) {
      send();
      return;
    }
    if (settings.value.autoSend) {
      _autoSendAt = DateTime.now().add(reviewDelay);
      _autoSend = Timer(reviewDelay, send);
      notifyListeners();
    }
  }

  Future<void> _stopRecognizer() async {
    final sub = _recSub;
    _recSub = null;
    if (sub != null) {
      unawaited(sub.cancel());
      await recognizer.cancel();
    }
    if (!_disposed) _micLevel.value = 0;
  }

  // ------------------------------------------------------------ review

  void discardTranscript() {
    _cancelAutoSend();
    _transcript = null;
    _set(VoicePhase.idle);
  }

  /// Cancels the auto-send countdown so the user can decide.
  void holdTranscript() {
    _cancelAutoSend();
    notifyListeners();
  }

  void _cancelAutoSend() {
    _autoSend?.cancel();
    _autoSend = null;
    _autoSendAt = null;
  }

  /// Sends the reviewed transcript to RAPHAEL.
  void send() {
    _cancelAutoSend();
    final text = _transcript;
    if (_phase != VoicePhase.review || text == null) return;
    if (!chat.canSend) {
      _set(VoicePhase.error,
          message: chat.isReady
              ? 'RAPHAEL is still answering.'
              : 'Add an AI API key first (Settings → AI services).');
      return;
    }
    _transcript = null;
    _muted = !settings.value.speakReplies;
    _queue.clear();
    _replyIndex = chat.active.messages.length + 1; // after the user message
    _consumed = 0;
    _replyDone = false;
    chat.addListener(_onChat);
    chat.send(text);
    _set(VoicePhase.waiting);
  }

  // ------------------------------------------------------------ speaking

  void _onChat() {
    final msgs = chat.active.messages;
    final reply = _replyIndex >= 0 && _replyIndex < msgs.length &&
            msgs[_replyIndex].role == ChatRole.assistant
        ? msgs[_replyIndex]
        : null;
    final finished = !chat.isBusy;
    if (reply != null && !_muted) {
      final (sentences, next) = takeSentences(reply.text, _consumed, flush: finished);
      _consumed = next;
      for (final s in sentences) {
        final spoken = speakableText(s);
        if (spoken.isNotEmpty) _queue.add(spoken);
      }
      if (_queue.isNotEmpty && !_speaking) unawaited(_drain());
    }
    if (finished) {
      chat.removeListener(_onChat);
      _replyDone = true;
      if (reply != null) _lastSpoken = reply.text;
      if (reply == null && chat.lastError != null) {
        _set(VoicePhase.error, message: chat.lastError);
      } else if (!_speaking && _queue.isEmpty) {
        _afterReply();
      }
    }
  }

  /// Plays queued sentences in order, synthesizing the next one while the
  /// current one plays.
  Future<void> _drain() async {
    if (_speaking) return;
    _speaking = true;
    Future<SpeechAudio>? next;
    try {
      while (_queue.isNotEmpty || next != null) {
        final current = next ?? _synth(_queue.removeFirst());
        next = _queue.isNotEmpty ? _synth(_queue.removeFirst()) : null;
        final audio = await current;
        if (_muted) break;
        _set(VoicePhase.speaking);
        await output.play(audio.samples, audio.sampleRate);
        if (_muted) break;
        // More text may have streamed in while this sentence played.
        if (next == null && _queue.isNotEmpty) next = _synth(_queue.removeFirst());
      }
    } catch (e) {
      if (!_muted) _set(VoicePhase.error, message: 'Speech output failed: $e');
      _speaking = false;
      return;
    }
    _speaking = false;
    if (_muted) return;
    if (_replyDone) {
      _afterReply();
    } else {
      _set(VoicePhase.waiting);
    }
  }

  /// Which voice speaks [text]: the phone voice when chosen, for Tagalog
  /// (if its Filipino voice is installed), or when no Piper voice is loaded.
  Future<SpeechAudio> _synth(String text) async {
    final s = settings.value;
    final lang = detectLanguage(text);
    final usePhone = phoneVoice.isSupported &&
        (s.voiceId == SpeechCatalog.phoneVoiceId ||
            !engine.hasVoice ||
            (lang == SpeechLang.filipino &&
                s.filipinoVoice &&
                await phoneVoice.hasLanguage(SpeechLang.filipino)));
    if (usePhone) {
      final audio = await phoneVoice.synthesize(text, lang, speed: s.speed);
      if (audio != null) return SpeechAudio(resample(audio.samples, s.pitch), audio.sampleRate);
      if (!engine.hasVoice) throw const SpeechException('The phone voice could not speak.');
    }
    // Pitch: synthesize at speed/pitch, then resample by pitch, so the
    // final tempo equals `speed` and the voice is raised/lowered by `pitch`.
    final raw = await engine.synthesize(text, speed: s.speed / s.pitch);
    return SpeechAudio(resample(raw.samples, s.pitch), raw.sampleRate);
  }

  void _afterReply() {
    if (oneShot) {
      _set(VoicePhase.idle);
      return;
    }
    if (!_active || _disposed) {
      _set(VoicePhase.idle);
      return;
    }
    if (settings.value.handsFree) {
      unawaited(startListening());
    } else {
      _set(VoicePhase.idle);
    }
  }

  /// Stops speaking immediately (the text reply keeps generating).
  Future<void> interrupt() async {
    final wasSpeaking = _speaking || _queue.isNotEmpty;
    _muted = true;
    _queue.clear();
    await output.stop();
    if (wasSpeaking && _phase == VoicePhase.speaking) _set(VoicePhase.idle);
  }

  String? _lastReplyText() {
    final msgs = chat.active.messages;
    for (var i = msgs.length - 1; i >= 0; i--) {
      if (msgs[i].role == ChatRole.assistant && msgs[i].text.trim().isNotEmpty) {
        return msgs[i].text;
      }
    }
    return _lastSpoken;
  }

  /// Speaks the previous reply again.
  Future<void> repeatLast() async {
    final text = _lastReplyText();
    if (text == null || !_ready || _phase == VoicePhase.listening) return;
    await interrupt();
    _muted = false;
    _replyDone = true;
    final (sentences, _) = takeSentences(text, 0, flush: true);
    for (final s in sentences) {
      final spoken = speakableText(s);
      if (spoken.isNotEmpty) _queue.add(spoken);
    }
    await _drain();
  }

  /// Speaks arbitrary text (voice preview in settings).
  Future<void> preview(String text) async {
    await interrupt();
    _muted = false;
    if (!engine.hasVoice && !phoneVoice.isSupported) {
      // prepare() reports load failures through [message].
      throw SpeechException(message ?? 'No voice loaded.');
    }
    final audio = await _synth(text);
    await output.play(audio.samples, audio.sampleRate);
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelAutoSend();
    chat.removeListener(_onChat);
    unawaited(_stopRecognizer());
    unawaited(output.stop());
    _micLevel.dispose();
    super.dispose();
  }
}
