import 'package:attendance_alamin/data/db/tables/sync_columns.dart';
import 'package:drift/drift.dart';

/// `subjects` (Arch 3.2).
@DataClassName('SubjectRow')
@TableIndex(name: 'idx_subjects_deleted_sort', columns: {#deletedAt, #sortOrder})
class Subjects extends Table with SyncColumns {
  TextColumn get name => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  IntColumn get archivedAt => integer().nullable()();
  TextColumn get notes => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// `places` (schema v2): where classes happen. `archived_at` hides a place
/// from pickers; rows are never hard-deleted. The default place
/// (`kDefaultPlaceId`) is seeded by `onCreate` and by the v1 -> v2 migration.
@DataClassName('PlaceRow')
class Places extends Table with SyncColumns {
  TextColumn get name => text()();
  TextColumn get phone => text().nullable()();
  TextColumn get address => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  IntColumn get archivedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// `batches` (Arch 3.2). `reminder_lead_min`: NULL = global default, 0 = off.
///
/// Schema v2 adds `kind` (`batch` | `tuition`) and `place_id` (the place; no
/// foreign key, because SQLite cannot `ADD COLUMN` a NOT NULL reference with a
/// non-null default; the repositories keep it valid). The `place_id` default
/// literal must equal `kDefaultPlaceId` (domain/models/place.dart).
///
/// Schema v3 adds kind `admission` plus `pay_type` (`monthly` | `per_class`,
/// admission batches only, else NULL) and `per_class_rate` (taka, NULL unless
/// paid per class). Unknown codes read leniently (`AdmissionPayType.parse`).
@DataClassName('BatchRow')
@TableIndex(name: 'idx_batches_subject', columns: {#subjectId})
class Batches extends Table with SyncColumns {
  TextColumn get subjectId => text().references(Subjects, #id)();
  TextColumn get name => text()();
  TextColumn get billingType => text()();
  IntColumn get reminderLeadMin => integer().nullable()();
  IntColumn get archivedAt => integer().nullable()();
  IntColumn get sortOrder => integer()();
  TextColumn get notes => text().nullable()();
  TextColumn get kind => text().withDefault(const Constant('batch'))();
  TextColumn get placeId => text()
      .withDefault(const Constant('00000000-0000-4000-8000-00000000d1ac'))();
  TextColumn get payType => text().nullable()();
  IntColumn get perClassRate => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
        "CHECK (billing_type IN ('prepaid','postpaid'))",
        'CHECK (reminder_lead_min IS NULL OR reminder_lead_min BETWEEN 0 AND 720)',
      ];
}

/// `batch_slots`: one weekly recurring class (ISO weekday, `[start, end)`
/// minutes, inclusive validity dates). No uniqueness on (batch, weekday).
@DataClassName('SlotRow')
@TableIndex(name: 'idx_batch_slots_weekday', columns: {#weekday})
@TableIndex(name: 'idx_batch_slots_batch', columns: {#batchId})
class BatchSlots extends Table with SyncColumns {
  TextColumn get batchId => text().references(Batches, #id)();
  IntColumn get weekday => integer()();
  IntColumn get startMin => integer()();
  IntColumn get endMin => integer()();
  TextColumn get validFrom => text().nullable()();
  TextColumn get validTo => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
        'CHECK (weekday BETWEEN 1 AND 7)',
        'CHECK (0 <= start_min AND start_min < end_min AND end_min <= 1440)',
      ];
}

/// `schedule_exceptions`: cancel / reschedule (id = v5("exc:"+occ)) or extra
/// class (id = v4, occurrence `x.<id>`).
///
/// Schema v3 adds `reason` (`students` | `teacher` | `holiday` | `other`,
/// NULL on older cancels), `reason_text`, `extra_type` (`extra` | `makeup`)
/// and `holiday_id` (the holiday that made a cancel; no foreign key, like
/// `batches.place_id`, the holidays repository keeps it valid). A cancel may
/// keep `new_*` (a rescheduled class a holiday cancelled).
@DataClassName('ExceptionRow')
@TableIndex(name: 'idx_schedule_exceptions_original_date', columns: {#originalDate})
@TableIndex(name: 'idx_schedule_exceptions_new_date', columns: {#newDate})
@TableIndex(name: 'idx_schedule_exceptions_batch', columns: {#batchId})
class ScheduleExceptions extends Table with SyncColumns {
  TextColumn get batchId => text().references(Batches, #id)();
  TextColumn get kind => text()();
  TextColumn get slotId => text().nullable().references(BatchSlots, #id)();
  TextColumn get originalDate => text().nullable()();
  TextColumn get newDate => text().nullable()();
  IntColumn get newStartMin => integer().nullable()();
  IntColumn get newEndMin => integer().nullable()();
  TextColumn get note => text().nullable()();
  TextColumn get reason => text().nullable()();
  TextColumn get reasonText => text().nullable()();
  TextColumn get extraType => text().withDefault(const Constant('extra'))();
  TextColumn get holidayId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
        "CHECK (kind IN ('cancel','reschedule','extra'))",
        "CHECK ((kind = 'cancel' AND slot_id IS NOT NULL AND original_date IS NOT NULL) "
            "OR (kind = 'reschedule' AND slot_id IS NOT NULL AND original_date IS NOT NULL "
            'AND new_date IS NOT NULL AND new_start_min IS NOT NULL AND new_end_min IS NOT NULL) '
            "OR (kind = 'extra' AND slot_id IS NULL AND original_date IS NULL "
            'AND new_date IS NOT NULL AND new_start_min IS NOT NULL AND new_end_min IS NOT NULL))',
        'CHECK (new_start_min IS NULL OR new_end_min IS NULL '
            'OR (0 <= new_start_min AND new_start_min < new_end_min AND new_end_min <= 1440))',
      ];
}

/// `batch_fees`: fee history, id = v5("fee:"+batch_id+":"+month). The fee for
/// month M is the row with the greatest `effective_month <= M`.
@DataClassName('BatchFeeRow')
@TableIndex(name: 'idx_batch_fees_batch_month', columns: {#batchId, #effectiveMonth})
class BatchFees extends Table with SyncColumns {
  TextColumn get batchId => text().references(Batches, #id)();
  IntColumn get effectiveMonth => integer()();
  IntColumn get amount => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
        'CHECK (amount >= 0)',
      ];
}

/// `holidays` (schema v3): a stored holiday. `start_date` / `end_date` are
/// inclusive `YYYY-MM-DD`; `scope` is `all` | `batches` | `tuitions` |
/// `custom` (the batches in `holiday_batches`). The cancels it made carry its
/// id in `schedule_exceptions.holiday_id`.
@DataClassName('HolidayRow')
@TableIndex(name: 'idx_holidays_start', columns: {#startDate})
class Holidays extends Table with SyncColumns {
  TextColumn get startDate => text()();
  TextColumn get endDate => text()();
  TextColumn get reason => text().nullable()();
  TextColumn get scope => text().withDefault(const Constant('all'))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
        'CHECK (start_date <= end_date)',
      ];
}

/// `holiday_batches` (schema v3): the batches of a `custom` holiday,
/// id = v5("hb:"+holiday_id+":"+batch_id).
@DataClassName('HolidayBatchRow')
@TableIndex(name: 'idx_holiday_batches_holiday', columns: {#holidayId})
class HolidayBatches extends Table with SyncColumns {
  TextColumn get holidayId => text().references(Holidays, #id)();
  TextColumn get batchId => text().references(Batches, #id)();

  @override
  Set<Column> get primaryKey => {id};
}
