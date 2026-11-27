import 'package:flutter/material.dart';

import '../web/web_search.dart';
import 'tool.dart';

/// Searches the internet for current information (news, prices, weather,
/// scores, releases) or when the user asks to search. Never for general
/// knowledge: the model answers that itself.
class WebSearchTool extends RaphaelTool {
  const WebSearchTool();
  @override
  String get name => 'web_search';
  @override
  String get description =>
      'Search the internet for CURRENT information only: news, prices, weather, scores, '
      'releases, or when the user asks to search/look something up. args: query';
  @override
  String get title => 'Web search';
  @override
  IconData get icon => Icons.travel_explore_rounded;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final q = RaphaelTool.need(a, 'query', 'what to search for');
    return ToolPlan({'query': q}, q);
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    final List<WebResult> results;
    try {
      results = await ctx.web.search(a['query']!);
    } on WebSearchException catch (e) {
      throw ToolFailure(e.message);
    }
    if (results.isEmpty) {
      throw ToolFailure('The web search found nothing for "${a['query']}".');
    }
    final text = [
      for (final (i, r) in results.indexed) '${i + 1}. [${r.title}](${r.url}): ${r.snippet}',
    ].join('\n');
    return ToolOutput(text, explain: true, guidance: guidance(a['query']!));
  }

  /// How the model must use the results.
  static String guidance(String query) =>
      'You just searched the internet for "$query". These are the only web results; '
      'they are current. Answer the user from them in a few sentences of your own '
      '(do not copy them out, do not list every result). Say when results disagree or '
      'may be outdated, and do not add facts that are not in them. You may point to a '
      'result by its number, like [2]. Do not write a sources list, links or URLs: '
      'RAPHAEL shows the numbered source links under your answer.';

  /// The numbered results stored on the card, as (title, url).
  static List<(String, String)> sources(String? result) => [
        for (final m in _line.allMatches(result ?? '')) (m[1]!, m[2]!),
      ];
  static final _line = RegExp(r'^\d+\. \[(.*)\]\((\S+?)\):', multiLine: true);

  /// "www.rappler.com/..." -> "rappler.com"
  static String site(String url) {
    final host = Uri.tryParse(url)?.host ?? '';
    return host.startsWith('www.') ? host.substring(4) : (host.isEmpty ? url : host);
  }

  /// Removes a sources list the model wrote anyway (the chips show them).
  static String withoutSourcesList(String text) {
    final m = RegExp(r'\n\s*(\*\*)?(#+\s*)?Sources?(\*\*)?\s*(:|\n|$)', caseSensitive: false)
        .firstMatch(text);
    return m == null ? text : text.substring(0, m.start).trimRight();
  }
}
