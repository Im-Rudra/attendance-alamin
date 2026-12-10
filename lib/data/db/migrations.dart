import 'package:attendance_alamin/data/db/app_database.dart';
import 'package:attendance_alamin/data/db/schema_v2.dart';
import 'package:attendance_alamin/data/db/schema_v3.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

/// Migration strategy of `AppDatabase` (Arch 7.2).
///
/// - `onCreate` creates every table and index and seeds the default place.
/// - `onUpgrade` uses explicit `if (from < N)` steps, each additive
///   (`addColumn` / `createTable`) and safe to run again on a half-migrated
///   file (columns are only added when missing, seeds are insert-or-ignore,
///   backfills only fill NULLs). A safety copy of the old rows is written
///   first. Tested from a real v1 file in `test/data/db/migration_test.dart`
///   and a real v2 file in `test/data/db/migration_v3_test.dart`.
/// - Before any step, a file copy of the whole old database is made next to
///   it (`<file>.v<old>-before-update.bak`, native only, see
///   [writePreMigrationFileCopy]).
///   The steps from v3 on run in one transaction. If a step throws, the
///   exception reaches the opener (bootstrap shows the start-up error screen):
///   drift only writes the new `user_version` after `onUpgrade` returns, so
///   the old file stays as it was and the next start tries again. The app
///   never creates a new, empty database over it.
/// - `beforeOpen` turns foreign keys on (they are per connection in SQLite)
///   and, in debug builds, runs `PRAGMA quick_check`.
MigrationStrategy buildMigrationStrategy(AppDatabase db) {
  return MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await ensureDefaultPlace(db);
    },
    onUpgrade: (m, from, to) async {
      if (from > to) {
        throw StateError(
            'Database schema v$from is newer than this app (v$to). Update the app.');
      }
      await writePreMigrationFileCopy(db, fromVersion: from, toVersion: to);
      if (from < 2) await migrateToV2(db, m, from: from);
      if (from < 3) await migrateToV3(db, m, from: from);
    },
    beforeOpen: (details) async {
      await db.customStatement('PRAGMA foreign_keys = ON');
      if (kDebugMode) {
        final rows = await db.customSelect('PRAGMA quick_check').get();
        final result = rows.map((r) => r.data.values.first).join('; ');
        assert(result == 'ok', 'PRAGMA quick_check failed: $result');
      }
    },
  );
}

Future<bool> _hasColumn(GeneratedDatabase db, String table, String column) async {
  final rows = await db.customSelect('PRAGMA table_info("$table")').get();
  return rows.any((r) => r.data['name'] == column);
}

/// v1 -> v2 (teacher feedback items 1-3): `places` (+ the default place from
/// the centre settings), `batches.kind` / `batches.place_id`,
/// `payments.receipt_no` (existing receipts numbered in payment-date order)
/// and `other_income.place_id`. Lossless: existing rows only gain columns.
@visibleForTesting
Future<void> migrateToV2(AppDatabase db, Migrator m, {required int from}) async {
  try {
    await writeMigrationSafetyCopy(db, fromVersion: from);
  } on Object catch (e) {
    // The copy is a convenience; never let it block opening the data.
    debugPrint('schema v2: safety copy skipped: $e');
  }
  final present = await db.customSelect(
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'places'",
  ).get();
  if (present.isEmpty) await m.createTable(db.places);
  if (!await _hasColumn(db, 'batches', 'kind')) {
    await m.addColumn(db.batches, db.batches.kind);
  }
  if (!await _hasColumn(db, 'batches', 'place_id')) {
    await m.addColumn(db.batches, db.batches.placeId);
  }
  if (!await _hasColumn(db, 'payments', 'receipt_no')) {
    await m.addColumn(db.payments, db.payments.receiptNo);
  }
  if (!await _hasColumn(db, 'other_income', 'place_id')) {
    await m.addColumn(db.otherIncome, db.otherIncome.placeId);
  }
  await ensureDefaultPlace(db);
  await backfillReceiptNumbers(db);
}

/// Test hook: when set, [migrateToV3] calls it after the safety copy and
/// before changing anything, so a test can make the step fail half-way.
@visibleForTesting
Future<void> Function(AppDatabase db)? debugBeforeMigrateToV3;

/// v2 -> v3 (v1.1 feedback 2, 5, 11/14, 12): `holidays` + `holiday_batches`,
/// `schedule_exceptions.reason` / `reason_text` / `extra_type` /
/// `holiday_id`, `students.institution`, `batches.pay_type` /
/// `per_class_rate`. Lossless: existing rows only gain columns (old cancels
/// keep reason NULL: range cancels made before v3 cannot be turned into
/// holidays). Runs in one transaction after a safety copy of the v2 rows;
/// every change is skipped when already there, so it can run again.
@visibleForTesting
Future<void> migrateToV3(AppDatabase db, Migrator m, {required int from}) async {
  // A v1 file was just copied by the v2 step; one copy per upgrade is enough.
  if (from >= 2) {
    try {
      await writeMigrationSafetyCopy(db, fromVersion: from);
    } on Object catch (e) {
      debugPrint('schema v3: safety copy skipped: $e');
    }
  }
  await db.transaction(() async {
    final hook = debugBeforeMigrateToV3;
    if (hook != null) await hook(db);
    if (!await _hasTable(db, 'holidays')) await m.createTable(db.holidays);
    if (!await _hasTable(db, 'holiday_batches')) {
      await m.createTable(db.holidayBatches);
    }
    // Same text as drift's own CREATE INDEX for the @TableIndex annotations.
    if (!await _hasIndex(db, 'idx_holidays_start')) {
      await db.customStatement(
          'CREATE INDEX idx_holidays_start ON holidays (start_date)');
    }
    if (!await _hasIndex(db, 'idx_holiday_batches_holiday')) {
      await db.customStatement(
          'CREATE INDEX idx_holiday_batches_holiday ON holiday_batches (holiday_id)');
    }
    final se = db.scheduleExceptions;
    if (!await _hasColumn(db, 'schedule_exceptions', 'reason')) {
      await m.addColumn(se, se.reason);
    }
    if (!await _hasColumn(db, 'schedule_exceptions', 'reason_text')) {
      await m.addColumn(se, se.reasonText);
    }
    if (!await _hasColumn(db, 'schedule_exceptions', 'extra_type')) {
      await m.addColumn(se, se.extraType);
    }
    if (!await _hasColumn(db, 'schedule_exceptions', 'holiday_id')) {
      await m.addColumn(se, se.holidayId);
    }
    if (!await _hasColumn(db, 'students', 'institution')) {
      await m.addColumn(db.students, db.students.institution);
    }
    if (!await _hasColumn(db, 'batches', 'pay_type')) {
      await m.addColumn(db.batches, db.batches.payType);
    }
    if (!await _hasColumn(db, 'batches', 'per_class_rate')) {
      await m.addColumn(db.batches, db.batches.perClassRate);
    }
  });
}

Future<bool> _hasTable(GeneratedDatabase db, String table) =>
    _hasSchemaObject(db, 'table', table);

Future<bool> _hasIndex(GeneratedDatabase db, String index) =>
    _hasSchemaObject(db, 'index', index);

Future<bool> _hasSchemaObject(
    GeneratedDatabase db, String type, String name) async {
  final rows = await db.customSelect(
    'SELECT name FROM sqlite_master WHERE type = ? AND name = ?',
    variables: [Variable.withString(type), Variable.withString(name)],
  ).get();
  return rows.isNotEmpty;
}
