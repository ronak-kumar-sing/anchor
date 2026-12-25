import 'package:drift/drift.dart';

/// What each synced record looked like at the last sync. It lives in the
/// database so that it is lost together with the data it describes: a wiped
/// database must not read as "the user deleted everything".
@DataClassName('SyncRecord')
class SyncRecords extends Table {
  /// Workspace collection name, such as `tasks`.
  TextColumn get collection => text()();

  TextColumn get recordId => text()();

  /// Hash of the record's content, used to notice edits.
  TextColumn get contentHash => text()();

  /// When the record was last changed or deleted.
  IntColumn get updatedAtMs => integer()();

  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {collection, recordId};
}
