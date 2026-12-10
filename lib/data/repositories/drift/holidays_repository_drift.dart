import 'package:attendance_alamin/core/errors/app_exception.dart';
import 'package:attendance_alamin/core/errors/error_codes.dart';
import 'package:attendance_alamin/core/ids/ids.dart';
import 'package:attendance_alamin/core/time/center_time.dart';
import 'package:attendance_alamin/data/db/app_database.dart';
import 'package:attendance_alamin/data/db/mappers.dart';
import 'package:attendance_alamin/data/db/sync_stamper.dart';
import 'package:attendance_alamin/data/repositories/drift/holiday_apply.dart';
import 'package:attendance_alamin/data/repositories/drift/structure_store.dart';
import 'package:attendance_alamin/data/repositories/holidays_repository.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/holiday.dart';
import 'package:drift/drift.dart' hide Batch;

/// `holiday_batches` id of ([holidayId], [batchId]).
String holidayBatchId(String holidayId, String batchId) =>
    Ids.v5('hb:$holidayId:$batchId');

class DriftHolidaysRepository implements HolidaysRepository {
  DriftHolidaysRepository(
    this._db,
    SyncStamper stamper, {
    CenterTime center = CenterTime.dhaka,
  })  : _stamper = stamper,
        _store = StructureStore(_db, stamper, center);

  final AppDatabase _db;
  final SyncStamper _stamper;
  final StructureStore _store;

  // ------------------------------------------------------------ reads

  @override
  Stream<List<Holiday>> watchAll() => _db.watchComposite(
      {_db.holidays, _db.holidayBatches}, () => loadHolidays(_db));

  @override
  Future<List<Holiday>> getAll() => loadHolidays(_db);

  @override
  Future<Holiday?> getById(String id) async {
    for (final h in await loadHolidays(_db)) {
      if (h.id == id) return h;
    }
    return null;
  }

  @override
  Future<int> cancelledCount(String id) async {
    final rows = await (_db.select(_db.scheduleExceptions)
          ..where((t) =>
              t.holidayId.equals(id) &
              t.deletedAt.isNull() &
              t.kind.equals(ExceptionKind.cancel.name)))
        .get();
    return rows.length;
  }

  // ------------------------------------------------------------ writes

  @override
  Future<String> create(HolidayDraft draft) async {
    final clean = _validated(draft);
    return _db.transaction(() async {
      await _requireBatches(clean);
      final id = Ids.v4();
      final now = _stamper.nowMs();
      final h = _holiday(id, clean, now);
      await _db.into(_db.holidays).insert(holidayToCompanion(h).copyWith(
            createdAt: Value(now),
            updatedAt: Value(now),
            deviceId: Value(_stamper.deviceId),
            rev: const Value(1),
          ));
      await _writeBatchList(id, h.scope == HolidayScope.custom ? h.batchIds : const <String>{});
      await applyHoliday(_store, h);
      return id;
    });
  }

  @override
  Future<void> update(String id, HolidayDraft draft) async {
    final clean = _validated(draft);
    await _db.transaction(() async {
      final old = await _requireHoliday(id);
      await _requireBatches(clean);
      await revertHoliday(_store, id);
      final h = _holiday(id, clean, old.createdAt);
      await (_db.update(_db.holidays)..where((t) => t.id.equals(id)))
          .write(holidayToCompanion(h).copyWith(
        updatedAt: Value(_stamper.nextUpdatedAt(old.updatedAt)),
        rev: Value(_stamper.nextRev(old.rev)),
        deviceId: Value(_stamper.deviceId),
      ));
      await _writeBatchList(id, h.scope == HolidayScope.custom ? h.batchIds : const <String>{});
      await applyHoliday(_store, h);
      await applyAllHolidays(_store, exceptHolidayId: id);
    });
  }

  @override
  Future<void> delete(String id) async {
    await _db.transaction(() async {
      final old = await _requireHoliday(id);
      await revertHoliday(_store, id);
      await _store.tombstoneWhere(_db.holidayBatches, 'holiday_id', [id]);
      final ts = _stamper.nextUpdatedAt(old.updatedAt);
      await (_db.update(_db.holidays)..where((t) => t.id.equals(id)))
          .write(HolidaysCompanion(
        deletedAt: Value(ts),
        updatedAt: Value(ts),
        rev: Value(_stamper.nextRev(old.rev)),
        deviceId: Value(_stamper.deviceId),
      ));
      await applyAllHolidays(_store, exceptHolidayId: id);
    });
  }

  @override
  Future<int> previewCount(HolidayDraft draft, {String? replacingId}) async {
    final clean = _validated(draft);
    int? count;
    try {
      await _db.transaction(() async {
        await _requireBatches(clean);
        if (replacingId != null) await revertHoliday(_store, replacingId);
        count = await applyHoliday(
            _store, _holiday(replacingId ?? '__preview__', clean, 0));
        throw const _Rollback();
      });
    } on _Rollback {
      // expected: the trial run is always rolled back
    }
    return count ?? 0;
  }

  // ------------------------------------------------------------ helpers

  static Holiday _holiday(String id, HolidayDraft d, int createdAtMs) => Holiday(
        id: id,
        start: d.start,
        end: d.end,
        reason: d.reason,
        scope: d.scope,
        batchIds: d.scope == HolidayScope.custom ? d.batchIds : const <String>{},
        createdAtMs: createdAtMs,
      );

  static HolidayDraft _validated(HolidayDraft d) {
    if (d.end.isBefore(d.start) || d.start.daysUntil(d.end) + 1 > kMaxHolidayDays) {
      throw const ValidationException(ErrorCodes.dateInvalid, field: 'end');
    }
    if (d.scope == HolidayScope.custom && d.batchIds.isEmpty) {
      throw ArgumentError.value(d.batchIds, 'batchIds', 'custom scope needs batches');
    }
    final reason = StructureStore.cleanNote(d.reason);
    return HolidayDraft(
      start: d.start,
      end: d.end,
      scope: d.scope,
      reason: reason,
      batchIds: d.scope == HolidayScope.custom ? d.batchIds : const <String>{},
    );
  }

  Future<void> _requireBatches(HolidayDraft d) async {
    for (final id in d.batchIds) {
      await _store.requireBatch(id);
    }
  }

  Future<HolidayRow> _requireHoliday(String id) async {
    final row = await (_db.select(_db.holidays)
          ..where((t) => t.id.equals(id) & t.deletedAt.isNull()))
        .getSingleOrNull();
    if (row == null) {
      throw NotFoundException(ErrorCodes.notFound, detail: 'holiday $id');
    }
    return row;
  }

  /// Makes [batchIds] the holiday's live batch list (deterministic ids:
  /// removed ones are tombstoned, re-added ones revived).
  Future<void> _writeBatchList(String holidayId, Set<String> batchIds) async {
    final rows = await (_db.select(_db.holidayBatches)
          ..where((t) => t.holidayId.equals(holidayId)))
        .get();
    final byBatch = {for (final r in rows) r.batchId: r};
    for (final r in rows) {
      if (r.deletedAt == null && !batchIds.contains(r.batchId)) {
        final ts = _stamper.nextUpdatedAt(r.updatedAt);
        await (_db.update(_db.holidayBatches)..where((t) => t.id.equals(r.id)))
            .write(HolidayBatchesCompanion(
          deletedAt: Value(ts),
          updatedAt: Value(ts),
          rev: Value(_stamper.nextRev(r.rev)),
          deviceId: Value(_stamper.deviceId),
        ));
      }
    }
    for (final batchId in batchIds) {
      final old = byBatch[batchId];
      if (old == null) {
        final now = _stamper.nowMs();
        await _db.into(_db.holidayBatches).insert(HolidayBatchesCompanion(
              id: Value(holidayBatchId(holidayId, batchId)),
              holidayId: Value(holidayId),
              batchId: Value(batchId),
              createdAt: Value(now),
              updatedAt: Value(now),
              deviceId: Value(_stamper.deviceId),
              rev: const Value(1),
            ));
      } else if (old.deletedAt != null) {
        await (_db.update(_db.holidayBatches)..where((t) => t.id.equals(old.id)))
            .write(HolidayBatchesCompanion(
          deletedAt: const Value<int?>(null),
          updatedAt: Value(_stamper.nextUpdatedAt(old.updatedAt)),
          rev: Value(_stamper.nextRev(old.rev)),
          deviceId: Value(_stamper.deviceId),
        ));
      }
    }
  }
}

class _Rollback implements Exception {
  const _Rollback();
}
