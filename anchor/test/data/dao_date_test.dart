import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anchor/data/local/daos/journal_dao.dart';
import 'package:anchor/data/local/daos/progress_dao.dart';
import 'package:anchor/data/local/daos/task_dao.dart';
import 'package:anchor/data/local/database.dart';

void main() {
  late AnchorDatabase db;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  DateTime daysAgo(int n) => DateTime(today.year, today.month, today.day - n);

  setUp(() => db = AnchorDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<void> checkIn(JournalDao dao, int ago) => dao.upsertEntry(
        JournalEntriesCompanion(
          id: Value('j$ago'),
          date: Value(daysAgo(ago)),
          focusRating: const Value(5),
        ),
      );

  group('journal', () {
    // Regression: BETWEEN day..day+1 matched two midnight rows, and
    // getSingleOrNull threw "Too many elements" after two check-ins in a row.
    test('streak counts consecutive days', () async {
      final dao = JournalDao(db);
      await checkIn(dao, 0);
      await checkIn(dao, 1);
      await checkIn(dao, 2);
      await checkIn(dao, 4); // gap on day 3 ends the streak

      final streak = await dao.getStreak((e) => (e.focusRating ?? 0) >= 3);

      expect(streak, 3);
    });

    test('getEntryForDate returns only that day', () async {
      final dao = JournalDao(db);
      await checkIn(dao, 0);
      await checkIn(dao, 1);

      expect((await dao.getEntryForDate(daysAgo(1)))?.id, 'j1');
      expect((await dao.getTodayEntry())?.id, 'j0');
    });
  });

  group('tasks', () {
    Future<void> add(TaskDao dao, String id, DateTime? due) => dao.upsertTask(
          TasksCompanion(
              id: Value(id), title: Value(id), dueDate: Value(due)),
        );

    test('a task due tomorrow is not due today', () async {
      final dao = TaskDao(db);
      await add(dao, 'today', today);
      await add(dao, 'tomorrow', daysAgo(-1));

      final due = await dao.getTasksDueToday();

      expect(due.map((t) => t.id), ['today']);
    });

    test('reopening a task clears its completion time', () async {
      final dao = TaskDao(db);
      await add(dao, 't', today);
      await dao.completeTask('t');
      await dao.reopenTask('t');

      final task = await dao.getTaskById('t');

      expect(task!.isCompleted, isFalse);
      expect(task.completedAt, isNull);
    });

    test('createdAt is the insert time and survives an update', () async {
      final dao = TaskDao(db);
      final before = DateTime.now().subtract(const Duration(seconds: 1));
      await add(dao, 't', null);
      final first = (await dao.getTaskById('t'))!.createdAt;
      expect(first.isAfter(before), isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 1100));
      await dao.upsertTask(
          const TasksCompanion(id: Value('t'), title: Value('renamed')));

      final task = (await dao.getTaskById('t'))!;
      expect(task.title, 'renamed');
      expect(task.createdAt, first);
    });
  });

  group('progress', () {
    test('a weekly total does not include next Monday', () async {
      final dao = ProgressDao(db);
      final monday = DateTime(2026, 3, 2);
      await dao.recordValue('d', monday, 2);
      await dao.recordValue('d', DateTime(2026, 3, 8), 3); // Sunday
      await dao.recordValue('d', DateTime(2026, 3, 9), 100); // next Monday

      expect(await dao.getWeeklyTotal('d', monday), 5);
    });
  });
}
