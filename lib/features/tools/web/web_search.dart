import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// One search result: a page title, its link and a short excerpt.
class WebResult {
  const WebResult(this.title, this.url, this.snippet);
  final String title;
  final String url;
  final String snippet;
}

class WebSearchException implements Exception {
  const WebSearchException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Internet search for current information.
abstract interface class WebSearch {
  /// A search key is set.
  bool get isReady;

  /// Searches made today and the daily cap.
  Future<(int used, int cap)> usage();

  /// 3–5 short results. Throws [WebSearchException] with a readable reason.
  Future<List<WebResult>> search(String query);
}

class UnavailableWebSearch implements WebSearch {
  const UnavailableWebSearch();
  @override
  bool get isReady => false;
  @override
  Future<(int, int)> usage() async => (0, 0);
  @override
  Future<List<WebResult>> search(String query) async =>
      throw const WebSearchException('Web search is not set up.');
}

/// Tavily (tavily.com): a search API made for AI assistants. Results come
/// with short excerpts, so whole pages are never downloaded.
///
/// Spending is kept low: at most [maxResults] results, "basic" depth, the
/// same question within 10 minutes is answered from memory, and at most
/// [dailyCap] searches per day.
class TavilySearch implements WebSearch {
  TavilySearch({
    required this.apiKey,
    http.Client Function()? httpClient,
    DateTime Function()? clock,
    this.maxResults = 4,
    this.dailyCap = 40,
  })  : _newHttp = httpClient ?? http.Client.new,
        _now = clock ?? DateTime.now;

  /// The user's Tavily key (null = not set).
  final String? Function() apiKey;
  final http.Client Function() _newHttp;
  final DateTime Function() _now;
  final int maxResults;
  final int dailyCap;

  static const endpoint = 'https://api.tavily.com/search';
  static const _cacheFor = Duration(minutes: 10);
  final Map<String, (DateTime, List<WebResult>)> _cache = {};

  @override
  bool get isReady => (apiKey() ?? '').isNotEmpty;

  String get _todayKey {
    final d = _now();
    return 'web.searches.${d.year}-${d.month}-${d.day}';
  }

  @override
  Future<(int, int)> usage() async {
    final p = await SharedPreferences.getInstance();
    return (p.getInt(_todayKey) ?? 0, dailyCap);
  }

  @override
  Future<List<WebResult>> search(String query) async {
    final q = query.trim();
    final key = apiKey();
    if (key == null || key.isEmpty) {
      throw const WebSearchException(
          'Web search needs a Tavily key: Settings → AI services → Web search.');
    }
    if (q.isEmpty) throw const WebSearchException('There is nothing to search for.');

    final cacheKey = q.toLowerCase();
    final hit = _cache[cacheKey];
    if (hit != null && _now().difference(hit.$1) < _cacheFor) return hit.$2;

    final prefs = await SharedPreferences.getInstance();
    final used = prefs.getInt(_todayKey) ?? 0;
    if (used >= dailyCap) {
      throw WebSearchException('Today\'s web search limit ($dailyCap) is reached, '
          'to keep your free allowance. It resets tomorrow.');
    }

    final client = _newHttp();
    final http.Response res;
    try {
      res = await client
          .post(
            Uri.parse(endpoint),
            headers: {'Authorization': 'Bearer $key', 'Content-Type': 'application/json'},
            body: jsonEncode({
              'query': q,
              'max_results': maxResults,
              'search_depth': 'basic',
              'include_answer': false,
              'include_raw_content': false,
              'include_images': false,
            }),
          )
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw const WebSearchException('The web search timed out.');
    } catch (_) {
      throw const WebSearchException('No internet connection, so I could not search the web.');
    } finally {
      client.close();
    }
    // Count the request (Tavily counts it too, even if it failed late).
    await prefs.setInt(_todayKey, used + 1);

    if (res.statusCode == 401 || res.statusCode == 403) {
      throw const WebSearchException('The Tavily key was rejected. Check it in AI services.');
    }
    if (res.statusCode == 429 || res.statusCode == 432 || res.statusCode == 433) {
      throw const WebSearchException(
          'Tavily\'s free search allowance is used up for now, so I could not search the web.');
    }
    if (res.statusCode != 200) {
      throw WebSearchException('The web search failed (error ${res.statusCode}).');
    }
    final List<WebResult> results;
    try {
      final json = jsonDecode(res.body) as Map;
      results = [
        for (final r in (json['results'] as List? ?? const []).take(maxResults))
          if (r is Map && r['url'] is String)
            WebResult(
              _clean(r['title'] as String? ?? r['url'] as String, 120),
              r['url'] as String,
              _clean(r['content'] as String? ?? '', 320),
            ),
      ];
    } catch (_) {
      throw const WebSearchException('The web search returned something unreadable.');
    }
    _cache[cacheKey] = (_now(), results);
    return results;
  }

  static String _clean(String s, int max) {
    final flat = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return flat.length > max ? '${flat.substring(0, max)}…' : flat;
  }
}
