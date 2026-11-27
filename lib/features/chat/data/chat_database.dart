import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../../memory/memory_models.dart';
import '../chat_models.dart';

part 'chat_database.g.dart';

@DataClassName('ConversationRow')
class Conversations extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('MessageRow')
@TableIndex(
  name: 'messages_by_conversation',
  columns: {#conversationId, #position},
)
class Messages extends Table {
  TextColumn get id => text()();
  TextColumn get conversationId =>
      text().references(Conversations, #id, onDelete: KeyAction.cascade)();

  /// Order within the conversation (timestamps can tie).
  IntColumn get position => integer()();
  TextColumn get role => textEnum<ChatRole>()();
  TextColumn get content => text()();
  DateTimeColumn get createdAt => dateTime()();
  TextColumn get status => textEnum<MessageStatus>()();
  TextColumn get modelName => text().nullable()();
  IntColumn get generationMs => integer().nullable()();

  /// Tool call attached to an assistant message, as JSON (Phase 6).
  TextColumn get toolJson => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Long-term memories about the user (Phase 5).
@DataClassName('MemoryRow')
class Memories extends Table {
  TextColumn get id => text()();
  TextColumn get kind => textEnum<MemoryKind>()();
  TextColumn get content => text()();
  TextColumn get source => textEnum<MemorySource>()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get lastUsedAt => dateTime().nullable()();
  IntColumn get useCount => integer().withDefault(const Constant(0))();
  TextColumn get conversationId => text().nullable()();

  /// Float32 little-endian vector, and the model that produced it.
  BlobColumn get embedding => blob().nullable()();
  TextColumn get embeddingModel => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}


/// Notes kept by the user or created by RAPHAEL (Phase 6).
@DataClassName('NoteRow')
class Notes extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title => text()();
  TextColumn get content => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
}

enum ReminderStatus { scheduled, done, cancelled }

/// Reminders; the row id is also the notification id (Phase 6).
@DataClassName('ReminderRow')
class Reminders extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get text_ => text().named('text')();
  DateTimeColumn get dueAt => dateTime()();
  DateTimeColumn get createdAt => dateTime()();
  TextColumn get status => textEnum<ReminderStatus>()();

  /// How the reminder fires: 'exact', 'inexact' or 'in-app'.
  TextColumn get delivery => text()();
}

enum AgendaKind { event, task }

/// Calendar events and tasks kept inside RAPHAEL (Phase 6).
@DataClassName('AgendaRow')
class AgendaItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get kind => textEnum<AgendaKind>()();
  TextColumn get title => text()();

  /// Event start, or task due date (tasks may have none).
  DateTimeColumn get startAt => dateTime().nullable()();
  DateTimeColumn get endAt => dateTime().nullable()();
  BoolColumn get done => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
}
/// Money spent, recorded by voice or by hand (personal finance).
@DataClassName('ExpenseRow')
class Expenses extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// In centavos, so totals add up exactly.
  IntColumn get amountCents => integer()();
  TextColumn get category => text()();

  /// What it was for, e.g. "gasoline".
  TextColumn get note => text().withDefault(const Constant(''))();
  DateTimeColumn get spentAt => dateTime()();
  DateTimeColumn get createdAt => dateTime()();
}

/// Money received (personal finance). Dollars are kept as given and also
/// in pesos at the day's rate, which is saved so totals never shift.
@DataClassName('IncomeRow')
class Incomes extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// As said, in cents of [currency].
  IntColumn get amountCents => integer()();

  /// 'PHP' or 'USD'.
  TextColumn get currency => text()();

  /// In centavos, for totals and goals.
  IntColumn get phpCents => integer()();

  /// Pesos per unit of [currency] used (1 for pesos).
  RealColumn get rate => real()();

  /// Where it came from, e.g. "Google Ads".
  TextColumn get source => text()();
  DateTimeColumn get receivedAt => dateTime()();
  DateTimeColumn get createdAt => dateTime()();
}

/// A money goal: reach [targetCents] in income by [dueAt].
@DataClassName('GoalRow')
class Goals extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  IntColumn get targetCents => integer()();

  /// Income from this moment counts toward the goal.
  DateTimeColumn get startAt => dateTime()();
  DateTimeColumn get dueAt => dateTime()();
  DateTimeColumn get createdAt => dateTime()();
}

/// Local SQLite database. Native: app documents folder. Web: OPFS/IndexedDB.
@DriftDatabase(
  tables: [Conversations, Messages, Memories, Notes, Reminders, AgendaItems, Expenses, Incomes, Goals],
)
class ChatDatabase extends _$ChatDatabase {
  ChatDatabase(super.executor);

  ChatDatabase.defaults()
    : super(
        driftDatabase(
          name: 'raphael_chat',
          web: DriftWebOptions(
            sqlite3Wasm: Uri.parse('sqlite3.wasm'),
            driftWorker: Uri.parse('drift_worker.js'),
          ),
        ),
      );

  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      // v2 (Phase 5): long-term memory table.
      if (from < 2) await m.createTable(memories);
      // v3 (Phase 6): local tools.
      if (from < 3) {
        await m.addColumn(messages, messages.toolJson);
        await m.createTable(notes);
        await m.createTable(reminders);
        await m.createTable(agendaItems);
      }
      // v4: personal finance.
      if (from < 4) await m.createTable(expenses);
      // v5: income and goals.
      if (from < 5) {
        await m.createTable(incomes);
        await m.createTable(goals);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
