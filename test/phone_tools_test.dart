// Opening apps and reading/replying to message notifications.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raphael/features/ai/ai_responder.dart';
import 'package:raphael/features/chat/chat_models.dart';
import 'package:raphael/features/chat/data/chat_database.dart';
import 'package:raphael/features/chat/data/chat_repository.dart';
import 'package:raphael/features/tools/core/phone_tools.dart';
import 'package:raphael/features/tools/core/tool.dart';
import 'package:raphael/features/tools/core/tool_agent.dart';
import 'package:raphael/features/tools/core/tool_planner.dart';
import 'package:raphael/features/tools/core/tools_catalog.dart';
import 'package:raphael/features/tools/data/reminder_service.dart';
import 'package:raphael/features/tools/data/tools_repository.dart';
import 'package:raphael/features/tools/maps/routes.dart';
import 'package:raphael/features/tools/phone/phone_access.dart';

import 'support/fakes.dart';

class FakePhone implements PhoneAccess {
  bool access = true;
  final opened = <String>[];
  final replies = <(String, String)>[];
  List<PhoneMessage> shown = [];

  static const installed = [
    PhoneApp('com.facebook.orca', 'Messenger'),
    PhoneApp('com.facebook.katana', 'Facebook'),
    PhoneApp('com.google.android.gm', 'Gmail'),
    PhoneApp('com.google.android.youtube', 'YouTube'),
    PhoneApp('com.vivo.message', 'Messages'),
  ];

  @override
  bool get isSupported => true;
  @override
  Future<List<PhoneApp>> apps() async => installed;
  @override
  Future<bool> openApp(String package) async {
    opened.add(package);
    return true;
  }

  @override
  Future<bool> hasNotificationAccess() async => access;
  @override
  Future<void> openNotificationSettings() async {}
  @override
  Future<List<PhoneMessage>?> messages() async => access ? shown : null;
  @override
  Future<bool> reply(String key, String text) async {
    replies.add((key, text));
    return true;
  }

  final alarms = <(int, int, String?, String)>[];
  bool alarmOk = true;
  @override
  Future<bool> setAlarm(int hour, int minute, {String? label, List<int> days = const []}) async {
    if (alarmOk) alarms.add((hour, minute, label, days.join(',')));
    return alarmOk;
  }

  @override
  Future<bool> showAlarms() async => true;

  bool contactsAllowed = true, callAllowed = true;
  final asked = <String>[];
  final called = <String>[];
  List<PhoneContact> book = const [
    PhoneContact('1', 'Mama', '+63 917 111 2222', 'Mobile'),
    PhoneContact('1', 'Mama', '09171112222', 'Mobile'),
    PhoneContact('2', 'Ana Cruz', '0918 333 4444', 'Mobile'),
    PhoneContact('2', 'Ana Cruz', '02 8555 6666', 'Work'),
    PhoneContact('3', 'Ana Reyes', '0919 777 8888', 'Mobile'),
    PhoneContact('4', 'Juliana', '0920 000 1111', 'Mobile'),
  ];
  @override
  Future<bool> requestPermission(String which) async {
    asked.add(which);
    return which == 'contacts' ? contactsAllowed : callAllowed;
  }

  @override
  Future<List<PhoneContact>?> contacts(String query) async => contactsAllowed
      ? book.where((c) => c.name.toLowerCase().contains(query.split(' ').first)).toList()
      : null;

  @override
  Future<bool> call(String number) async {
    called.add(number);
    return true;
  }

  GeoPoint? here = const GeoPoint(10.33, 123.9);
  bool locationAllowed = true;
  final navigated = <String>[];
  @override
  Future<GeoPoint?> location() async => locationAllowed ? here : null;
  @override
  Future<bool> navigate(String to) async {
    navigated.add(to);
    return true;
  }
}

PhoneMessage msg(String key, String pkg, String app, String title, String text,
        {bool canReply = true, int minutesAgo = 5}) =>
    PhoneMessage(
      key: key,
      package: pkg,
      app: app,
      title: title,
      text: text,
      time: DateTime(2026, 11, 13, 15, 0).subtract(Duration(minutes: minutesAgo)),
      canReply: canReply,
    );

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late ChatDatabase db;
  late FakePhone phone;
  late ToolAgent agent;
  late FakeToolPlanner planner;

  setUp(() {
    db = ChatDatabase(NativeDatabase.memory());
    final repo = ToolsRepository(db);
    phone = FakePhone()
      ..shown = [
        msg('m1', 'com.facebook.orca', 'Messenger', 'Ana', 'Ana: are you coming tonight?'),
        msg('g1', 'com.google.android.gm', 'Gmail', 'Lazada', 'Your order has shipped',
            canReply: false, minutesAgo: 90),
        msg('s1', 'com.vivo.message', 'Messages', 'Mama', 'Call me when you can', minutesAgo: 2),
      ];
    planner = FakeToolPlanner();
    agent = ToolAgent(
      tools: allTools,
      planner: planner,
      context: ToolContext(
        repo: repo,
        reminders: ReminderService(repo, FakeReminderNotifier()),
        searchChats: DriftChatRepository(db).search,
        summarize: (t) async => t,
        pickDocument: () async => null,
        saveFile: (_, _) async => null,
        phone: phone,
        clock: () => DateTime(2026, 11, 13, 15, 0),
      ),
    );
  });
  tearDown(() => db.close());

  Future<ToolOutcome?> run(String message, String tool, Map<String, String> args) {
    planner.next = ToolRequest(tool, args);
    return agent.handle(message);
  }

  group('planner shortcuts (no AI call)', () {
    final p = LlmToolPlanner(keylessAi(), allTools);

    test('"open X" opens an app', () async {
      for (final (said, app) in [
        ('Open Messenger', 'Messenger'),
        ('Raphael, please launch the YouTube app', 'YouTube'),
        ('open gmail', 'gmail'),
      ]) {
        final r = await p.plan(said);
        expect(r?.tool, 'open_app', reason: said);
        expect(r?.args['app'], app, reason: said);
      }
    });

    test('"open a document" / "open my notes" are not apps', () async {
      for (final said in ['Open a document for me', 'open my notes']) {
        expect((await p.plan(said))?.tool, isNot('open_app'), reason: said);
      }
    });

    test('"check my gmail", "any new messages?" read notifications', () async {
      final gmail = await p.plan('Check my Gmail');
      expect(gmail?.tool, 'read_notifications');
      expect(gmail?.args['app'], 'gmail');
      final messenger = await p.plan('check my messenger');
      expect(messenger?.args['app'], 'messenger');
      final all = await p.plan('Any new messages?');
      expect(all?.tool, 'read_notifications');
      expect(all?.args, isEmpty);
    });
  });

  group('alarms', () {
    // "Ask before acting" off, as on the phone.
    late ToolAgent direct;
    setUp(() => direct = ToolAgent(
          tools: allTools,
          planner: planner,
          context: agent.context,
          askBeforeActing: () => false,
        ));
    Future<ToolOutcome?> alarm(String said, Map<String, String> args) {
      planner.next = ToolRequest('set_alarm', args);
      return direct.handle(said);
    }

    test('sets a real Clock alarm right away', () async {
      final o = await alarm('Wake me up at 5:30am', {'when': '5:30am'});
      expect(o!.record.status, ToolCallStatus.done);
      expect(phone.alarms.single, (5, 30, null, ''));
      expect(o.record.detail, contains('5:30 AM'));
      expect(o.record.detail, contains('Tomorrow'));
      expect(o.record.result, contains('Clock app'));
    });

    test('repeating, with a label', () async {
      final o = await alarm('alarm 7am weekdays called Gym', {'when': '7am', 'repeat': 'weekdays', 'text': 'Gym'});
      expect(phone.alarms.single, (7, 0, 'Gym', '1,2,3,4,5'));
      expect(o!.record.detail, '7:00 AM · weekdays · Gym');
    });

    test('in 20 minutes', () async {
      await alarm('alarm in 20 minutes', {'when': 'in 20 minutes'});
      expect(phone.alarms.single, (15, 20, null, ''));
    });

    test('a date beyond 24 hours is refused honestly, nothing set', () async {
      final o = await alarm('alarm on November 20 at 6am', {'when': 'November 20 6am'});
      expect(o!.record.status, ToolCallStatus.failed);
      expect(o.record.result, contains('reminder'));
      expect(phone.alarms, isEmpty);
    });

    test('a Clock app that refuses is reported as not set', () async {
      phone.alarmOk = false;
      final o = await alarm('alarm 6am', {'when': '6am'});
      expect(o!.record.status, ToolCallStatus.failed);
      expect(o.record.result, contains('No alarm was set'));
    });

    test('still waits for Confirm when "Ask before acting" is on', () async {
      planner.next = const ToolRequest('set_alarm', {'when': '6am'});
      final o = await agent.handle('alarm 6am');
      expect(o!.record.status, ToolCallStatus.pending);
      expect(phone.alarms, isEmpty);
    });

    test('repeat days are understood', () {
      expect(parseRepeatDays('every day'), [1, 2, 3, 4, 5, 6, 7]);
      expect(parseRepeatDays('weekends'), [6, 7]);
      expect(parseRepeatDays('mon, wed and friday'), [1, 3, 5]);
      expect(parseRepeatDays(null), isEmpty);
    });

    test('alarm words reach the router', () {
      for (final m in ['Wake me up at 5', 'set an alarm for 6', 'Delete my alarms']) {
        expect(LlmToolPlanner.mightNeedTool(m), isTrue, reason: m);
      }
    });
  });

  group('calls', () {
    late ToolAgent direct;
    setUp(() => direct = ToolAgent(
          tools: allTools,
          planner: planner,
          context: agent.context,
          askBeforeActing: () => false, // even so, calls wait for Call
        ));
    Future<ToolOutcome?> call(String said, String to) {
      planner.next = ToolRequest('call_contact', {'to': to});
      return direct.handle(said);
    }

    test('finds the contact, shows the number, waits for Confirm', () async {
      final o = await call('Call Mama', 'Mama');
      expect(o!.record.status, ToolCallStatus.pending);
      expect(o.record.detail, 'Mama · Mobile +63 917 111 2222', reason: 'duplicate number merged');
      expect(phone.called, isEmpty);
      final done = await direct.execute(o.record);
      expect(done.record.status, ToolCallStatus.done);
      expect(phone.called, ['+63 917 111 2222']);
      expect(phone.asked, contains('call'));
    });

    test('the number never reaches the AI', () async {
      final o = await call('Call Mama', 'Mama');
      final fact = AiResponder.toolFact(o!.record);
      expect(fact, contains('Mama'));
      expect(fact, isNot(contains('917')));
    });

    test('two people with the name: asks which, calls nobody', () async {
      final o = await call('Call Ana', 'Ana');
      expect(o!.record.status, ToolCallStatus.failed);
      expect(o.record.result, contains('Ana Cruz, Ana Reyes'));
      expect(o.record.result, isNot(contains('Juliana')), reason: 'whole words only');
    });

    test('several numbers: asks which, or uses the one said', () async {
      final o = await call('Call Ana Cruz', 'Ana Cruz');
      expect(o!.record.status, ToolCallStatus.failed);
      expect(o.record.result, contains('2 numbers'));
      final work = await call('Call Ana Cruz at work', 'Ana Cruz work');
      expect(work!.record.detail, 'Ana Cruz · Work 02 8555 6666');
    });

    test('unknown names and refused permissions are explained', () async {
      final o = await call('Call Bob', 'Bob');
      expect(o!.record.result, contains('could not find "bob"'));
      phone.contactsAllowed = false;
      final denied = await call('Call Mama', 'Mama');
      expect(denied!.record.result, contains('Contacts permission'));
      phone.contactsAllowed = true;
      phone.callAllowed = false;
      final card = await call('Call Mama', 'Mama');
      final r = await direct.execute(card!.record);
      expect(r.record.status, ToolCallStatus.failed);
      expect(r.record.result, contains('Phone permission'));
      expect(phone.called, isEmpty);
    });

    test('what was said is split into name and kind of number', () {
      expect(splitCallTarget('my Mama mobile'), ('mama', 'mobile'));
      expect(splitCallTarget('Tita Baby'), ('tita baby', null));
      expect(LlmToolPlanner.mightNeedTool('Call Mama'), isTrue);
    });
  });

  group('maps', () {
    late ToolAgent maps;
    late FakeRoutes routes;
    setUp(() {
      routes = FakeRoutes();
      final c = agent.context;
      maps = ToolAgent(
        tools: allTools,
        planner: planner,
        askBeforeActing: () => false,
        context: ToolContext(
          repo: c.repo,
          reminders: c.reminders,
          searchChats: c.searchChats,
          summarize: c.summarize,
          pickDocument: c.pickDocument,
          saveFile: c.saveFile,
          phone: phone,
          routes: routes,
        ),
      );
    });
    Future<ToolOutcome?> ask(String said, String tool, Map<String, String> args) {
      planner.next = ToolRequest(tool, args);
      return maps.handle(said);
    }

    test('"take me to" starts Google Maps at once', () async {
      final o = await ask('Take me to SM Seaside Cebu', 'navigate_to', {'to': 'SM Seaside Cebu'});
      expect(o!.record.status, ToolCallStatus.done);
      expect(phone.navigated, ['SM Seaside Cebu']);
    });

    test('travel time from here, with traffic, in words to speak', () async {
      final o = await ask('How many minutes to SM Seaside Cebu?', 'travel_time', {'to': 'SM Seaside Cebu'});
      expect(o!.record.status, ToolCallStatus.done);
      expect(routes.lastOrigin?.lat, 10.33);
      expect(o.record.result,
          'About 24 min to SM Seaside Cebu (12 km) by motorcycle with current traffic (18 min without traffic).');
    });

    test('a named start is used instead of the location', () async {
      phone.locationAllowed = false;
      final o = await ask('How long from IT Park to SM Seaside Cebu', 'travel_time',
          {'from': 'IT Park', 'to': 'SM Seaside Cebu'});
      expect(o!.record.status, ToolCallStatus.done);
      expect(routes.lastFrom, 'IT Park');
      expect(phone.asked, isNot(contains('location')));
    });

    test('no location permission is explained, nothing is guessed', () async {
      phone.locationAllowed = false;
      phone.callAllowed = false; // FakePhone answers other permissions with this
      final o = await ask('How many minutes to SM Seaside Cebu?', 'travel_time', {'to': 'SM Seaside Cebu'});
      expect(o!.record.status, ToolCallStatus.failed);
      expect(o.record.result, contains('location'));
      expect(routes.calls, 0);
    });
  });

  test('app names match what people say', () {
    const apps = FakePhone.installed;
    expect(matchApp('messenger', apps)?.package, 'com.facebook.orca');
    expect(matchApp('FB', apps)?.package, 'com.facebook.katana');
    expect(matchApp('my email', apps)?.package, 'com.google.android.gm');
    expect(matchApp('email', apps)?.package, 'com.google.android.gm');
    expect(matchApp('youtube app', apps)?.package, 'com.google.android.youtube');
    expect(matchApp('spotify', apps), isNull);
  });

  test('Telegram never answers for "Messenger" (its package is org.telegram.messenger)', () {
    const noMessenger = [
      PhoneApp('org.telegram.messenger', 'Telegram'),
      PhoneApp('com.facebook.katana', 'Facebook'),
    ];
    expect(matchApp('Messenger', noMessenger), isNull);
    expect(matchApp('telegram', noMessenger)?.package, 'org.telegram.messenger');
    final shown = [
      msg('t1', 'org.telegram.messenger', 'Telegram', 'Dev group', 'build passed'),
      msg('f1', 'com.facebook.katana', 'Facebook', 'Ana', 'Ana sent you a message'),
    ];
    expect(filterMessages(shown, 'messenger').map((m) => m.key), ['f1'],
        reason: 'Facebook shows chats when Messenger is not installed');
    expect(filterMessages(shown, 'texts'), isEmpty);
    expect(filterMessages(shown, 'telegram').map((m) => m.key), ['t1']);
  });

  test('open_app opens the matching app at once', () async {
    final o = (await run('Open Messenger', 'open_app', {'app': 'Messenger'}))!;
    expect(o.record.status, ToolCallStatus.done);
    expect(o.record.result, 'Opened Messenger.');
    expect(phone.opened, ['com.facebook.orca']);
  });

  test('an unknown app is reported, not guessed', () async {
    final o = (await run('Open Spotify', 'open_app', {'app': 'Spotify'}))!;
    expect(o.record.status, ToolCallStatus.failed);
    expect(o.record.result, contains('could not find'));
    expect(phone.opened, isEmpty);
  });

  test('read_notifications lists real notifications for the model to explain', () async {
    final all = (await run('Any new messages?', 'read_notifications', {}))!;
    expect(all.record.status, ToolCallStatus.done);
    expect(all.explain, isTrue);
    expect(all.record.result, contains('Messenger · Ana (5 min ago): Ana: are you coming tonight?'));
    expect(all.record.result, contains('Gmail · Lazada (1 h ago)'));

    final gmail = (await run('check my gmail', 'read_notifications', {'app': 'gmail'}))!;
    expect(gmail.record.result, contains('Lazada'));
    expect(gmail.record.result, isNot(contains('Ana')));

    final texts = (await run('check my texts', 'read_notifications', {'app': 'texts'}))!;
    expect(texts.record.result, contains('Mama'));
  });

  test('without notification access it explains how to allow it', () async {
    phone.access = false;
    final o = (await run('Any new messages?', 'read_notifications', {}))!;
    expect(o.record.status, ToolCallStatus.failed);
    expect(o.record.result, contains('Notification access'));
  });

  test('replies wait for confirmation, then go to the right notification', () async {
    final o = (await run('Reply to Ana that I am on my way', 'reply_message',
        {'to': 'Ana', 'text': 'I am on my way'}))!;
    expect(o.record.status, ToolCallStatus.pending, reason: 'sending needs your OK');
    expect(phone.replies, isEmpty);
    final done = await agent.execute(o.record);
    expect(done.record.status, ToolCallStatus.done);
    expect(phone.replies, [('m1', 'I am on my way')]);
    expect(done.record.result, 'Sent to Ana on Messenger: "I am on my way"');
  });

  test('cannot reply when there is no Reply button or no such sender', () async {
    final noButton = (await run('Reply to Lazada thanks', 'reply_message',
        {'to': 'Lazada', 'text': 'thanks'}))!;
    final r1 = await agent.execute(noButton.record);
    expect(r1.record.status, ToolCallStatus.failed);
    final nobody = (await run('Reply to Ben ok', 'reply_message', {'to': 'Ben', 'text': 'ok'}))!;
    final r2 = await agent.execute(nobody.record);
    expect(r2.record.result, contains('still showing'));
    expect(phone.replies, isEmpty);
  });

  test('the model cannot invent who to reply to or which app to open', () async {
    expect(await run('Reply that I am on my way', 'reply_message',
        {'to': 'Ana', 'text': 'I am on my way'}), isNull);
    expect(await run('open the thing I use for music', 'open_app', {'app': 'Spotify'}), isNull);
  });
}

/// Scripted Google Routes: 24 min (18 without traffic), 12.3 km.
class FakeRoutes implements RoutesService {
  GeoPoint? lastOrigin;
  String? lastFrom;
  int calls = 0;
  @override
  bool get isReady => true;
  @override
  Future<(int, int)> usage() async => (calls, 60);
  @override
  Future<RouteEstimate> estimate({GeoPoint? origin, String? fromAddress, required String to}) async {
    calls++;
    lastOrigin = origin;
    lastFrom = fromAddress;
    return const RouteEstimate(seconds: 1440, meters: 12300, motorcycle: true, withoutTrafficSeconds: 1080);
  }
}
