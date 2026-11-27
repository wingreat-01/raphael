// Google Maps: navigation hand-off and traffic-aware travel times.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:raphael/features/tools/core/tool_planner.dart';
import 'package:raphael/features/tools/maps/routes.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Google Routes client', () {
    late List<Map<String, dynamic>> sent;
    late List<Map<String, String>> headers;
    late http.Response Function(Map<String, dynamic> body) reply;

    GoogleRoutes routes({int cap = 60, String? key = 'AIza-test'}) => GoogleRoutes(
          apiKey: () => key,
          dailyCap: cap,
          httpClient: () => MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            sent.add(body);
            headers.add(req.headers);
            return reply(body);
          }),
        );

    http.Response ok({int secs = 1440, int calm = 1080, int meters = 12300}) => http.Response(
        jsonEncode({
          'routes': [
            {'duration': '${secs}s', 'staticDuration': '${calm}s', 'distanceMeters': meters},
          ],
        }),
        200);

    setUp(() {
      sent = [];
      headers = [];
      reply = (_) => ok();
    });

    test('asks for a traffic-aware motorcycle route from where you are', () async {
      final r = await routes().estimate(origin: const GeoPoint(10.33, 123.9), to: 'SM Seaside Cebu');
      final b = sent.single;
      expect(b['travelMode'], 'TWO_WHEELER');
      expect(b['routingPreference'], 'TRAFFIC_AWARE');
      expect(b['origin']['location']['latLng']['latitude'], 10.33);
      expect(b['destination'], {'address': 'SM Seaside Cebu'});
      expect(headers.single['X-Goog-Api-Key'], 'AIza-test');
      expect(headers.single['X-Goog-FieldMask'], contains('routes.duration'));
      expect(r.seconds, 1440);
      expect(r.withoutTrafficSeconds, 1080);
      expect(r.meters, 12300);
      expect(r.motorcycle, isTrue);
    });

    test('falls back to a car estimate where Google has no motorcycle routing', () async {
      reply = (b) => b['travelMode'] == 'TWO_WHEELER'
          ? http.Response('{"error":{"message":"Travel mode TWO_WHEELER is not supported"}}', 400)
          : ok();
      final r = await routes().estimate(origin: const GeoPoint(1, 2), to: 'X');
      expect(sent.map((b) => b['travelMode']), ['TWO_WHEELER', 'DRIVE']);
      expect(r.motorcycle, isFalse);
    });

    test('errors explain what to do', () async {
      reply = (_) => http.Response(
          '{"error":{"message":"Routes API has not been used in project 1 before or it is disabled"}}', 403);
      await expectLater(routes().estimate(to: 'X', fromAddress: 'Y'),
          throwsA(isA<RoutesException>().having((e) => e.message, 'm', contains('Enable "Routes API"'))));
      reply = (_) => http.Response('{"error":{"message":"API key not valid"}}', 400);
      await expectLater(routes().estimate(to: 'X', fromAddress: 'Y'),
          throwsA(isA<RoutesException>().having((e) => e.message, 'm', contains('error 400'))));
      await expectLater(routes(key: null).estimate(to: 'X', fromAddress: 'Y'),
          throwsA(isA<RoutesException>().having((e) => e.message, 'm', contains('Google Maps key'))));
      final offline = GoogleRoutes(
        apiKey: () => 'k',
        httpClient: () => MockClient((_) => throw const SocketException('offline')),
      );
      await expectLater(offline.estimate(to: 'X', fromAddress: 'Y'),
          throwsA(isA<RoutesException>().having((e) => e.message, 'm', contains('No internet'))));
    });

    test('a daily cap keeps use inside the free allowance', () async {
      final r = routes(cap: 1);
      await r.estimate(to: 'A', fromAddress: 'B');
      await expectLater(r.estimate(to: 'C', fromAddress: 'D'),
          throwsA(isA<RoutesException>().having((e) => e.message, 'm', contains('limit'))));
      expect(sent, hasLength(1));
      expect((await r.usage()).$1, 1);
    });
  });

  test('minutes read naturally', () {
    expect(formatMinutes(1440), '24 min');
    expect(formatMinutes(20), '1 min');
    expect(formatMinutes(3900), '1 hr 5 min');
    expect(formatMinutes(7200), '2 hr');
  });

  test('route and travel-time questions reach the router', () {
    for (final m in [
      'Take me to SM Seaside',
      'How many minutes to Ayala Center?',
      'navigate to the airport',
      'how far is IT Park from here',
    ]) {
      expect(LlmToolPlanner.mightNeedTool(m), isTrue, reason: m);
    }
  });
}
