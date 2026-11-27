import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../../chat/data/chat_database.dart';

export '../../chat/data/chat_database.dart'
    show AgendaKind, AgendaRow, ExpenseRow, GoalRow, IncomeRow, NoteRow, ReminderRow, ReminderStatus;

/// Local storage for notes, reminders, events and tasks.
/// Notifies listeners on every change so screens stay in sync with chat.
class ToolsRepository extends ChangeNotifier {
  ToolsRepository(this._db);
  final ChatDatabase _db;

  // ---------------------------------------------------------------- notes

  Future<List<NoteRow>> notes({String? query}) {
    final q = _db.select(_db.notes)..orderBy([(n) => OrderingTerm.desc(n.updatedAt)]);
    final s = query?.trim();
    if (s != null && s.isNotEmpty) {
      final like = '%${s.replaceAll('%', r'\%').replaceAll('_', r'\_')}%';
      q.where((n) => n.title.like(like) | n.content.like(like));
    }
    return q.get();
  }

  Future<NoteRow> addNote(String title, String content) async {
    final now = DateTime.now();
    final id = await _db.into(_db.notes).insert(NotesCompanion.insert(
          title: title,
          content: content,
          createdAt: now,
          updatedAt: now,
        ));
    notifyListeners();
    return (await (_db.select(_db.notes)..where((n) => n.id.equals(id))).getSingle());
  }

  Future<void> updateNote(int id, String title, String content) async {
    await (_db.update(_db.notes)..where((n) => n.id.equals(id))).write(NotesCompanion(
      title: Value(title),
      content: Value(content),
      updatedAt: Value(DateTime.now()),
    ));
    notifyListeners();
  }

  Future<void> deleteNote(int id) async {
    await (_db.delete(_db.notes)..where((n) => n.id.equals(id))).go();
    notifyListeners();
  }

  // ------------------------------------------------------------ reminders

  Future<List<ReminderRow>> reminders({bool includeDone = false}) {
    final q = _db.select(_db.reminders)..orderBy([(r) => OrderingTerm.asc(r.dueAt)]);
    if (!includeDone) q.where((r) => r.status.equalsValue(ReminderStatus.scheduled));
    return q.get();
  }

  Future<ReminderRow> addReminder(String text, DateTime dueAt, String delivery) async {
    final id = await _db.into(_db.reminders).insert(RemindersCompanion.insert(
          text_: text,
          dueAt: dueAt,
          createdAt: DateTime.now(),
          status: ReminderStatus.scheduled,
          delivery: delivery,
        ));
    notifyListeners();
    return (await (_db.select(_db.reminders)..where((r) => r.id.equals(id))).getSingle());
  }

  Future<void> setReminderStatus(int id, ReminderStatus status) async {
    await (_db.update(_db.reminders)..where((r) => r.id.equals(id)))
        .write(RemindersCompanion(status: Value(status)));
    notifyListeners();
  }

  Future<void> setReminderDelivery(int id, String delivery) async {
    await (_db.update(_db.reminders)..where((r) => r.id.equals(id)))
        .write(RemindersCompanion(delivery: Value(delivery)));
  }

  Future<void> deleteReminder(int id) async {
    await (_db.delete(_db.reminders)..where((r) => r.id.equals(id))).go();
    notifyListeners();
  }

  // --------------------------------------------------------------- agenda

  /// Events and tasks overlapping [from, to); undated open tasks included
  /// when [includeUndated].
  Future<List<AgendaRow>> agenda({
    DateTime? from,
    DateTime? to,
    bool includeUndated = true,
    bool includeDoneTasks = true,
  }) async {
    final rows = await (_db.select(_db.agendaItems)
          ..orderBy([(a) => OrderingTerm.asc(a.startAt)]))
        .get();
    return rows.where((a) {
      if (!includeDoneTasks && a.kind == AgendaKind.task && a.done) return false;
      final s = a.startAt;
      if (s == null) return includeUndated;
      if (from != null && (a.endAt ?? s).isBefore(from)) return false;
      if (to != null && !s.isBefore(to)) return false;
      return true;
    }).toList();
  }

  Future<AgendaRow> addAgenda(AgendaKind kind, String title, DateTime? start, DateTime? end) async {
    final id = await _db.into(_db.agendaItems).insert(AgendaItemsCompanion.insert(
          kind: kind,
          title: title,
          startAt: Value(start),
          endAt: Value(end),
          createdAt: DateTime.now(),
        ));
    notifyListeners();
    return (await (_db.select(_db.agendaItems)..where((a) => a.id.equals(id))).getSingle());
  }

  Future<void> setTaskDone(int id, bool done) async {
    await (_db.update(_db.agendaItems)..where((a) => a.id.equals(id)))
        .write(AgendaItemsCompanion(done: Value(done)));
    notifyListeners();
  }

  Future<void> deleteAgenda(int id) async {
    await (_db.delete(_db.agendaItems)..where((a) => a.id.equals(id))).go();
    notifyListeners();
  }

  // ------------------------------------------------------------- expenses

  Future<ExpenseRow> addExpense(int cents, String category, String note, DateTime spentAt) async {
    final id = await _db.into(_db.expenses).insert(ExpensesCompanion.insert(
      amountCents: cents,
      category: category,
      note: Value(note),
      spentAt: spentAt,
      createdAt: DateTime.now(),
    ));
    notifyListeners();
    return (await expense(id))!;
  }

  Future<ExpenseRow?> expense(int id) =>
      (_db.select(_db.expenses)..where((e) => e.id.equals(id))).getSingleOrNull();

  /// Newest first. [from] inclusive, [to] exclusive.
  Future<List<ExpenseRow>> expenses({DateTime? from, DateTime? to}) {
    final q = _db.select(_db.expenses)
      ..orderBy([(e) => OrderingTerm.desc(e.spentAt), (e) => OrderingTerm.desc(e.id)]);
    if (from != null) q.where((e) => e.spentAt.isBiggerOrEqualValue(from));
    if (to != null) q.where((e) => e.spentAt.isSmallerThanValue(to));
    return q.get();
  }

  /// The one recorded most recently (for "that was 205, not 250").
  Future<ExpenseRow?> lastExpense() => (_db.select(_db.expenses)
        ..orderBy([(e) => OrderingTerm.desc(e.createdAt), (e) => OrderingTerm.desc(e.id)])
        ..limit(1))
      .getSingleOrNull();

  Future<void> updateExpense(int id, {int? cents, String? category, String? note, DateTime? spentAt}) async {
    await (_db.update(_db.expenses)..where((e) => e.id.equals(id))).write(ExpensesCompanion(
      amountCents: cents == null ? const Value.absent() : Value(cents),
      category: category == null ? const Value.absent() : Value(category),
      note: note == null ? const Value.absent() : Value(note),
      spentAt: spentAt == null ? const Value.absent() : Value(spentAt),
    ));
    notifyListeners();
  }

  Future<void> deleteExpense(int id) async {
    await (_db.delete(_db.expenses)..where((e) => e.id.equals(id))).go();
    notifyListeners();
  }

  // --------------------------------------------------------------- income

  Future<IncomeRow> addIncome(int cents, String currency, int phpCents, double rate, String source,
      DateTime receivedAt) async {
    final id = await _db.into(_db.incomes).insert(IncomesCompanion.insert(
      amountCents: cents,
      currency: currency,
      phpCents: phpCents,
      rate: rate,
      source: source,
      receivedAt: receivedAt,
      createdAt: DateTime.now(),
    ));
    notifyListeners();
    return (await income(id))!;
  }

  Future<IncomeRow?> income(int id) =>
      (_db.select(_db.incomes)..where((i) => i.id.equals(id))).getSingleOrNull();

  /// Newest first. [from] inclusive, [to] exclusive.
  Future<List<IncomeRow>> incomes({DateTime? from, DateTime? to}) {
    final q = _db.select(_db.incomes)
      ..orderBy([(i) => OrderingTerm.desc(i.receivedAt), (i) => OrderingTerm.desc(i.id)]);
    if (from != null) q.where((i) => i.receivedAt.isBiggerOrEqualValue(from));
    if (to != null) q.where((i) => i.receivedAt.isSmallerThanValue(to));
    return q.get();
  }

  /// In centavos.
  Future<int> incomeTotal({required DateTime from, required DateTime to}) async =>
      (await incomes(from: from, to: to)).fold<int>(0, (s, i) => s + i.phpCents);

  Future<IncomeRow?> lastIncome() => (_db.select(_db.incomes)
        ..orderBy([(i) => OrderingTerm.desc(i.createdAt), (i) => OrderingTerm.desc(i.id)])
        ..limit(1))
      .getSingleOrNull();

  Future<void> deleteIncome(int id) async {
    await (_db.delete(_db.incomes)..where((i) => i.id.equals(id))).go();
    notifyListeners();
  }

  // ---------------------------------------------------------------- goals

  Future<GoalRow> addGoal(String name, int targetCents, DateTime startAt, DateTime dueAt) async {
    final id = await _db.into(_db.goals).insert(GoalsCompanion.insert(
      name: name,
      targetCents: targetCents,
      startAt: startAt,
      dueAt: dueAt,
      createdAt: DateTime.now(),
    ));
    notifyListeners();
    return (await goal(id))!;
  }

  Future<GoalRow?> goal(int id) => (_db.select(_db.goals)..where((g) => g.id.equals(id))).getSingleOrNull();

  /// Soonest due first.
  Future<List<GoalRow>> goals() =>
      (_db.select(_db.goals)..orderBy([(g) => OrderingTerm.asc(g.dueAt)])).get();

  Future<void> deleteGoal(int id) async {
    await (_db.delete(_db.goals)..where((g) => g.id.equals(id))).go();
    notifyListeners();
  }
}
