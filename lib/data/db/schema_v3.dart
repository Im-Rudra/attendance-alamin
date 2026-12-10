// Schema v3 helpers (v1.1 feedback 2, 5, 11/14, 12): the file copy written
// before any schema upgrade. Raw SQL only, so it also runs before the typed
// tables match the file.

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

/// Name of the copy of [dbFile] written before upgrading it from schema
/// [fromVersion]: `<file>.v<N>-before-update.bak` next to the database (not a
/// `.sqlite` file, so nothing opens it by mistake).
String preMigrationCopyPath(String dbFile, int fromVersion) =>
    '$dbFile.v$fromVersion-before-update.bak';

/// Copies the whole database file (as it is before the upgrade) next to it
/// with SQLite's `VACUUM INTO`, so even a migration bug that slipped past the
/// in-database safety copy cannot lose the teacher's data. Native files only:
/// in-memory and web databases are skipped. An existing copy is never
/// overwritten (`VACUUM INTO` refuses an existing file): after a failed
/// upgrade, the first copy is the untouched original. Never throws; returns
/// the copy's path, or null when none was written.
Future<String?> writePreMigrationFileCopy(GeneratedDatabase db,
    {required int fromVersion, required int toVersion}) async {
  if (kIsWeb || fromVersion >= toVersion || fromVersion < 1) return null;
  try {
    final rows = await db.customSelect('PRAGMA database_list').get();
    String? file;
    for (final r in rows) {
      if (r.data['name'] == 'main') file = r.data['file'] as String?;
    }
    if (file == null || file.isEmpty) return null;
    final String target = preMigrationCopyPath(file, fromVersion);
    await db.customStatement('VACUUM INTO ?', [target]);
    return target;
  } on Object catch (e) {
    debugPrint('schema upgrade: file copy skipped: $e');
    return null;
  }
}
