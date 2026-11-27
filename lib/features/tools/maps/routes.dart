import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// A point on the map (the phone's location).
class GeoPoint {
  const GeoPoint(this.lat, this.lng);
  final double lat;
  final double lng;
}

/// Travel time from Google, with live traffic.
class RouteEstimate {
  const RouteEstimate({
    required this.seconds,
    required this.meters,
    required this.motorcycle,
    this.withoutTrafficSeconds,
  });

  /// With current traffic.
  final int seconds;
  final int meters;

  /// False when Google has no motorcycle routing here (a car estimate).
  final bool motorcycle;

  /// The same route on empty roads.
  final int? withoutTrafficSeconds;
}

class RoutesException implements Exception {
  const RoutesException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract interface class RoutesService {
  bool get isReady;

  /// (used today, daily limit).
  Future<(int, int)> usage();

  /// From [origin] (or the address [fromAddress]) to the address [to].
  Future<RouteEstimate> estimate({GeoPoint? origin, String? fromAddress, required String to});
}

class UnavailableRoutes implements RoutesService {
  const UnavailableRoutes();
  @override
  bool get isReady => false;
  @override
  Future<(int, int)> usage() async => (0, 0);
  @override
  Future<RouteEstimate> estimate({GeoPoint? origin, String? fromAddress, required String to}) =>
      throw const RoutesException('Travel times are not available here.');
}

/// Google Routes API (computeRoutes), traffic-aware. Personal use stays
/// inside Google's free monthly allowance; a daily cap guards against
/// surprises. Only the start point and destination are sent.
class GoogleRoutes implements RoutesService {
  GoogleRoutes({
    required this.apiKey,
    http.Client Function()? httpClient,
    DateTime Function()? clock,
    this.dailyCap = 60,
    this.region = 'PH',
  })  : _newHttp = httpClient ?? http.Client.new,
        _now = clock ?? DateTime.now;

  final String? Function() apiKey;
  final http.Client Function() _newHttp;
  final DateTime Function() _now;
  final int dailyCap;

  /// Helps Google read place names ("SM Seaside" in the Philippines).
  final String region;

  static const endpoint = 'https://routes.googleapis.com/directions/v2:computeRoutes';
  static const _fields = 'routes.duration,routes.staticDuration,routes.distanceMeters';

  @override
  bool get isReady => (apiKey() ?? '').isNotEmpty;

  String get _todayKey {
    final d = _now();
    return 'maps.routes.${d.year}-${d.month}-${d.day}';
  }

  @override
  Future<(int, int)> usage() async {
    final p = await SharedPreferences.getInstance();
    return (p.getInt(_todayKey) ?? 0, dailyCap);
  }

  @override
  Future<RouteEstimate> estimate({GeoPoint? origin, String? fromAddress, required String to}) async {
    final key = apiKey();
    if (key == null || key.isEmpty) {
      throw const RoutesException(
          'Travel times need a Google Maps key: Settings → AI services → Travel times.');
    }
    if (to.trim().isEmpty) throw const RoutesException('I need the place to go to.');
    final start = origin != null
        ? {'location': {'latLng': {'latitude': origin.lat, 'longitude': origin.lng}}}
        : {'address': fromAddress ?? ''};
    try {
      return await _ask(key, start, to.trim(), motorcycle: true);
    } on _NoMotorcycle {
      // Two-wheeler routing exists only in some countries.
      return _ask(key, start, to.trim(), motorcycle: false);
    }
  }

  Future<RouteEstimate> _ask(String key, Map<String, Object> start, String to,
      {required bool motorcycle}) async {
    final prefs = await SharedPreferences.getInstance();
    final used = prefs.getInt(_todayKey) ?? 0;
    if (used >= dailyCap) {
      throw RoutesException('Today\'s travel-time limit ($dailyCap) is reached, '
          'to stay inside Google\'s free allowance. It resets tomorrow.');
    }
    final client = _newHttp();
    final http.Response res;
    try {
      res = await client
          .post(
            Uri.parse(endpoint),
            headers: {
              'Content-Type': 'application/json',
              'X-Goog-Api-Key': key,
              'X-Goog-FieldMask': _fields,
            },
            body: jsonEncode({
              'origin': start,
              'destination': {'address': to},
              'travelMode': motorcycle ? 'TWO_WHEELER' : 'DRIVE',
              'routingPreference': 'TRAFFIC_AWARE',
              'regionCode': region,
              'units': 'METRIC',
            }),
          )
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw const RoutesException('Google Maps took too long to answer.');
    } catch (_) {
      throw const RoutesException('No internet connection, so I could not check the route.');
    } finally {
      client.close();
    }
    await prefs.setInt(_todayKey, used + 1);

    final detail = _detail(res.body);
    if (res.statusCode == 400 && motorcycle && detail.toLowerCase().contains('travel')) {
      throw const _NoMotorcycle();
    }
    if (res.statusCode == 403 || res.statusCode == 401) {
      throw RoutesException(detail.toLowerCase().contains('not been used') ||
              detail.toLowerCase().contains('disabled')
          ? 'The Routes API is not turned on for this Google key. Enable "Routes API" '
              'in Google Cloud Console, then try again.'
          : 'Google rejected the Maps key. Check it in AI services.');
    }
    if (res.statusCode == 429) {
      throw const RoutesException('Google Maps is limiting requests right now. Try again in a minute.');
    }
    if (res.statusCode != 200) {
      throw RoutesException('Google Maps could not plan that route (error ${res.statusCode}).');
    }
    try {
      final routes = (jsonDecode(res.body) as Map)['routes'] as List?;
      if (routes == null || routes.isEmpty) {
        if (motorcycle) throw const _NoMotorcycle();
        throw RoutesException('Google Maps found no route to "$to". Try a fuller name, '
            'like "SM Seaside City Cebu".');
      }
      final r = routes.first as Map;
      return RouteEstimate(
        seconds: _secs(r['duration']),
        meters: (r['distanceMeters'] as num?)?.toInt() ?? 0,
        withoutTrafficSeconds: r['staticDuration'] == null ? null : _secs(r['staticDuration']),
        motorcycle: motorcycle,
      );
    } on RoutesException {
      rethrow;
    } on _NoMotorcycle {
      rethrow;
    } catch (_) {
      throw const RoutesException('Google Maps returned something unreadable.');
    }
  }

  /// "1234s" -> 1234.
  static int _secs(Object? v) => int.tryParse('$v'.replaceAll('s', '')) ?? 0;

  static String _detail(String body) {
    try {
      final e = (jsonDecode(body) as Map)['error'] as Map?;
      return '${e?['message'] ?? ''}';
    } catch (_) {
      return '';
    }
  }
}

class _NoMotorcycle implements Exception {
  const _NoMotorcycle();
}

/// "24 min", "1 hr 5 min".
String formatMinutes(int seconds) {
  final m = (seconds / 60).round().clamp(1, 100000);
  if (m < 60) return '$m min';
  final h = m ~/ 60, r = m % 60;
  return r == 0 ? '$h hr' : '$h hr $r min';
}
