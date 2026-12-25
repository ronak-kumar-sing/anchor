import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anchor/data/local/database.dart';

void main() {
  test('upgrading from schema 6 adds the sync table and keeps tasks', () async {
    final dir = await Directory.systemTemp.createTemp('anchor_migration');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/anchor.db');

    // A version 6 database is today's schema without the sync table.
    var db = AnchorDatabase.forTesting(NativeDatabase(file));
    await db.into(db.tasks).insert(TasksCompanion.insert(id: 'a', title: 'A'));
    await db.customStatement('DROP TABLE sync_records');
    await db.customStatement('PRAGMA user_version = 6');
    await db.close();

    db = AnchorDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);
    expect(await db.select(db.syncRecords).get(), isEmpty);
    expect((await db.select(db.tasks).getSingle()).title, 'A');
  });
}
