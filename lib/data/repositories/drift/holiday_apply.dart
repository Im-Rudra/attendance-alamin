// Applying stored holidays (schema v3, v1.1 feedback item 5) to the schedule:
// shared by the holidays repository (create / update / delete) and by the
// batches and schedule repositories (a batch created inside a holiday, new
// weekly slots, an un-archived batch). Every function expects to run inside
// `db.transaction` and writes through [StructureStore] (sync columns stamped,
// nothing hard-deleted).

import 'package:attendance_alamin/core/ids/ids.dart';
import 'package:attendance_alamin/core/time/date_range.dart';
import 'package:attendance_alamin/data/db/app_database.dart';
import 'package:attendance_alamin/data/db/mappers.dart';
import 'package:attendance_alamin/data/repositories/drift/structure_store.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/holiday.dart';
import 'package:attendance_alamin/domain/models/schedule.dart';
import 'package:attendance_alamin/domain/schedule/schedule_engine.dart';
import 'package:drift/drift.dart' hide Batch;

/// Every live holiday with its live custom batch list, latest first (start
/// date desc, then created desc, then id).
Future<List<Holiday>> loadHolidays(AppDatabase db) async {
  final rows = await (db.select(db.holidays)
        ..where((t) => t.deletedAt.isNull()))
      .get();
  final links = await (db.select(db.holidayBatches)
        ..where((t) => t.deletedAt.isNull()))
      .get();
  final byHoliday = <String, Set<String>>{};
  for (final l in links) {
    (byHoliday[l.holidayId] ??= <String>{}).add(l.batchId);
  }
  final out = [
    for (final r in rows)
      holidayFromRow(r, batchIds: byHoliday[r.id] ?? const <String>{}),
  ];
  out.sort((a, b) {
    var c = b.start.compareTo(a.start);
    if (c != 0) return c;
    c = b.createdAtMs.compareTo(a.createdAtMs);
    return c != 0 ? c : a.id.compareTo(b.id);
  });
  return out;
}

/// Occurrence ids with a live saved roll call dated in [range] (a class that
/// was held is never cancelled by a holiday).
Future<Set<String>> _heldOccs(AppDatabase db, DateRange range) async {
  final rows = await (db.select(db.attendanceSessions)
        ..where((t) =>
            t.deletedAt.isNull() &
            t.date.isBiggerOrEqualValue(range.start.toIso()) &
            t.date.isSmallerOrEqualValue(range.end.toIso())))
      .get();
  return {for (final r in rows) r.occ};
}

/// Cancels the classes [h] covers (see `HolidaysRepository`): every regular
/// occurrence without an exception of its own, and every rescheduled class
/// whose new date is in the holiday (its reschedule becomes a cancel that
/// keeps the new date and times). Skipped: archived or uncovered batches,
/// extra classes, held classes (live roll call), and classes the teacher
/// restored by hand (a tombstoned cancel that still names a holiday).
/// [onlyBatchIds] limits it to some batches. Returns the number of classes
/// cancelled.
Future<int> applyHoliday(StructureStore s, Holiday h,
    {Set<String>? onlyBatchIds}) async {
  final range = DateRange(h.start, h.end);
  if (range.isEmpty) return 0;
  final all = await s.loadSchedules();
  final held = await _heldOccs(s.db, range);
  var count = 0;
  for (final bs in all) {
    if (bs.batch.archived) continue;
    if (onlyBatchIds != null && !onlyBatchIds.contains(bs.batch.id)) continue;
    if (!h.covers(bs.batch)) continue;
    final own = {for (final e in bs.exceptions) e.id: e};
    final expanded = ScheduleEngine.expand(range: range, batches: [bs]);
    for (final o in expanded.occurrences) {
      final slotId = o.slotId;
      if (o.kind == OccurrenceKind.extra || slotId == null) continue;
      if (held.contains(o.occ)) continue;
      final id = Ids.exceptionForOcc(o.occ);
      if (o.kind == OccurrenceKind.regular) {
        final row = await s.exceptionRowAnyState(id);
        if (row != null && row.deletedAt != null && row.holidayId != null) {
          continue; // restored by hand from a holiday: leave it
        }
        await s.putException(ScheduleException(
          id: id,
          batchId: o.batchId,
          kind: ExceptionKind.cancel,
          slotId: slotId,
          originalDate: o.date,
          reason: CancelReason.holiday,
          reasonText: h.reason,
          holidayId: h.id,
        ));
      } else {
        final old = own[id];
        if (old == null) continue;
        await s.putException(ScheduleException(
          id: id,
          batchId: o.batchId,
          kind: ExceptionKind.cancel,
          slotId: slotId,
          originalDate: old.originalDate ?? o.originalDate,
          newDate: old.newDate,
          newStartMin: old.newStartMin,
          newEndMin: old.newEndMin,
          note: old.note,
          reason: CancelReason.holiday,
          reasonText: h.reason,
          holidayId: h.id,
        ));
      }
      count++;
    }
  }
  return count;
}

/// Takes back every live cancel made by holiday [holidayId]: a cancelled
/// reschedule becomes the reschedule again, any other cancel is tombstoned
/// with its holiday id cleared (so it is not mistaken for a class the
/// teacher restored by hand). Returns the number of classes restored.
Future<int> revertHoliday(StructureStore s, String holidayId) async {
  final db = s.db;
  final rows = await (db.select(db.scheduleExceptions)
        ..where((t) =>
            t.holidayId.equals(holidayId) &
            t.deletedAt.isNull() &
            t.kind.equals(ExceptionKind.cancel.name)))
      .get();
  for (final r in rows) {
    final ex = exceptionFromRow(r);
    if (ex.newDate != null && ex.newStartMin != null && ex.newEndMin != null) {
      await s.putException(ScheduleException(
        id: ex.id,
        batchId: ex.batchId,
        kind: ExceptionKind.reschedule,
        slotId: ex.slotId,
        originalDate: ex.originalDate,
        newDate: ex.newDate,
        newStartMin: ex.newStartMin,
        newEndMin: ex.newEndMin,
        note: ex.note,
      ));
      continue;
    }
    final ts = s.stamper.nextUpdatedAt(r.updatedAt);
    await (db.update(db.scheduleExceptions)..where((t) => t.id.equals(r.id)))
        .write(ScheduleExceptionsCompanion(
      holidayId: const Value<String?>(null),
      deletedAt: Value(ts),
      updatedAt: Value(ts),
      rev: Value(s.stamper.nextRev(r.rev)),
      deviceId: Value(s.stamper.deviceId),
    ));
  }
  return rows.length;
}

/// Applies every live holiday (except [exceptHolidayId]) again, optionally to
/// some batches only. Returns the number of classes cancelled.
Future<int> applyAllHolidays(StructureStore s,
    {Set<String>? onlyBatchIds, String? exceptHolidayId}) async {
  var count = 0;
  for (final h in await loadHolidays(s.db)) {
    if (h.id == exceptHolidayId) continue;
    count += await applyHoliday(s, h, onlyBatchIds: onlyBatchIds);
  }
  return count;
}

/// The resolver for batches made or changed after a holiday was stored: a
/// new batch, new weekly slots, an un-archived batch. Call at the end of the
/// write's transaction.
Future<int> applyHolidaysToBatch(StructureStore s, String batchId) =>
    applyAllHolidays(s, onlyBatchIds: {batchId});
