// Spoken reminders: the sentence RAPHAEL says, and how the recording is
// attached to the notification and cleaned up afterwards.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raphael/features/chat/data/chat_database.dart';
import 'package:raphael/features/tools/data/reminder_service.dart';
import 'package:raphael/features/tools/data/reminder_voice.dart';
import 'package:raphael/features/tools/data/tools_repository.dart';
import 'package:raphael/features/tools/util/spoken_reminder.dart';

import 'support/fakes.dart';

class FakeVoice implements ReminderVoice {
  bool hasVoice = true;
  final recorded = <int, String>{};
  final removed = <int>[];
  @override
  Future<String?> record(int id, String text) async {
    if (!hasVoice) return null;
    recorded[id] = text;
    return 'content://media/external/audio/media/$id';
  }

  @override
  Future<void> remove(int id) async => removed.add(id);
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('what RAPHAEL says', () {
    test('tasks become "it is time to …", in second person', () {
      expect(spokenReminder('drink water'), 'Master, it is time to drink water.');
      expect(spokenReminder('Call Mama'), 'Master, it is time to call Mama.');
      expect(spokenReminder('take my medicine'), 'Master, it is time to take your medicine.');
      expect(spokenReminder('Submit the inventory report.'),
          'Master, it is time to submit the inventory report.');
      expect(spokenReminder('to feed the dog'), 'Master, it is time to feed the dog.');
    });

    test('other things become "a reminder: …"', () {
      expect(spokenReminder('the FH line up'), 'Master, a reminder: the FH line up.');
      expect(spokenReminder('Ana birthday'), 'Master, a reminder: Ana birthday.');
      expect(spokenReminder('meeting at 8 am'), 'Master, a reminder: meeting at 8 am.',
          reason: '"am" after a time stays');
    });

    test('without "Master" when that setting is off', () {
      expect(spokenReminder('drink water', master: false), 'It is time to drink water.');
      expect(spokenReminder('the FH line up', master: false), 'A reminder: the FH line up.');
    });
  });

  group('reminder service', () {
    late ChatDatabase db;
    late ToolsRepository repo;
    late FakeReminderNotifier notifier;
    late FakeVoice voice;
    late ReminderService service;
    var now = DateTime(2026, 11, 13, 15);

    setUp(() {
      db = ChatDatabase(NativeDatabase.memory());
      repo = ToolsRepository(db);
      notifier = FakeReminderNotifier();
      voice = FakeVoice();
      now = DateTime(2026, 11, 13, 15);
      service = ReminderService(repo, notifier, voice: voice, clock: () => now);
    });
    tearDown(() => db.close());

    test('the recording becomes the notification sound', () async {
      final (row, _, :spoken) =
          await service.create('drink water', now.add(const Duration(minutes: 5)));
      expect(spoken, isTrue);
      expect(voice.recorded[row.id], 'drink water');
      expect(notifier.sounds[row.id], 'content://media/external/audio/media/${row.id}');
    });

    test('without a downloaded voice the normal sound is used', () async {
      voice.hasVoice = false;
      final (row, _, :spoken) =
          await service.create('drink water', now.add(const Duration(minutes: 5)));
      expect(spoken, isFalse);
      expect(notifier.sounds[row.id], isNull);
    });

    test('recordings are removed when cancelled or after they went off', () async {
      final (a, _, spoken: _) = await service.create('a', now.add(const Duration(minutes: 5)));
      final (b, _, spoken: _) = await service.create('b', now.add(const Duration(minutes: 10)));
      await service.cancel(a.id);
      expect(voice.removed, [a.id]);
      expect(notifier.forgotten, [a.id]);

      now = now.add(const Duration(hours: 1)); // b has gone off
      await service.restore();
      expect(voice.removed, [a.id, b.id]);
      expect(notifier.forgotten, contains(b.id));
    });

    test('a failed schedule deletes the recording too', () async {
      notifier.blocked = true;
      await expectLater(service.create('x', now.add(const Duration(minutes: 5))),
          throwsA(isA<ReminderException>()));
      expect(voice.removed, hasLength(1));
      expect(await repo.reminders(includeDone: true), isEmpty);
    });
  });
}
