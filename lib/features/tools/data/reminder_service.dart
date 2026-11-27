import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'reminder_voice.dart';
import 'tools_repository.dart';

class ReminderException implements Exception {
  const ReminderException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// How a reminder will be delivered.
enum ReminderDelivery {
  /// System notification at the exact time (Android, exact alarms allowed).
  exact,

  /// System notification; Android may delay it by some minutes.
  inexact,

  /// In-app alert, only while RAPHAEL is open (web).
  inApp,
}

/// Shows reminders to the user at the right time.
abstract interface class ReminderNotifier {
  /// [soundUri]: a recording of RAPHAEL speaking the reminder, played as
  /// the notification sound (null = the normal sound).
  Future<ReminderDelivery> schedule(int id, String text, DateTime when, {String? soundUri});
  Future<void> cancel(int id);

  /// After a reminder has gone off: drop what only it needed.
  Future<void> forget(int id);
}

/// Android system notifications via flutter_local_notifications.
class SystemReminderNotifier implements ReminderNotifier {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  Future<void> _init() async {
    if (_ready) return;
    tzdata.initializeTimeZones();
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    _ready = true;
  }

  /// Opens Android's "Alarms & reminders" setting so reminders can be exact.
  Future<void> requestExactAlarms() async {
    await _init();
    await _android?.requestExactAlarmsPermission();
  }

  static String _voiceChannel(int id) => 'raphael_voice_$id';

  @override
  Future<ReminderDelivery> schedule(int id, String text, DateTime when, {String? soundUri}) async {
    await _init();
    final android = _android;
    if (android == null) {
      throw const ReminderException('System notifications are not available here.');
    }
    final allowed = await android.requestNotificationsPermission() ?? true;
    if (!allowed) {
      throw const ReminderException(
        'Notifications are turned off for RAPHAEL. Allow them in Android '
        'Settings → Apps → RAPHAEL → Notifications, then try again.',
      );
    }
    final exact = await android.canScheduleExactNotifications() ?? false;
    await _plugin.zonedSchedule(
      id: id,
      title: 'Reminder',
      body: text,
      // Same instant in UTC: one-shot reminders do not depend on time zones.
      scheduledDate: tz.TZDateTime.from(when, tz.UTC),
      notificationDetails: NotificationDetails(
        android: soundUri == null
            ? const AndroidNotificationDetails(
                'raphael_reminders',
                'Reminders',
                channelDescription: 'Reminders you asked RAPHAEL to set',
                importance: Importance.high,
                priority: Priority.high,
              )
            // Android fixes a sound per channel: one channel per spoken
            // reminder, deleted after it has gone off (see forget).
            : AndroidNotificationDetails(
                _voiceChannel(id),
                'Spoken reminder',
                channelDescription: 'RAPHAEL speaks this reminder',
                importance: Importance.high,
                priority: Priority.high,
                playSound: true,
                sound: UriAndroidNotificationSound(soundUri),
              ),
      ),
      androidScheduleMode: exact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
    );
    return exact ? ReminderDelivery.exact : ReminderDelivery.inexact;
  }

  @override
  Future<void> cancel(int id) async {
    await _init();
    await _plugin.cancel(id: id);
  }

  @override
  Future<void> forget(int id) async {
    await _init();
    try {
      await _android?.deleteNotificationChannel(channelId: _voiceChannel(id));
    } catch (_) {}
  }
}

/// In-app reminders (web, or anywhere without system notifications):
/// timers fire while the app is open and are announced on [due].
class InAppReminderNotifier implements ReminderNotifier {
  final _timers = <int, Timer>{};
  final _due = StreamController<(int, String)>.broadcast();

  Stream<(int, String)> get due => _due.stream;

  @override
  Future<ReminderDelivery> schedule(int id, String text, DateTime when, {String? soundUri}) async {
    _timers[id]?.cancel();
    final wait = when.difference(DateTime.now());
    _timers[id] = Timer(wait.isNegative ? Duration.zero : wait, () {
      _timers.remove(id);
      if (!_due.isClosed) _due.add((id, text));
    });
    return ReminderDelivery.inApp;
  }

  @override
  Future<void> cancel(int id) async => _timers.remove(id)?.cancel();

  @override
  Future<void> forget(int id) async {}

  void dispose() {
    for (final t in _timers.values) {
      t.cancel();
    }
    _due.close();
  }
}

/// Creates, delivers and cancels reminders, keeping storage and the
/// notification system consistent.
class ReminderService {
  ReminderService(this.repo, this.notifier, {this.inApp, this.voice, DateTime Function()? clock})
      : _now = clock ?? DateTime.now;

  /// Records spoken reminders (null = normal notification sound).
  final ReminderVoice? voice;

  final DateTime Function() _now;

  final ToolsRepository repo;
  final ReminderNotifier notifier;

  /// Announces in-app reminders (web); null on Android.
  final InAppReminderNotifier? inApp;

  /// Restores state on startup: past reminders are marked done; in-app
  /// timers are re-armed (system notifications survive on their own).
  Future<void> restore() async {
    final now = _now();
    for (final r in await repo.reminders()) {
      if (r.dueAt.isBefore(now)) {
        await repo.setReminderStatus(r.id, ReminderStatus.done);
        await _forget(r.id);
      } else if (inApp != null) {
        await inApp!.schedule(r.id, r.text_, r.dueAt);
      }
    }
  }

  /// Stores and schedules a reminder. Throws [ReminderException] (and
  /// stores nothing) if it cannot be delivered. [spoken]: RAPHAEL's voice
  /// will say it (a voice is downloaded).
  Future<(ReminderRow, ReminderDelivery, {bool spoken})> create(String text, DateTime when) async {
    if (!when.isAfter(_now())) {
      throw const ReminderException('That time has already passed.');
    }
    final row = await repo.addReminder(text, when, 'pending');
    // Recording must never hold up the reminder: fall back to the normal
    // sound if it takes too long.
    final sound = await voice
        ?.record(row.id, text)
        .timeout(const Duration(seconds: 15), onTimeout: () => null);
    try {
      final delivery = await notifier.schedule(row.id, text, when, soundUri: sound);
      await repo.setReminderDelivery(row.id, delivery.name);
      return (row, delivery, spoken: sound != null);
    } catch (e) {
      await repo.deleteReminder(row.id);
      if (sound != null) await voice?.remove(row.id);
      if (e is ReminderException) rethrow;
      throw ReminderException('The reminder could not be scheduled: $e');
    }
  }

  Future<void> cancel(int id) async {
    await notifier.cancel(id);
    await repo.setReminderStatus(id, ReminderStatus.cancelled);
    await _forget(id);
  }

  Future<void> _forget(int id) async {
    await notifier.forget(id);
    await voice?.remove(id);
  }

  Future<void> markDone(int id) async {
    await notifier.cancel(id);
    await repo.setReminderStatus(id, ReminderStatus.done);
  }
}

/// Picks the right notifier for the platform.
ReminderNotifier platformReminderNotifier(InAppReminderNotifier inApp) =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? SystemReminderNotifier()
        : inApp;
