import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../core/permission_rationale.dart';

/// An event from the phone's calendar (Google Calendar and others).
class PhoneEvent {
  const PhoneEvent({
    required this.title,
    required this.start,
    required this.end,
    required this.allDay,
    this.location,
    this.calendar,
  });
  final String title;
  final DateTime start;
  final DateTime end;
  final bool allDay;
  final String? location;
  final String? calendar;
}

/// The phone's calendars (Android calendar provider).
abstract interface class PhoneCalendarAccess {
  bool get isSupported;
  Future<bool> hasPermission();

  /// Shows Android's permission prompt. True when allowed.
  Future<bool> requestPermission();

  /// Events overlapping [from]..[to]; null without permission.
  Future<List<PhoneEvent>?> events(DateTime from, DateTime to);

  /// Adds an event; returns the calendar's name, or null if it failed.
  Future<String?> addEvent(String title, DateTime start, DateTime end, {String? location});
}

PhoneCalendarAccess createPhoneCalendar() =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? AndroidPhoneCalendar()
        : const UnsupportedPhoneCalendar();

class AndroidPhoneCalendar implements PhoneCalendarAccess {
  static const _channel = MethodChannel('raphael/calendar');

  static Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  bool get isSupported => true;

  @override
  Future<bool> hasPermission() async => await _call<bool>('hasPermission') ?? false;

  @override
  Future<bool> requestPermission() async {
    if (await hasPermission()) return true;
    if (!await PermissionRationale.confirm('calendar')) return false;
    return await _call<bool>('requestPermission') ?? false;
  }

  @override
  Future<List<PhoneEvent>?> events(DateTime from, DateTime to) async {
    final raw = await _call<List<Object?>>('events', {
      'start': from.millisecondsSinceEpoch,
      'end': to.millisecondsSinceEpoch,
    });
    if (raw == null) return null;
    return [
      for (final e in raw.cast<Map<Object?, Object?>>())
        () {
          final allDay = e['allDay'] == true;
          DateTime at(Object? ms) {
            final t = DateTime.fromMillisecondsSinceEpoch((ms as num).toInt(), isUtc: true);
            // All-day events are stored as UTC midnight: keep the date.
            return allDay ? DateTime(t.year, t.month, t.day) : t.toLocal();
          }

          return PhoneEvent(
            title: e['title'] as String? ?? '(No title)',
            start: at(e['start']),
            end: at(e['end']),
            allDay: allDay,
            location: e['location'] as String?,
            calendar: e['calendar'] as String?,
          );
        }(),
    ];
  }

  @override
  Future<String?> addEvent(String title, DateTime start, DateTime end, {String? location}) =>
      _call<String>('insert', {
        'title': title,
        'start': start.millisecondsSinceEpoch,
        'end': end.millisecondsSinceEpoch,
        'allDay': false,
        'location': ?location,
      });
}

class UnsupportedPhoneCalendar implements PhoneCalendarAccess {
  const UnsupportedPhoneCalendar();
  @override
  bool get isSupported => false;
  @override
  Future<bool> hasPermission() async => false;
  @override
  Future<bool> requestPermission() async => false;
  @override
  Future<List<PhoneEvent>?> events(DateTime from, DateTime to) async => null;
  @override
  Future<String?> addEvent(String title, DateTime start, DateTime end, {String? location}) async =>
      null;
}
