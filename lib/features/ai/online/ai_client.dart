import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../ai_settings.dart';

enum AiRole { system, user, assistant }

class AiMessage {
  const AiMessage(this.role, this.content);
  final AiRole role;
  final String content;

  Map<String, String> toJson() => {'role': role.name, 'content': content};
}

/// Why a request failed; decides whether to fall back and for how long.
enum AiFailure {
  /// Key missing, wrong or not allowed (also region blocks).
  badKey,

  /// Free-tier allowance for the day is used up.
  dailyQuota,

  /// Too many requests right now (per-minute limit).
  rateLimited,

  /// Paid credit needed (OpenRouter 402).
  noCredit,

  /// The chosen model does not exist (any more) at that service.
  modelNotFound,

  /// No connection, DNS failure or timeout.
  network,

  /// The service is down or overloaded.
  server,

  /// The service rejected the request itself.
  badRequest,
}

class AiException implements Exception {
  const AiException(this.kind, this.message, {this.provider, this.retryAfter});
  final AiFailure kind;
  final String message;
  final AiProviderId? provider;

  /// Server-suggested wait, when given.
  final Duration? retryAfter;

  @override
  String toString() => message;
}

/// Connection details of one service (both speak the OpenAI chat API).
class AiEndpoint {
  const AiEndpoint(this.id, this.chatUrl, {this.extraHeaders = const {}});
  final AiProviderId id;
  final String chatUrl;
  final Map<String, String> extraHeaders;

  static const groq = AiEndpoint(
    AiProviderId.groq,
    'https://api.groq.com/openai/v1/chat/completions',
  );
  static const gemini = AiEndpoint(
    AiProviderId.gemini,
    'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
  );
  static const openRouter = AiEndpoint(
    AiProviderId.openRouter,
    'https://openrouter.ai/api/v1/chat/completions',
    // Identifies the app on OpenRouter's side (optional, recommended).
    extraHeaders: {'X-Title': 'RAPHAEL'},
  );

  static AiEndpoint of(AiProviderId id) => switch (id) {
        AiProviderId.groq => groq,
        AiProviderId.gemini => gemini,
        AiProviderId.openRouter => openRouter,
      };
}

/// Streams a chat completion and lists models. One instance per request,
/// so [close] aborts exactly that request.
class AiClient {
  AiClient([http.Client? client]) : _http = client ?? http.Client();
  final http.Client _http;

  static const connectTimeout = Duration(seconds: 30);
  static const idleTimeout = Duration(seconds: 60);

  void close() => _http.close();

  Stream<String> chat({
    required AiEndpoint endpoint,
    required String apiKey,
    required String model,
    required List<AiMessage> messages,
    int maxTokens = 1024,
    double temperature = 0.7,
    Map<String, Object?> extra = const {},
  }) async* {
    final req = http.Request('POST', Uri.parse(endpoint.chatUrl))
      ..headers.addAll({
        'Authorization': 'Bearer $apiKey',
        'Content-Type': 'application/json',
        'Accept': 'text/event-stream',
        ...endpoint.extraHeaders,
      })
      ..body = jsonEncode({
        'model': model,
        'messages': [for (final m in messages) m.toJson()],
        'stream': true,
        'max_tokens': maxTokens,
        'temperature': temperature,
        ...extra,
      });

    final http.StreamedResponse res;
    try {
      res = await _http.send(req).timeout(connectTimeout);
    } on TimeoutException {
      throw AiException(AiFailure.network, 'The connection timed out.', provider: endpoint.id);
    } catch (e) {
      throw AiException(AiFailure.network, 'No internet connection.', provider: endpoint.id);
    }
    if (res.statusCode != 200) {
      final body = await res.stream.bytesToString().catchError((_) => '');
      throw classify(endpoint.id, res.statusCode, body, res.headers['retry-after']);
    }

    final lines = res.stream
        .timeout(idleTimeout)
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    try {
      await for (final line in lines) {
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data.isEmpty) continue;
        if (data == '[DONE]') return;
        final Object? json;
        try {
          json = jsonDecode(data);
        } catch (_) {
          continue; // keep-alive or partial noise
        }
        if (json is! Map) continue;
        // Some services report errors inside an HTTP 200 stream.
        final err = json['error'];
        if (err != null) {
          final code = err is Map ? (err['code'] is int ? err['code'] as int : 500) : 500;
          throw classify(endpoint.id, code, jsonEncode(err), null);
        }
        final choices = json['choices'];
        if (choices is! List || choices.isEmpty) continue;
        final delta = (choices.first as Map)['delta'];
        final text = delta is Map ? delta['content'] : null;
        if (text is String && text.isNotEmpty) yield text;
      }
    } on TimeoutException {
      throw AiException(AiFailure.network, 'The reply stopped arriving.', provider: endpoint.id);
    } on AiException {
      rethrow;
    } on http.ClientException {
      throw AiException(AiFailure.network, 'The connection was lost.', provider: endpoint.id);
    }
  }

  /// Model ids the key can use: Gemini text models, or OpenRouter's free
  /// models. Ordered best-first for automatic choice.
  Future<List<String>> models(AiProviderId id, String apiKey) async {
    final http.Response res;
    try {
      res = await switch (id) {
        AiProviderId.groq => _http.get(
            Uri.parse('https://api.groq.com/openai/v1/models'),
            headers: {'Authorization': 'Bearer $apiKey'},
          ),
        AiProviderId.gemini => _http.get(
            Uri.parse('https://generativelanguage.googleapis.com/v1beta/models?pageSize=200'),
            headers: {'x-goog-api-key': apiKey},
          ),
        AiProviderId.openRouter => _http.get(
            Uri.parse('https://openrouter.ai/api/v1/models'),
            headers: {'Authorization': 'Bearer $apiKey'},
          ),
      }
          .timeout(connectTimeout);
    } catch (_) {
      throw AiException(AiFailure.network, 'No internet connection.', provider: id);
    }
    if (res.statusCode != 200) {
      throw classify(id, res.statusCode, res.body, res.headers['retry-after']);
    }
    final Map json;
    try {
      json = jsonDecode(res.body) as Map;
    } catch (_) {
      throw AiException(AiFailure.server, '${id.label} sent an unreadable model list.', provider: id);
    }
    return switch (id) {
      AiProviderId.groq => rankGroqModels([
          for (final m in (json['data'] as List? ?? const []))
            if ((m as Map)['active'] != false) m['id'] as String,
        ]),
      AiProviderId.gemini => rankGeminiModels([
          for (final m in (json['models'] as List? ?? const []))
            if (((m as Map)['supportedGenerationMethods'] as List? ?? const [])
                .contains('generateContent'))
              (m['name'] as String).replaceFirst('models/', ''),
        ]),
      AiProviderId.openRouter => rankOpenRouterFree([
          for (final m in (json['data'] as List? ?? const [])) (m as Map)['id'] as String,
        ]),
    };
  }

  /// Gemini chat models, newest "flash" first (fast, generous free tier).
  static List<String> rankGeminiModels(List<String> ids) {
    const skip = ['embedding', 'image', 'tts', 'audio', 'live', 'aqa', 'vision', 'imagen', 'veo', 'learnlm'];
    final chat = ids
        .where((m) => m.startsWith('gemini') && !skip.any(m.contains))
        .toList();
    double version(String m) => double.tryParse(RegExp(r'gemini-(\d+(\.\d+)?)').firstMatch(m)?[1] ?? '') ?? 0;
    int score(String m) =>
        (m.contains('flash') ? 0 : 2) +
        (m.contains('lite') ? 1 : 0) +
        (RegExp(r'preview|exp|\d{2}-\d{2}').hasMatch(m) ? 3 : 0) +
        (m.contains('latest') ? 1 : 0);
    chat.sort((a, b) {
      final s = score(a).compareTo(score(b));
      return s != 0 ? s : version(b).compareTo(version(a));
    });
    return chat;
  }

  /// Groq chat models, strongest first. Speech, safety-filter and agent
  /// models are left out, and so are models that print their thinking.
  static List<String> rankGroqModels(List<String> ids) {
    const skip = ['whisper', 'tts', 'guard', 'playai', 'orpheus', 'distil', 'compound', 'allam', 'qwen3', 'deepseek-r1'];
    const prefer = [
      'llama-3.3-70b', 'openai/gpt-oss-120b', 'moonshotai/kimi-k2', 'llama-4-maverick',
      'llama-4-scout', 'openai/gpt-oss-20b', 'llama-3.1-8b',
    ];
    final chat = ids.where((m) => !skip.any(m.toLowerCase().contains)).toList();
    int rank(String m) {
      final i = prefer.indexWhere(m.contains);
      return i < 0 ? prefer.length : i;
    }
    chat.sort((a, b) => rank(a).compareTo(rank(b)));
    return chat;
  }

  /// OpenRouter models that are free to use (`:free`), well-known families
  /// first.
  static List<String> rankOpenRouterFree(List<String> ids) {
    const prefer = ['deepseek', 'google/gemini', 'meta-llama', 'qwen', 'mistralai', 'google/gemma'];
    final free = ids.where((m) => m.endsWith(':free')).toList();
    int rank(String m) {
      final i = prefer.indexWhere(m.contains);
      return i < 0 ? prefer.length : i;
    }
    free.sort((a, b) => rank(a).compareTo(rank(b)));
    return free;
  }

  /// The service's own error text, shortened.
  static String? _detail(String body) {
    final m = RegExp(r'"message"\s*:\s*"([^"]{1,400})').firstMatch(body)?[1];
    if (m == null) return null;
    return m.length > 140 ? '${m.substring(0, 140)}…' : m;
  }

  /// Maps an HTTP error to a [AiFailure] and a readable message.
  static AiException classify(AiProviderId id, int status, String body, String? retryAfterHeader) {
    final lower = body.toLowerCase();
    Duration? retry;
    final header = int.tryParse(retryAfterHeader ?? '');
    if (header != null) retry = Duration(seconds: header);
    final delay = RegExp(r'retrydelay"?\s*:\s*"?(\d+)(\.\d+)?s').firstMatch(lower);
    if (delay != null) retry = Duration(seconds: int.parse(delay[1]!));
    final name = id.label;

    if (status == 401 || status == 403 ||
        (status == 400 && (lower.contains('api key') || lower.contains('api_key')))) {
      final region = lower.contains('location') || lower.contains('region');
      return AiException(
        AiFailure.badKey,
        region
            ? '$name is not available in your region.'
            : 'The $name API key was rejected. Check it in AI settings.',
        provider: id,
      );
    }
    if (status == 402) {
      return AiException(AiFailure.noCredit, '$name needs account credit for this model.', provider: id);
    }
    final detail = _detail(body);
    final more = detail == null ? '' : ' ($detail)';
    if (status == 404) {
      return AiException(AiFailure.modelNotFound,
          'The selected $name model is not available$more.', provider: id);
    }
    if (status == 429 || lower.contains('resource_exhausted') || lower.contains('rate limit')) {
      final daily = RegExp(r'per ?day|perday|daily|requests_per_day|free-models-per-day').hasMatch(lower);
      return AiException(
        daily ? AiFailure.dailyQuota : AiFailure.rateLimited,
        daily ? "$name's free daily limit is used up$more." : '$name is busy (rate limit)$more.',
        provider: id,
        retryAfter: retry,
      );
    }
    if (status >= 500) {
      return AiException(AiFailure.server, '$name is temporarily unavailable$more.',
          provider: id, retryAfter: retry);
    }
    return AiException(AiFailure.badRequest,
        '$name could not answer${detail == null ? '' : ': $detail'}.', provider: id);
  }
}
