import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../core/permission_rationale.dart';
import '../maps/routes.dart';

/// An installed app RAPHAEL can open.
class PhoneApp {
  const PhoneApp(this.package, this.label);
  final String package;
  final String label;
}

/// A message notification showing on the phone right now.
class PhoneMessage {
  const PhoneMessage({
    required this.key,
    required this.package,
    required this.app,
    required this.title,
    required this.text,
    required this.time,
    required this.canReply,
  });

  final String key;
  final String package;

  /// App name, e.g. "Messenger".
  final String app;

  /// Sender or conversation, e.g. "Ana".
  final String title;
  final String text;
  final DateTime time;

  /// The notification has a Reply button RAPHAEL can use.
  final bool canReply;
}

/// One phone number of a contact.
class PhoneContact {
  const PhoneContact(this.id, this.name, this.number, this.label);
  final String id;
  final String name;
  final String number;

  /// "Mobile", "Home", "Work"...
  final String label;
}


/// Opening apps and reading/replying to message notifications (Android).
abstract interface class PhoneAccess {
  bool get isSupported;

  Future<List<PhoneApp>> apps();
  Future<bool> openApp(String package);

  /// The user allowed "Notification access" for RAPHAEL.
  Future<bool> hasNotificationAccess();
  Future<void> openNotificationSettings();

  /// Message notifications showing now, newest first. Null when the reader
  /// is not connected (access not allowed yet).
  Future<List<PhoneMessage>?> messages();

  /// Replies through a notification's own Reply button.
  Future<bool> reply(String key, String text);

  /// Sets an alarm in the Clock app at the next [hour]:[minute], or
  /// repeating on [days] (DateTime.monday..sunday). True when accepted.
  Future<bool> setAlarm(int hour, int minute, {String? label, List<int> days = const []});

  /// Opens the Clock app's alarm list.
  Future<bool> showAlarms();

  /// Asks Android for 'contacts' or 'call'; true when granted.
  Future<bool> requestPermission(String which);

  /// Phone numbers of contacts whose name contains [query]. Null without
  /// the Contacts permission.
  Future<List<PhoneContact>?> contacts(String query);

  /// Starts a phone call (needs the Phone permission).
  Future<bool> call(String number);

  /// Where the phone is now. Null without the Location permission or when
  /// Location is off.
  Future<GeoPoint?> location();

  /// Starts Google Maps navigation to [to] (motorcycle mode where offered).
  Future<bool> navigate(String to);
}

PhoneAccess createPhoneAccess() => !kIsWeb && defaultTargetPlatform == TargetPlatform.android
    ? AndroidPhoneAccess()
    : const UnsupportedPhoneAccess();

class AndroidPhoneAccess implements PhoneAccess {
  static const _channel = MethodChannel('raphael/phone');
  List<PhoneApp>? _apps;
  DateTime? _appsAt;

  @override
  bool get isSupported => true;

  @override
  Future<List<PhoneApp>> apps() async {
    // Installed apps rarely change; refresh every few minutes.
    if (_apps != null && DateTime.now().difference(_appsAt!) < const Duration(minutes: 5)) {
      return _apps!;
    }
    final raw = (await _call<List<Object?>>('apps') ?? const []).cast<Map<Object?, Object?>>();
    _apps = [for (final m in raw) PhoneApp(m['package']! as String, m['label']! as String)];
    _appsAt = DateTime.now();
    return _apps!;
  }

  /// Native call that never throws: a missing or failing channel counts
  /// as "not available".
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
  Future<bool> openApp(String package) async =>
      await _call<bool>('openApp', {'package': package}) ?? false;

  @override
  Future<bool> hasNotificationAccess() async => await _call<bool>('notificationAccess') ?? false;

  @override
  Future<void> openNotificationSettings() => _call<void>('openNotificationSettings');

  @override
  Future<List<PhoneMessage>?> messages() async {
    final list = await _call<List<Object?>>('notifications');
    if (list == null) return null;
    final raw = list.cast<Map<Object?, Object?>>();
    return [
      for (final m in raw)
        PhoneMessage(
          key: m['key']! as String,
          package: m['package']! as String,
          app: m['app'] as String? ?? '',
          title: m['title'] as String? ?? '',
          text: m['text'] as String? ?? '',
          time: DateTime.fromMillisecondsSinceEpoch((m['time'] as num?)?.toInt() ?? 0),
          canReply: m['canReply'] == true,
        ),
    ];
  }

  @override
  Future<bool> reply(String key, String text) async =>
      await _call<bool>('reply', {'key': key, 'text': text}) ?? false;

  @override
  Future<bool> setAlarm(int hour, int minute, {String? label, List<int> days = const []}) async =>
      await _call<bool>('setAlarm', {'hour': hour, 'minute': minute, 'label': label, 'days': days}) ?? false;

  @override
  Future<bool> showAlarms() async => await _call<bool>('showAlarms') ?? false;

  @override
  Future<bool> requestPermission(String which) async {
    if (await _call<bool>('hasPermission', {'which': which}) ?? false) return true;
    if (!await PermissionRationale.confirm(which)) return false;
    return await _call<bool>('requestPermission', {'which': which}) ?? false;
  }

  @override
  Future<List<PhoneContact>?> contacts(String query) async {
    final list = await _call<List<Object?>>('contacts', {'query': query});
    if (list == null) return null;
    return [
      for (final m in list.cast<Map<Object?, Object?>>())
        PhoneContact('${m['id']}', m['name'] as String? ?? '', m['number'] as String? ?? '',
            m['label'] as String? ?? 'Phone'),
    ];
  }

  @override
  Future<bool> call(String number) async => await _call<bool>('call', {'number': number}) ?? false;

  @override
  Future<GeoPoint?> location() async {
    final m = await _call<Map<Object?, Object?>>('location');
    final lat = m?['lat'], lng = m?['lng'];
    return lat is num && lng is num ? GeoPoint(lat.toDouble(), lng.toDouble()) : null;
  }

  @override
  Future<bool> navigate(String to) async => await _call<bool>('navigate', {'to': to}) ?? false;
}

class UnsupportedPhoneAccess implements PhoneAccess {
  const UnsupportedPhoneAccess();
  @override
  bool get isSupported => false;
  @override
  Future<List<PhoneApp>> apps() async => const [];
  @override
  Future<bool> openApp(String package) async => false;
  @override
  Future<bool> hasNotificationAccess() async => false;
  @override
  Future<void> openNotificationSettings() async {}
  @override
  Future<List<PhoneMessage>?> messages() async => null;
  @override
  Future<bool> reply(String key, String text) async => false;
  @override
  Future<bool> setAlarm(int hour, int minute, {String? label, List<int> days = const []}) async => false;
  @override
  Future<bool> showAlarms() async => false;
  @override
  Future<bool> requestPermission(String which) async => false;
  @override
  Future<List<PhoneContact>?> contacts(String query) async => null;
  @override
  Future<bool> call(String number) async => false;
  @override
  Future<GeoPoint?> location() async => null;
  @override
  Future<bool> navigate(String to) async => false;
}

/// Finds an app by what the user said ("messenger", "FB", "gmail").
PhoneApp? matchApp(String spoken, List<PhoneApp> apps) {
  String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  var q = norm(spoken).replaceAll(RegExp(r'^(the|my) '), '').replaceAll(RegExp(r' app$'), '');
  const aliases = {
    'fb': 'facebook',
    'messenger app': 'messenger',
    'yt': 'youtube',
    'ig': 'instagram',
    'email': 'gmail',
    'mail': 'gmail',
    'text messages': 'messages',
    'sms': 'messages',
    'maps': 'maps',
    'camera': 'camera',
  };
  q = aliases[q] ?? q;
  if (q.isEmpty) return null;
  // Well-known apps are matched by package only: Telegram's package is
  // org.telegram.messenger, which must not answer "Messenger".
  final known = knownApps[q];
  if (known != null) {
    for (final pkg in known) {
      final hit = apps.where((a) => a.package == pkg).firstOrNull;
      if (hit != null) return hit;
    }
    return null;
  }
  PhoneApp? best;
  var bestScore = 0;
  for (final a in apps) {
    final l = norm(a.label);
    final score = l == q
        ? 100
        : l.startsWith(q)
            ? 80 - (l.length - q.length).clamp(0, 30)
            : RegExp('\\b${RegExp.escape(q)}\\b').hasMatch(l)
                ? 60
                : a.package.toLowerCase().split('.').last == q.replaceAll(' ', '')
                    ? 40
                    : 0;
    if (score > bestScore) {
      best = a;
      bestScore = score;
    }
  }
  return best;
}

/// Packages of apps people name often.
const knownApps = <String, List<String>>{
  'messenger': ['com.facebook.orca', 'com.facebook.mlite'],
  'facebook': ['com.facebook.katana', 'com.facebook.lite'],
  'gmail': ['com.google.android.gm'],
  'whatsapp': ['com.whatsapp', 'com.whatsapp.w4b'],
  'telegram': ['org.telegram.messenger'],
  'viber': ['com.viber.voip'],
  'instagram': ['com.instagram.android'],
  'youtube': ['com.google.android.youtube'],
  'tiktok': ['com.zhiliaoapp.musically', 'com.ss.android.ugc.trill'],
};

/// SMS apps (phone makers ship their own).
const _smsApps = ['com.google.android.apps.messaging', 'com.samsung.android.messaging',
  'com.android.mms', 'com.vivo.message', 'com.oppo.mms', 'com.android.messaging'];

/// Messages from the app the user named ("messenger", "gmail", "email",
/// "texts"), or all of them for "messages"/"notifications"/null.
List<PhoneMessage> filterMessages(List<PhoneMessage> all, String? app) {
  final q = app?.toLowerCase().trim() ?? '';
  if (q.isEmpty || RegExp(r'^(all|my|new|unread)?\s*(messages?|notifications?)$').hasMatch(q)) return all;
  bool any(PhoneMessage m, List<String> words) =>
      words.any((w) => m.app.toLowerCase().contains(w) || m.package.toLowerCase().contains(w));
  if (RegExp(r'e-?mails?|mails?|inbox|gmail').hasMatch(q)) {
    return all.where((m) => any(m, const ['gmail', 'mail', 'outlook', '.gm'])).toList();
  }
  if (RegExp(r'^(texts?|sms|text messages)$').hasMatch(q)) {
    return all.where((m) => _smsApps.contains(m.package)).toList();
  }
  if (RegExp(r'^(fb|facebook) ?messenger$|^messenger$').hasMatch(q)) {
    // Without the Messenger app, Facebook itself shows chat notifications.
    const pkgs = ['com.facebook.orca', 'com.facebook.mlite', 'com.facebook.katana', 'com.facebook.lite'];
    return all.where((m) => pkgs.contains(m.package)).toList();
  }
  final word = q.replaceAll(RegExp(r'\s*(app|messages?)$'), '');
  final known = knownApps[word];
  if (known != null) return all.where((m) => known.contains(m.package)).toList();
  return all.where((m) => any(m, [word])).toList();
}
