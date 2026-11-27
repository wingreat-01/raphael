import 'package:flutter/material.dart';

import '../maps/routes.dart';
import 'tool.dart';

const _locationHelp = 'RAPHAEL needs your location to know where you are starting from. '
    'Allow Location when Android asks, or in Settings → Apps → RAPHAEL → Permissions.';

/// Starts Google Maps turn-by-turn navigation (motorcycle mode where Google
/// offers it). Opening Maps changes nothing, so it runs at once.
class NavigateTool extends RaphaelTool {
  const NavigateTool();
  @override
  String get name => 'navigate_to';
  @override
  String get description =>
      'Start Google Maps navigation to a place (route / directions / take me to). '
      'args: to (place or address, e.g. "SM Seaside Cebu" or "nearest gas station")';
  @override
  String get title => 'Navigation';
  @override
  IconData get icon => Icons.navigation_rounded;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final to = RaphaelTool.need(a, 'to', 'where to go');
    return ToolPlan({'to': to}, to);
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    if (!ctx.phone.isSupported) throw const ToolFailure('Navigation works in the Android app.');
    if (!await ctx.phone.navigate(a['to']!)) {
      throw const ToolFailure('Google Maps could not be opened. Is it installed?');
    }
    return ToolOutput('Starting Google Maps navigation to ${a['to']}.');
  }
}

/// How long the ride takes, with live traffic (Google Routes).
class TravelTimeTool extends RaphaelTool {
  const TravelTimeTool();
  @override
  String get name => 'travel_time';
  @override
  String get description =>
      'How long it takes to get somewhere from here (or from a given place), with '
      'current traffic. args: to, from (optional, only if the user names a start)';
  @override
  String get title => 'Travel time';
  @override
  bool get personalOnly => true;
  @override
  IconData get icon => Icons.timer_outlined;

  @override
  ToolPlan prepare(Map<String, String> a, ToolContext ctx) {
    final to = RaphaelTool.need(a, 'to', 'where you are going');
    final from = RaphaelTool.opt(a, 'from');
    return ToolPlan({'to': to, 'from': ?from}, from == null ? 'To $to' : '$from → $to');
  }

  @override
  Future<ToolOutput> run(Map<String, String> a, ToolContext ctx) async {
    if (!ctx.routes.isReady) {
      throw const ToolFailure(
          'Travel times need a Google Maps key: Settings → AI services → Travel times.');
    }
    final from = a['from'];
    GeoPoint? here;
    if (from == null) {
      if (!ctx.phone.isSupported) throw const ToolFailure('Say where you are starting from.');
      here = await ctx.phone.location();
      if (here == null) {
        if (!await ctx.phone.requestPermission('location')) throw const ToolFailure(_locationHelp);
        here = await ctx.phone.location();
      }
      if (here == null) {
        throw const ToolFailure('I could not get your location. Turn on Location (GPS) and try again.');
      }
    }
    final RouteEstimate r;
    try {
      r = await ctx.routes.estimate(origin: here, fromAddress: from, to: a['to']!);
    } on RoutesException catch (e) {
      throw ToolFailure(e.message);
    }
    final km = (r.meters / 1000).toStringAsFixed(r.meters < 10000 ? 1 : 0);
    final how = r.motorcycle ? 'by motorcycle' : 'by car (Google has no motorcycle routing here)';
    final calm = r.withoutTrafficSeconds;
    final traffic = calm != null && r.seconds - calm >= 180
        ? ' with current traffic (${formatMinutes(calm)} without traffic)'
        : ' with current traffic';
    return ToolOutput('About ${formatMinutes(r.seconds)} to ${a['to']} ($km km) $how$traffic.');
  }
}
