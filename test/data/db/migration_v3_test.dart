// Schema v2 -> v3 (v1.1 feedback 2, 5, 11/14, 12) from a REAL v2 database
// file: the exact CREATE statements v2 ran (drift_schemas/drift_schema_v2.json,
// see schema_v2_sql.dart), v2 rows written with raw SQL, then the app opens
// the file and migrates it. Also: a failing upgrade keeps the old file, and
// v2 backups restore into v3.

import 'dart:io';

import 'package:attendance_alamin/core/time/center_time.dart';
import 'package:attendance_alamin/core/time/clock.dart';
import 'package:attendance_alamin/data/backup/backup_repository_drift.dart';
import 'package:attendance_alamin/data/db/app_database.dart';
import 'package:attendance_alamin/data/db/migrations.dart';
import 'package:attendance_alamin/data/db/schema_v2.dart';
import 'package:attendance_alamin/data/db/schema_v3.dart';
import 'package:attendance_alamin/data/db/sync_stamper.dart';
import 'package:attendance_alamin/domain/models/place.dart';
import 'package:attendance_alamin/domain/sync/snapshot_codec.dart';
import 'package:attendance_alamin/domain/sync/synced_tables.dart';
import 'package:drift/drift.dart' hide Batch, isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'migration_test.dart' show openV1File, rowsById, tempFile, v1Rows;
import 'schema_v2_sql.dart';

const int _t = 1795165200000; // 2026-11-20 09:00 UTC

typedef _Row = (String, Map<String, Object?>);

Map<String, Object?> _sync(String id, {int at = _t, int? deletedAt, int rev = 1}) => <String, Object?>{
      'id': id,
      'created_at': at,
      'updated_at': at,
      'deleted_at': deletedAt,
      'device_id': 'dev-v2',
      'rev': rev,
    };

/// The teacher's v2 data: two places, a batch, a tuition and a finished
/// batch, slots, a plain cancel, a range cancel (the old holiday), a
/// reschedule, an extra class, students with guardians, a roll call, numbered
/// receipts and other income.
List<_Row> v2Rows() => <_Row>[
      ('settings', <String, Object?>{..._sync('center_name'), 'value': '"আলামিন কোচিং"'}),
      ('places', <String, Object?>{
        ..._sync(kDefaultPlaceId, at: 0),
        'device_id': kSeedDeviceId,
        'name': 'আলামিন কোচিং',
        'phone': null,
        'address': null,
        'sort_order': 0,
        'archived_at': null,
      }),
      ('places', <String, Object?>{
        ..._sync('pl2'),
        'name': 'Udvash',
        'phone': '01800000000',
        'address': 'Farmgate',
        'sort_order': 1,
        'archived_at': null,
      }),
      ('subjects', <String, Object?>{..._sync('s1'), 'name': 'Physics', 'sort_order': 0, 'archived_at': null, 'notes': null}),
      ('batches', <String, Object?>{
        ..._sync('b1'),
        'subject_id': 's1',
        'name': 'HSC A',
        'billing_type': 'prepaid',
        'reminder_lead_min': 30,
        'archived_at': null,
        'sort_order': 0,
        'notes': 'evening',
        'kind': 'batch',
        'place_id': kDefaultPlaceId,
      }),
      ('batches', <String, Object?>{
        ..._sync('b2'),
        'subject_id': 's1',
        'name': 'Rafi tuition',
        'billing_type': 'postpaid',
        'reminder_lead_min': null,
        'archived_at': null,
        'sort_order': 1,
        'notes': null,
        'kind': 'tuition',
        'place_id': 'pl2',
      }),
      ('batches', <String, Object?>{
        ..._sync('b3'),
        'subject_id': 's1',
        'name': 'Old batch',
        'billing_type': 'prepaid',
        'reminder_lead_min': null,
        'archived_at': _t,
        'sort_order': 2,
        'notes': null,
        'kind': 'batch',
        'place_id': kDefaultPlaceId,
      }),
      ('batch_slots', <String, Object?>{
        ..._sync('sl1'),
        'batch_id': 'b1',
        'weekday': 6,
        'start_min': 960,
        'end_min': 1020,
        'valid_from': '2026-01-01',
        'valid_to': null,
      }),
      ('schedule_exceptions', <String, Object?>{
        ..._sync('ex-cancel'),
        'batch_id': 'b1',
        'kind': 'cancel',
        'slot_id': 'sl1',
        'original_date': '2026-11-07',
        'new_date': null,
        'new_start_min': null,
        'new_end_min': null,
        'note': 'Rain',
      }),
      ('schedule_exceptions', <String, Object?>{
        ..._sync('ex-range'),
        'batch_id': 'b1',
        'kind': 'cancel',
        'slot_id': 'sl1',
        'original_date': '2026-11-14',
        'new_date': null,
        'new_start_min': null,
        'new_end_min': null,
        'note': 'Puja holiday',
      }),
      ('schedule_exceptions', <String, Object?>{
        ..._sync('ex-move'),
        'batch_id': 'b1',
        'kind': 'reschedule',
        'slot_id': 'sl1',
        'original_date': '2026-11-21',
        'new_date': '2026-11-22',
        'new_start_min': 600,
        'new_end_min': 660,
        'note': null,
      }),
      ('schedule_exceptions', <String, Object?>{
        ..._sync('ex-extra'),
        'batch_id': 'b1',
        'kind': 'extra',
        'slot_id': null,
        'original_date': null,
        'new_date': '2026-11-10',
        'new_start_min': 1080,
        'new_end_min': 1140,
        'note': 'Exam prep',
      }),
      ('schedule_exceptions', <String, Object?>{
        ..._sync('ex-gone', deletedAt: _t + 1),
        'batch_id': 'b1',
        'kind': 'extra',
        'slot_id': null,
        'original_date': null,
        'new_date': '2026-11-11',
        'new_start_min': 1080,
        'new_end_min': 1140,
        'note': null,
      }),
      ('batch_fees', <String, Object?>{..._sync('f1'), 'batch_id': 'b1', 'effective_month': 202601, 'amount': 1000}),
      ('batch_fees', <String, Object?>{..._sync('f2'), 'batch_id': 'b2', 'effective_month': 202601, 'amount': 3000}),
      for (final String s in <String>['st1', 'st2'])
        ('students', <String, Object?>{
          ..._sync(s),
          'name': s == 'st1' ? 'Rahim' : 'Karim',
          'roll': s == 'st1' ? '01' : null,
          'phone': null,
          'guardian_name': 'Abba',
          'guardian_phone': '01711111111',
          'admission_date': '2026-01-01',
          'status': 'active',
          'left_date': null,
          'notes': null,
          'has_photo': 0,
        }),
      ('enrollments', <String, Object?>{
        ..._sync('e1'),
        'student_id': 'st1',
        'batch_id': 'b1',
        'join_date': '2026-01-01',
        'start_month': 202601,
        'end_month': null,
        'end_date': null,
        'notes': null,
      }),
      ('enrollments', <String, Object?>{
        ..._sync('e2'),
        'student_id': 'st2',
        'batch_id': 'b2',
        'join_date': '2026-01-01',
        'start_month': 202601,
        'end_month': null,
        'end_date': null,
        'notes': null,
      }),
      ('attendance_sessions', <String, Object?>{
        ..._sync('ses1'),
        'occ': 's.sl1.20261031',
        'batch_id': 'b1',
        'slot_id': 'sl1',
        'original_date': '2026-10-31',
        'exception_id': null,
        'date': '2026-10-31',
        'start_min': 960,
        'end_min': 1020,
        'note': null,
      }),
      ('attendance_records', <String, Object?>{
        ..._sync('rec1'),
        'session_id': 'ses1',
        'batch_id': 'b1',
        'student_id': 'st1',
        'date': '2026-10-31',
        'status': 'P',
      }),
      ('payments', <String, Object?>{
        ..._sync('p1'),
        'receipt_id': 'R1',
        'student_id': 'st1',
        'enrollment_id': 'e1',
        'batch_id': 'b1',
        'billing_month': 202611,
        'amount': 1000,
        'paid_on': '2026-11-02',
        'method': 'bkash',
        'note': null,
        'waived': 0,
        'receipt_no': '2026-0001',
      }),
      ('other_income', <String, Object?>{
        ..._sync('o1'),
        'student_id': null,
        'label': 'Exam fee',
        'amount': 200,
        'paid_on': '2026-11-04',
        'method': 'cash',
        'note': null,
        'place_id': 'pl2',
      }),
    ];

/// Opens [file] as the app does. On the first open the file is created with
/// the exact v2 schema and [rows] (plus [extraSql]), `user_version = 2`, so
/// drift runs the v2 -> v3 migration right away. On later opens [peek] sees
/// the raw file (sqlite3 `Database`) before any migration runs.
AppDatabase openV2File(File file, List<_Row> rows,
    {List<String> extraSql = const <String>[],
    Map<String, String> meta = const <String, String>{},
    void Function(dynamic raw)? peek}) {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  return AppDatabase(NativeDatabase(file, setup: (raw) {
    if (raw.userVersion != 0) {
      peek?.call(raw);
      return;
    }
    for (final String sql in kSchemaV2Sql) {
      raw.execute(sql);
    }
    for (final (String table, Map<String, Object?> row) in rows) {
      final String cols = row.keys.map((String k) => '"$k"').join(', ');
      final String params = List<String>.filled(row.length, '?').join(', ');
      raw.execute('INSERT INTO "$table" ($cols) VALUES ($params)', row.values.toList());
    }
    for (final MapEntry<String, String> e in meta.entries) {
      raw.execute('INSERT INTO local_meta (meta_key, meta_value) VALUES (?, ?)', <Object?>[e.key, e.value]);
    }
    for (final String sql in extraSql) {
      raw.execute(sql);
    }
    raw.userVersion = 2;
  }));
}

/// What a raw look at a database file found (before any migration).
class _Peek {
  int? version;
  final Set<String> tables = <String>{};
  final Map<String, Set<String>> columns = <String, Set<String>>{};
  final Map<String, int> counts = <String, int>{};

  void read(dynamic raw) {
    version = raw.userVersion as int;
    for (final dynamic r in raw.select("SELECT name FROM sqlite_master WHERE type = 'table'")) {
      tables.add(r['name'] as String);
    }
    for (final String t in <String>['schedule_exceptions', 'students', 'batches']) {
      columns[t] = <String>{
        for (final dynamic r in raw.select('PRAGMA table_info("$t")')) r['name'] as String,
      };
    }
    for (final String t in <String>['batches', 'schedule_exceptions', 'students', 'payments', 'attendance_records']) {
      counts[t] = (raw.select('SELECT COUNT(*) AS n FROM "$t"').first['n']) as int;
    }
  }
}

Future<void> _closeQuietly(AppDatabase db) async {
  try {
    await db.close();
  } on Object {
    // The connection may not have opened.
  }
}

Matcher _throwsBoom() => throwsA(predicate((Object? e) => '$e'.contains('boom'), 'the injected failure'));

void main() {
  tearDown(() => debugBeforeMigrateToV3 = null);

  group('v2 -> v3 from a real v2 file', () {
    test('every v2 row and column survives unchanged', () async {
      final List<_Row> rows = v2Rows();
      final AppDatabase db = openV2File(await tempFile('v3_lossless'), rows);
      addTearDown(db.close);

      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.first, 3);
      expect(kCurrentSchemaVersion, 3);

      final Map<String, Map<String, Map<String, Object?>>> after = <String, Map<String, Map<String, Object?>>>{};
      for (final (String table, Map<String, Object?> row) in rows) {
        final Map<String, Map<String, Object?>> byId = after[table] ??= await rowsById(db, table);
        final Map<String, Object?>? now = byId[row['id']];
        expect(now, isNotNull, reason: '$table/${row['id']}');
        for (final MapEntry<String, Object?> e in row.entries) {
          expect(now![e.key], e.value, reason: '$table/${row['id']}.${e.key}');
        }
      }
      for (final String table in <String>{for (final (String t, _) in rows) t}) {
        expect(after[table]!.length, rows.where((_Row r) => r.$1 == table).length, reason: table);
      }
    });

    test('new columns get their defaults; old cancels keep reason NULL', () async {
      final AppDatabase db = openV2File(await tempFile('v3_defaults'), v2Rows());
      addTearDown(db.close);

      for (final Map<String, Object?> e in (await rowsById(db, 'schedule_exceptions')).values) {
        expect(e['reason'], isNull, reason: '${e['id']}');
        expect(e['reason_text'], isNull);
        expect(e['extra_type'], 'extra');
        expect(e['holiday_id'], isNull);
      }
      for (final Map<String, Object?> s in (await rowsById(db, 'students')).values) {
        expect(s['institution'], isNull);
      }
      for (final Map<String, Object?> b in (await rowsById(db, 'batches')).values) {
        expect(b['pay_type'], isNull);
        expect(b['per_class_rate'], isNull);
      }
      expect(await db.select(db.holidays).get(), isEmpty);
      expect(await db.select(db.holidayBatches).get(), isEmpty);

      // Typed reads work on the migrated rows.
      final ex = await (db.select(db.scheduleExceptions)..where((t) => t.id.equals('ex-range'))).getSingle();
      expect(ex.note, 'Puja holiday');
      expect(ex.reason, isNull);
    });

    test('a safety copy of the v2 rows and a copy of the file are written first', () async {
      final File file = await tempFile('v3_safety');
      final AppDatabase db = openV2File(file, v2Rows(), meta: <String, String>{'device_id': 'dev-v2'});
      addTearDown(db.close);

      final rows = await db.select(db.safetySnapshots).get();
      expect(rows, hasLength(1));
      expect(rows.single.reason, kSafetyReasonMigration);
      final snap = SnapshotCodec.decode(rows.single.bytes);
      expect(snap.appVersion, 'schema-v2');
      expect(snap.tables.containsKey('holidays'), isFalse);
      expect(snap.tables['schedule_exceptions'], hasLength(5));
      expect(snap.tables['schedule_exceptions']!.first.containsKey('reason'), isFalse, reason: 'v2 columns only');

      final File copy = File(preMigrationCopyPath(file.path, 2));
      expect(copy.existsSync(), isTrue);
      final _Peek seen = _Peek();
      debugBeforeMigrateToV3 = (_) async => throw StateError('boom');
      final AppDatabase old = openV2File(copy, const <_Row>[], peek: seen.read);
      await expectLater(old.customSelect('SELECT 1').get(), _throwsBoom());
      await _closeQuietly(old);
      expect(seen.version, 2);
      expect(seen.tables, isNot(contains('holidays')));
      expect(seen.counts['schedule_exceptions'], 5);
      expect(seen.counts['payments'], 1);
    });

    test('reopening a migrated file does not migrate again', () async {
      final File file = await tempFile('v3_reopen');
      final AppDatabase first = openV2File(file, v2Rows());
      final Map<String, Map<String, Object?>> before = await rowsById(first, 'schedule_exceptions');
      await first.close();

      final AppDatabase second = openV2File(file, const <_Row>[]);
      addTearDown(second.close);
      expect(await rowsById(second, 'schedule_exceptions'), before);
      expect(await second.select(second.safetySnapshots).get(), hasLength(1));
    });

    test('running the v3 step again changes nothing (idempotent)', () async {
      final AppDatabase db = openV2File(await tempFile('v3_again'), v2Rows());
      addTearDown(db.close);
      final Map<String, Map<String, Map<String, Object?>>> before = <String, Map<String, Map<String, Object?>>>{
        for (final String t in kSyncedTables) t: await rowsById(db, t),
      };

      await migrateToV3(db, db.createMigrator(), from: 2);

      for (final String t in kSyncedTables) {
        expect(await rowsById(db, t), before[t], reason: t);
      }
      await db.validateDatabaseSchema();
    });

    test('a half-done migration (holidays table and reason column already there) finishes', () async {
      final AppDatabase db = openV2File(await tempFile('v3_half'), v2Rows(), extraSql: <String>[
        'CREATE TABLE IF NOT EXISTS "holidays" ("id" TEXT NOT NULL, "created_at" INTEGER NOT NULL, '
            '"updated_at" INTEGER NOT NULL, "deleted_at" INTEGER NULL, "device_id" TEXT NOT NULL, '
            '"rev" INTEGER NOT NULL DEFAULT 1, "start_date" TEXT NOT NULL, "end_date" TEXT NOT NULL, '
            '"reason" TEXT NULL, "scope" TEXT NOT NULL DEFAULT \'all\', PRIMARY KEY ("id"), '
            'CHECK (start_date <= end_date));',
        'ALTER TABLE schedule_exceptions ADD COLUMN "reason" TEXT NULL;',
      ]);
      addTearDown(db.close);

      expect((await rowsById(db, 'schedule_exceptions'))['ex-extra']!['extra_type'], 'extra');
      expect((await rowsById(db, 'students'))['st1']!.containsKey('institution'), isTrue);
      final idx = await db
          .customSelect("SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'holidays'")
          .get();
      expect(idx.map((r) => r.data['name']), contains('idx_holidays_start'));
    });

    test('the migrated file has the same schema as a fresh v3 database', () async {
      final AppDatabase db = openV2File(await tempFile('v3_validate'), v2Rows());
      addTearDown(db.close);
      await db.validateDatabaseSchema();
    });

    test('foreign keys and integrity hold after the migration', () async {
      final AppDatabase db = openV2File(await tempFile('v3_fk'), v2Rows());
      addTearDown(db.close);
      expect(await db.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
      final qc = await db.customSelect('PRAGMA integrity_check').getSingle();
      expect(qc.data.values.first, 'ok');
    });
  });

  group('a failing upgrade never loses or replaces the old file', () {
    test('v2 -> v3 throws: the file stays v2 with every row, and the next start migrates', () async {
      final File file = await tempFile('v3_fail');
      debugBeforeMigrateToV3 = (_) async => throw StateError('boom');
      final AppDatabase failing = openV2File(file, v2Rows());
      await expectLater(failing.customSelect('SELECT 1').get(), _throwsBoom());
      await _closeQuietly(failing);
      debugBeforeMigrateToV3 = null;

      expect(file.existsSync(), isTrue);
      expect(File(preMigrationCopyPath(file.path, 2)).existsSync(), isTrue);

      final _Peek seen = _Peek();
      final AppDatabase db = openV2File(file, const <_Row>[], peek: seen.read);
      addTearDown(db.close);
      final version = await db.customSelect('PRAGMA user_version').getSingle();

      // What the file held before this (successful) start: still v2, nothing
      // of v3 half-written (the step's transaction rolled back), every row.
      expect(seen.version, 2);
      expect(seen.tables, isNot(contains('holidays')));
      expect(seen.columns['schedule_exceptions'], isNot(contains('reason')));
      expect(seen.columns['students'], isNot(contains('institution')));
      expect(seen.counts, <String, int>{
        'batches': 3,
        'schedule_exceptions': 5,
        'students': 2,
        'payments': 1,
        'attendance_records': 1,
      });

      // Now it migrated, losslessly.
      expect(version.data.values.first, 3);
      expect((await rowsById(db, 'payments'))['p1']!['receipt_no'], '2026-0001');
      expect((await rowsById(db, 'schedule_exceptions'))['ex-cancel']!['note'], 'Rain');
    });

    test('v1 -> v3 throws in the v3 step: the file stays v1 and the next start finishes', () async {
      final File file = await tempFile('v1_fail');
      debugBeforeMigrateToV3 = (_) async => throw StateError('boom');
      final AppDatabase failing = openV1File(file, v1Rows());
      await expectLater(failing.customSelect('SELECT 1').get(), _throwsBoom());
      await _closeQuietly(failing);
      debugBeforeMigrateToV3 = null;

      expect(File(preMigrationCopyPath(file.path, 1)).existsSync(), isTrue);
      final AppDatabase db = openV1File(file, const []);
      addTearDown(db.close);
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.first, 3);
      // The v2 step ran twice; receipt numbers are the same as a clean run.
      final nos = <String, Object?>{
        for (final r in await db.customSelect('SELECT id, receipt_no FROM payments').get())
          r.data['id']! as String: r.data['receipt_no'],
      };
      expect(nos['p-a1'], '2025-0001');
      expect(nos['p-c'], '2026-0003');
      expect(await db.select(db.places).get(), hasLength(1));
      await db.validateDatabaseSchema();
    });
  });

  group('v2 backups restore into v3', () {
    test('the v2 safety copy restores with v3 defaults', () async {
      final AppDatabase db = openV2File(await tempFile('v3_restore'), v2Rows());
      addTearDown(db.close);
      // A v3-only change that the restore must undo.
      await db.customStatement("UPDATE students SET institution = 'Ideal' WHERE id = 'st1'");
      await db.customStatement(
          "UPDATE schedule_exceptions SET reason = 'teacher', extra_type = 'makeup' WHERE id = 'ex-extra'");

      final String copyId = (await db.select(db.safetySnapshots).get()).single.id;
      final repo = DriftBackupRepository(
        db,
        SyncStamper(clock: FixedClock(DateTime.utc(2026, 11, 20, 9)), deviceId: 'dev-v3'),
        CenterTime.dhaka,
      );
      await repo.restoreSafetyCopy(copyId);

      final Map<String, Map<String, Object?>> ex = await rowsById(db, 'schedule_exceptions');
      expect(ex, hasLength(5));
      expect(ex['ex-extra']!['extra_type'], 'extra');
      expect(ex['ex-extra']!['reason'], isNull);
      expect(ex['ex-cancel']!['note'], 'Rain');
      expect((await rowsById(db, 'students'))['st1']!['institution'], isNull);
      expect((await rowsById(db, 'batches'))['b2']!['kind'], 'tuition');
      expect((await rowsById(db, 'places')).keys, containsAll(<String>[kDefaultPlaceId, 'pl2']));
    });
  });
}
