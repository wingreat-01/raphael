import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../ai_settings.dart';
import 'ai_client.dart';
import 'ai_keys.dart';

export 'ai_client.dart' show AiMessage, AiRole, AiException, AiFailure;

/// Timing of the last reply, for the speed readout.
class ReplyStats {
  const ReplyStats({
    required this.provider,
    required this.model,
    required this.firstTextMs,
    required this.totalMs,
  });
  final AiProviderId provider;
  final String model;

  /// From sending to the first visible text.
  final int firstTextMs;
  final int totalMs;
}

/// RAPHAEL's language model: online services tried in the user's order
/// (OpenRouter first by default, then Gemini). A service that hits its limit is skipped until it resets;
/// a reply that has started streaming is never switched mid-way.
class AiService extends ChangeNotifier {
  AiService({
    required this.settings,
    required this.keys,
    http.Client Function()? httpClient,
    DateTime Function()? clock,
    this.onModelChosen,
  })  : _newHttp = httpClient ?? http.Client.new,
        _now = clock ?? DateTime.now {
    keys.addListener(_changed);
    settings.addListener(_changed);
  }

  final ValueListenable<AiSettings> settings;
  final AiKeys keys;
  final http.Client Function() _newHttp;
  final DateTime Function() _now;

  /// Called when a model was picked automatically, so it can be saved.
  final void Function(AiProviderId id, String model)? onModelChosen;

  final Map<AiProviderId, DateTime> _cooldown = {};
  final Map<AiProviderId, String> _notes = {};
  final Map<AiProviderId, String> _autoModel = {};
  final Set<AiClient> _active = {};
  bool _disposed = false;
  bool _cancelled = false;
  int _foreground = 0;

  ReplyStats? _lastReply;
  String? _lastError;

  /// Services usable now, in order (enabled and with a key).
  List<AiProviderId> get configured => [
        for (final id in settings.value.order)
          if (settings.value.provider(id).enabled && keys.has(id)) id,
      ];

  bool get isReady => configured.isNotEmpty;
  bool get isBusy => _foreground > 0;
  ReplyStats? get lastReply => _lastReply;
  String? get lastError => _lastError;

  /// Why a service is being skipped right now ("free daily limit used up
  /// until 3:00 PM"), or null.
  String? noteFor(AiProviderId id) {
    final until = _cooldown[id];
    if (until == null || !until.isAfter(_now())) return null;
    return _notes[id];
  }

  /// Name of the service that will answer next, for the status line.
  AiProviderId? get nextProvider {
    final now = _now();
    for (final id in configured) {
      final until = _cooldown[id];
      if (until == null || !until.isAfter(now)) return id;
    }
    return null;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Streams a reply. Throws [AiException] when no service can answer;
  /// its message explains why (no key, limits used up, no internet).
  Stream<String> chat(
    List<AiMessage> messages, {
    int? maxTokens,
    double? temperature,
    bool background = false,
  }) async* {
    final s = settings.value;
    final order = configured;
    if (order.isEmpty) {
      throw const AiException(AiFailure.badKey,
          'Add a Gemini or OpenRouter API key in AI settings to start chatting.');
    }
    if (!background) {
      _cancelled = false;
      _foreground++;
      _changed();
    }
    final failures = <AiException>[];
    try {
      final now = _now();
      // Services resting after a limit are skipped until it resets (the
      // Test button in AI services retries one at once).
      final attempts = order.where((id) => !(_cooldown[id]?.isAfter(now) ?? false)).toList();
      for (final id in attempts) {
        final client = AiClient(_newHttp());
        _active.add(client);
        final clock = Stopwatch()..start();
        var started = false;
        String model = '';
        try {
          await for (final t in _provider(
            id,
            client,
            messages,
            maxTokens: maxTokens ?? s.maxTokens,
            temperature: temperature ?? s.temperature,
            onModel: (m) => model = m,
          )) {
            if (!started) {
              started = true;
              if (!background) {
                _lastReply = ReplyStats(
                    provider: id, model: model, firstTextMs: clock.elapsedMilliseconds, totalMs: 0);
              }
            }
            yield t;
          }
          if (!background && started) {
            _lastReply = ReplyStats(
              provider: id,
              model: model,
              firstTextMs: _lastReply!.firstTextMs,
              totalMs: clock.elapsedMilliseconds,
            );
            _lastError = null;
          }
          _cooldown.remove(id);
          return;
        } on AiException catch (e) {
          if (_cancelled && !background) return; // Stop pressed: end quietly
          if (started) {
            _lastError = e.message;
            rethrow; // never splice two services' text together
          }
          _penalize(id, e, model);
          failures.add(e);
        } finally {
          _active.remove(client);
          client.close();
        }
      }
      final e = _summarize(failures, order);
      _lastError = e.message;
      throw e;
    } finally {
      if (!background) {
        _foreground--;
        _changed();
      }
    }
  }

  /// Gemini "thinking" settings tried per model: none (fastest), then low,
  /// then the model's default when it refuses both.
  static const _efforts = ['none', 'low', null];
  final Map<String, int> _effortStep = {};

  /// OpenRouter free models resting after a limit (one model can be
  /// congested while others are free).
  final Map<String, DateTime> _modelRest = {};
  final Map<AiProviderId, List<String>> _modelLists = {};

  /// One service: its model (and, on OpenRouter, up to two other free
  /// models when the first is busy). Throws the last [AiException] when
  /// none answers. An empty reply counts as a failure.
  Stream<String> _provider(
    AiProviderId id,
    AiClient client,
    List<AiMessage> messages, {
    required int maxTokens,
    required double temperature,
    required void Function(String model) onModel,
  }) async* {
    final key = keys.keyFor(id)!;
    final first = await _modelFor(id, client);
    var models = [first];
    // Each free model has its own limits: try up to two others before
    // moving on to the next service.
    if (id == AiProviderId.openRouter || id == AiProviderId.groq) {
      try {
        final list = _modelLists[id] ??= await client.models(id, key);
        models = [first, ...list.where((m) => m != first).take(2)];
      } on AiException {
        // Model list unavailable: use the chosen model only.
      }
      final now = _now();
      final rested = models.where((m) => !(_modelRest[m]?.isAfter(now) ?? false)).toList();
      if (rested.isNotEmpty) models = rested;
    }

    AiException? last;
    for (final model in models) {
      onModel(model);
      var started = false;
      try {
        while (true) {
          final step = id == AiProviderId.gemini ? (_effortStep[model] ?? 0) : _efforts.length - 1;
          final effort = _efforts[step];
          try {
            await for (final t in client.chat(
              endpoint: AiEndpoint.of(id),
              apiKey: key,
              model: model,
              messages: messages,
              // Thinking uses output tokens too: leave room for it when it
              // cannot be switched off.
              maxTokens: id == AiProviderId.gemini && effort != 'none' ? maxTokens + 1024 : maxTokens,
              temperature: temperature,
              extra: {'reasoning_effort': ?effort},
            )) {
              started = true;
              yield t;
            }
            break;
          } on AiException catch (e) {
            final m = e.message.toLowerCase();
            final thinkingRefused = id == AiProviderId.gemini &&
                !started &&
                e.kind == AiFailure.badRequest &&
                step < _efforts.length - 1 &&
                RegExp('reason|think|budget|effort').hasMatch(m);
            if (!thinkingRefused) rethrow;
            _effortStep[model] = step + 1; // this model needs thinking on
          }
        }
        if (!started) {
          throw AiException(AiFailure.server, '${id.label} returned an empty reply.', provider: id);
        }
        _modelRest.remove(model);
        return;
      } on AiException catch (e) {
        if (started) rethrow;
        last = e;
        final retryable = switch (id) {
          // OpenRouter's daily free limit covers the whole account: no retry.
          AiProviderId.openRouter => e.kind == AiFailure.rateLimited ||
              e.kind == AiFailure.server ||
              e.kind == AiFailure.modelNotFound ||
              e.kind == AiFailure.noCredit,
          // Groq limits each model separately, per minute and per day.
          AiProviderId.groq => e.kind == AiFailure.rateLimited ||
              e.kind == AiFailure.dailyQuota ||
              e.kind == AiFailure.server ||
              e.kind == AiFailure.modelNotFound,
          AiProviderId.gemini => false,
        };
        if (!retryable) rethrow;
        _modelRest[model] = _now().add(e.retryAfter ??
            (e.kind == AiFailure.dailyQuota ? const Duration(hours: 1) : const Duration(seconds: 60)));
      }
    }
    throw last!;
  }

  /// Whole reply as text.
  Future<String> complete(List<AiMessage> messages,
          {int? maxTokens, double? temperature, bool background = false}) =>
      chat(messages, maxTokens: maxTokens, temperature: temperature, background: background).join();

  /// A JSON object reply, or null if no service answered or the reply was
  /// not valid JSON. Background calls are skipped while the user waits for
  /// a reply, to spare the free-tier limits.
  Future<Map<String, dynamic>?> json(List<AiMessage> messages,
      {int maxTokens = 300, bool background = false}) async {
    if (background && isBusy) return null;
    try {
      final text = await complete(messages, maxTokens: maxTokens, temperature: 0, background: background);
      return parseJsonObject(text);
    } on AiException {
      return null;
    }
  }

  @visibleForTesting
  static Map<String, dynamic>? parseJsonObject(String text) {
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try {
      final v = jsonDecode(text.substring(start, end + 1));
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  /// Stops every request in flight (the user pressed Stop).
  void cancel() {
    _cancelled = true;
    for (final c in _active.toList()) {
      c.close();
    }
  }

  /// Models available to [id] with its key, best first.
  Future<List<String>> models(AiProviderId id) async {
    final key = keys.keyFor(id);
    if (key == null) throw AiException(AiFailure.badKey, 'Add a ${id.label} API key first.', provider: id);
    final client = AiClient(_newHttp());
    try {
      return await client.models(id, key);
    } finally {
      client.close();
    }
  }

  /// Sends a tiny request to [id] only. Returns null when it works, or the
  /// reason it does not.
  Future<String?> test(AiProviderId id) async {
    if (keys.keyFor(id) == null) return 'No API key.';
    final client = AiClient(_newHttp());
    var model = '';
    try {
      // Same path as a real reply: thinking settings, alternate models.
      final reply = await _provider(
        id,
        client,
        const [AiMessage(AiRole.user, 'Reply with the single word: OK')],
        maxTokens: 64,
        temperature: 0,
        onModel: (m) => model = m,
      ).join();
      _cooldown.remove(id);
      _notes.remove(id);
      _changed();
      return reply.trim().isEmpty ? 'The service answered with an empty reply.' : null;
    } on AiException catch (e) {
      return model.isEmpty ? e.message : '${e.message} (model: $model)';
    } catch (e) {
      return 'The test failed: $e';
    } finally {
      client.close();
    }
  }

  Future<String> _modelFor(AiProviderId id, AiClient client) async {
    final chosen = settings.value.provider(id).model;
    if (chosen.isNotEmpty) return chosen;
    final auto = _autoModel[id];
    if (auto != null) return auto;
    final list = await client.models(id, keys.keyFor(id)!);
    if (list.isEmpty) {
      throw AiException(AiFailure.modelNotFound, 'No usable ${id.label} model was found.', provider: id);
    }
    _autoModel[id] = list.first;
    onModelChosen?.call(id, list.first);
    return list.first;
  }

  void _penalize(AiProviderId id, AiException e, String model) {
    final now = _now();
    final (Duration? wait, String note) = switch (e.kind) {
      // Groq's limits roll over 24 hours and it says when: use that.
      AiFailure.dailyQuota => (
          id == AiProviderId.groq && e.retryAfter != null ? e.retryAfter! : _untilDailyReset(id, now),
          'Free daily limit used up'
        ),
      AiFailure.rateLimited => (e.retryAfter ?? const Duration(seconds: 60), 'Rate limited'),
      AiFailure.noCredit => (const Duration(hours: 1), 'Needs credit'),
      AiFailure.server => (e.retryAfter ?? const Duration(seconds: 30), 'Temporarily unavailable'),
      AiFailure.badKey => (const Duration(days: 365), 'API key rejected'),
      AiFailure.modelNotFound => (const Duration(days: 365), 'Model "$model" not available'),
      // Network problems are usually ours, not the service's: no penalty.
      AiFailure.network || AiFailure.badRequest => (null, ''),
    };
    if (wait == null) return;
    // A rejected model or key stays blocked only until settings change.
    if (e.kind == AiFailure.modelNotFound) _autoModel.remove(id);
    _cooldown[id] = now.add(wait);
    _notes[id] = note;
    _changed();
  }

  /// Gemini's daily limits reset at midnight Pacific time; OpenRouter's
  /// at midnight UTC.
  static Duration _untilDailyReset(AiProviderId id, DateTime now) {
    final utc = now.toUtc();
    final resetHourUtc = id == AiProviderId.gemini ? 8 : 0; // PST = UTC-8
    var reset = DateTime.utc(utc.year, utc.month, utc.day, resetHourUtc);
    if (!reset.isAfter(utc)) reset = reset.add(const Duration(days: 1));
    return reset.difference(utc);
  }

  AiException _summarize(List<AiException> failures, List<AiProviderId> order) {
    if (failures.isEmpty) {
      final soonest = order
          .map((id) => _cooldown[id])
          .whereType<DateTime>()
          .fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);
      return AiException(
        AiFailure.dailyQuota,
        'All AI services are resting after reaching their limits'
        '${soonest == null ? '' : '; try again after ${_clock(soonest)}'}.',
      );
    }
    if (failures.every((f) => f.kind == AiFailure.network)) {
      return const AiException(AiFailure.network,
          'No internet connection. RAPHAEL needs the internet to answer; '
          'your notes, reminders and saved chats still work.');
    }
    // The most informative failure: limits and keys before transient ones.
    failures.sort((a, b) => a.kind.index.compareTo(b.kind.index));
    final first = failures.first;
    return AiException(first.kind, failures.map((f) => f.message).toSet().join(' '));
  }

  static String _clock(DateTime t) {
    final l = t.toLocal();
    final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
    return '$h:${l.minute.toString().padLeft(2, '0')} ${l.hour < 12 ? 'AM' : 'PM'}';
  }

  /// Settings changed (new key or model): give blocked services a new try.
  void clearCooldown(AiProviderId id) {
    _cooldown.remove(id);
    _notes.remove(id);
    _autoModel.remove(id);
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    cancel();
    keys.removeListener(_changed);
    settings.removeListener(_changed);
    super.dispose();
  }
}
