import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Pesos per US dollar on a given day.
class UsdRate {
  const UsdRate(this.pesos, this.day, {this.fresh = true});
  final double pesos;
  final DateTime day;

  /// False when the internet was unavailable and the last saved rate is used.
  final bool fresh;
}

class RateException implements Exception {
  const RateException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract interface class ExchangeRates {
  Future<UsdRate> usdToPhp();
}

class UnavailableRates implements ExchangeRates {
  const UnavailableRates();
  @override
  Future<UsdRate> usdToPhp() async =>
      throw const RateException('Dollar amounts need the exchange rate, which is not available here.');
}

/// Free daily rates, no key: Frankfurter (European Central Bank data), then
/// open.er-api.com if that fails. Fetched at most once a day; the last rate
/// is kept for when the phone is offline.
class LiveExchangeRates implements ExchangeRates {
  LiveExchangeRates({http.Client Function()? httpClient, DateTime Function()? clock})
      : _newHttp = httpClient ?? http.Client.new,
        _now = clock ?? DateTime.now;

  final http.Client Function() _newHttp;
  final DateTime Function() _now;
  static const _key = 'fx.usdphp'; // "rate|yyyy-mm-dd"

  static const sources = [
    'https://api.frankfurter.app/latest?from=USD&to=PHP',
    'https://open.er-api.com/v6/latest/USD',
  ];

  @override
  Future<UsdRate> usdToPhp() async {
    final prefs = await SharedPreferences.getInstance();
    final now = _now();
    final today = DateTime(now.year, now.month, now.day);
    final saved = _parse(prefs.getString(_key));
    if (saved != null && saved.day == today) return saved;

    final client = _newHttp();
    try {
      for (final url in sources) {
        try {
          final res = await client.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
          if (res.statusCode != 200) continue;
          final rates = (jsonDecode(res.body) as Map)['rates'] as Map?;
          final php = (rates?['PHP'] as num?)?.toDouble();
          if (php == null || php < 10 || php > 200) continue; // not a sane rate
          await prefs.setString(_key, '$php|${today.toIso8601String().substring(0, 10)}');
          return UsdRate(php, today);
        } catch (_) {
          // Try the next source.
        }
      }
    } finally {
      client.close();
    }
    if (saved != null) return UsdRate(saved.pesos, saved.day, fresh: false);
    throw const RateException('I could not get today\'s dollar rate (no internet). '
        'Say the amount in pesos, or try again when you are online.');
  }

  static UsdRate? _parse(String? s) {
    final parts = s?.split('|');
    if (parts == null || parts.length != 2) return null;
    final rate = double.tryParse(parts[0]);
    final day = DateTime.tryParse(parts[1]);
    return rate == null || day == null ? null : UsdRate(rate, day);
  }
}
