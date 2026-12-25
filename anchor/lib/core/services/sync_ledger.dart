import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:drift/drift.dart';

import '../../data/local/database.dart';

/// Synced collections whose records can be deleted on a device.
const kDeletableCollections = {
  'tasks',
  'placements',
  'progressDimensions',
  'progressValues',
};

/// Tells the sync which records this device changed or deleted since the last
/// one. Without it an edit keeps the record's old timestamp and loses to a stale
/// copy, and a deleted record comes straight back from the cloud.
class SyncLedger {
  SyncLedger(this._db);

  final AnchorDatabase _db;

  static String hashOf(Map<String, dynamic> record) {
    final keys = record.keys.where((k) => k != 'updatedAtMs').toList()..sort();
    final content = [
      for (final k in keys) [k, record[k]],
    ];
    return sha256.convert(utf8.encode(jsonEncode(content))).toString();
  }

  Future<Map<String, SyncRecord>> entries(String collection) async {
    final rows = await (_db.select(
      _db.syncRecords,
    )..where((r) => r.collection.equals(collection))).get();
    return {for (final row in rows) row.recordId: row};
  }

  /// Sets `updatedAtMs` on each of [records] and returns the ids deleted on this
  /// device, with when. A record seen for the first time keeps the
  /// `updatedAtMs` it came with.
  Future<Map<String, int>> stamp(
    String collection,
    List<Map<String, dynamic>> records, {
    required int nowMs,
  }) async {
    final known = await entries(collection);
    final present = <String>{};
    for (final record in records) {
      final id = record['id'] as String;
      present.add(id);
      final entry = known[id];
      if (entry != null &&
          !entry.deleted &&
          entry.contentHash == hashOf(record)) {
        record['updatedAtMs'] = entry.updatedAtMs;
        continue;
      }
      // Later than the version this device saw, even if its clock is behind.
      if (entry != null) {
        record['updatedAtMs'] = max(nowMs, entry.updatedAtMs + 1);
      }
      await remember(collection, record, record['updatedAtMs'] as int);
    }

    final deletions = <String, int>{};
    if (!kDeletableCollections.contains(collection)) return deletions;
    for (final entry in known.values) {
      if (present.contains(entry.recordId)) continue;
      var at = entry.updatedAtMs;
      if (!entry.deleted) {
        at = max(nowMs, at + 1);
        await rememberDeleted(collection, entry.recordId, at);
      }
      deletions[entry.recordId] = at;
    }
    return deletions;
  }

  Future<void> remember(
    String collection,
    Map<String, dynamic> record,
    int updatedAtMs,
  ) {
    return _db
        .into(_db.syncRecords)
        .insertOnConflictUpdate(
          SyncRecordsCompanion.insert(
            collection: collection,
            recordId: record['id'] as String,
            contentHash: hashOf(record),
            updatedAtMs: updatedAtMs,
            deleted: const Value(false),
          ),
        );
  }

  Future<void> rememberDeleted(String collection, String id, int deletedAtMs) {
    return _db
        .into(_db.syncRecords)
        .insertOnConflictUpdate(
          SyncRecordsCompanion.insert(
            collection: collection,
            recordId: id,
            contentHash: '',
            updatedAtMs: deletedAtMs,
            deleted: const Value(true),
          ),
        );
  }

  /// Call at the start of every sync. Forgets everything when the URL or key
  /// changed, so deletions recorded for one workspace never reach another. Doing
  /// it here also drops what a sync that outlived the change wrote.
  Future<void> useWorkspace(String url, String key) async {
    final id = sha256.convert(utf8.encode('$url\n$key')).toString();
    final marker = await entries(_workspaceMarker);
    if (marker['current']?.contentHash == id) return;
    await _db.delete(_db.syncRecords).go();
    await _db
        .into(_db.syncRecords)
        .insert(
          SyncRecordsCompanion.insert(
            collection: _workspaceMarker,
            recordId: 'current',
            contentHash: id,
            updatedAtMs: 0,
          ),
        );
  }

  static const _workspaceMarker = '_workspace';
}
