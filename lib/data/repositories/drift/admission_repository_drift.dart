import 'package:attendance_alamin/core/errors/app_exception.dart';
import 'package:attendance_alamin/core/errors/error_codes.dart';
import 'package:attendance_alamin/core/ids/ids.dart';
import 'package:attendance_alamin/core/time/center_time.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/data/db/app_database.dart';
import 'package:attendance_alamin/data/db/mappers.dart';
import 'package:attendance_alamin/data/repositories/admission_repository.dart';
import 'package:attendance_alamin/data/repositories/attendance_repository.dart';
import 'package:attendance_alamin/data/repositories/drift/people_common.dart';
import 'package:attendance_alamin/domain/admission/admission_summary.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/fee_period.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';
import 'package:drift/drift.dart' hide Batch;

/// Drift [AdmissionRepository]. Writes go through [AttendanceRepository]
/// (same database, so they join this repository's transactions) with no
/// marks.
class DriftAdmissionRepository implements AdmissionRepository {
  DriftAdmissionRepository(
    this._db, {
    required AttendanceRepository attendance,
    CenterTime center = CenterTime.dhaka,
  })  : _attendance = attendance,
        _center = center;

  final AppDatabase _db;
  final AttendanceRepository _attendance;
  final CenterTime _center;

  Future<void> _requireAdmission(String batchId) async {
    final b = await requireBatch(_db, batchId);
    if (BatchKind.parse(b.kind) != BatchKind.admission) {
      throw const ValidationException(ErrorCodes.admissionBatch,
          field: 'batchId');
    }
  }

  @override
  Future<void> markHeld(Occurrence occurrence) {
    return _db.transaction(() async {
      await _requireAdmission(occurrence.batchId);
      await _attendance.saveRollCall(
        occurrence: occurrence,
        statuses: const <String, AttendanceStatus>{},
        removeCancel: true,
      );
    });
  }

  @override
  Future<String> markHeldAdHoc({
    required String batchId,
    required LocalDate date,
    required int startMin,
    required int endMin,
  }) {
    return _db.transaction(() async {
      await _requireAdmission(batchId);
      return _attendance.saveAdHocRollCall(
        batchId: batchId,
        date: date,
        startMin: startMin,
        endMin: endMin,
        statuses: const <String, AttendanceStatus>{},
      );
    });
  }

  @override
  Future<void> unmarkHeld(String occ) => _attendance.deleteSession(occ);

  @override
  Future<bool> isHeld(String occ) async {
    final row = await (_db.select(_db.attendanceSessions)
          ..where((t) =>
              t.id.equals(Ids.sessionForOcc(occ)) & t.deletedAt.isNull()))
        .getSingleOrNull();
    return row != null;
  }

  @override
  Stream<Set<String>> watchHeldOccs(
          {required LocalDate from, required LocalDate to}) =>
      _db.watchComposite({_db.attendanceSessions, _db.batches}, () async {
        final admissionIds = {
          for (final b in await (_db.select(_db.batches)
                ..where((t) =>
                    t.deletedAt.isNull() &
                    t.kind.equals(BatchKind.admission.code)))
              .get())
            b.id,
        };
        if (admissionIds.isEmpty) return <String>{};
        final rows = await (_db.select(_db.attendanceSessions)
              ..where((t) =>
                  t.deletedAt.isNull() &
                  t.batchId.isIn(admissionIds) &
                  t.date.isBiggerOrEqualValue(from.toIso()) &
                  t.date.isSmallerOrEqualValue(to.toIso())))
            .get();
        return {for (final r in rows) r.occ};
      });

  Future<AdmissionMonthSummary> _load(YearMonth month, String? placeId) async {
    final batchRows = await (_db.select(_db.batches)
          ..where((t) =>
              t.deletedAt.isNull() & t.kind.equals(BatchKind.admission.code)))
        .get();
    if (batchRows.isEmpty) return AdmissionMonthSummary(month: month);
    final ids = [for (final b in batchRows) b.id];
    final feeRows = await (_db.select(_db.batchFees)
          ..where((t) => t.deletedAt.isNull() & t.batchId.isIn(ids))
          ..orderBy([(t) => OrderingTerm.asc(t.effectiveMonth)]))
        .get();
    final fees = <String, List<FeePeriod>>{};
    for (final r in feeRows) {
      (fees[r.batchId] ??= <FeePeriod>[]).add(feeFromRow(r));
    }
    final sessionRows = await (_db.select(_db.attendanceSessions)
          ..where((t) =>
              t.deletedAt.isNull() &
              t.batchId.isIn(ids) &
              t.date.isBiggerOrEqualValue(month.firstDay.toIso()) &
              t.date.isSmallerOrEqualValue(month.lastDay.toIso())))
        .get();
    return buildAdmissionMonthSummary(
      month: month,
      batches: [for (final b in batchRows) batchFromRow(b, _center)],
      feesByBatch: fees,
      sessions: [for (final s in sessionRows) sessionFromRow(s)],
      placeId: placeId,
    );
  }

  @override
  Stream<AdmissionMonthSummary> watchMonthSummary(YearMonth month,
          {String? placeId}) =>
      _db.watchComposite(
        {_db.batches, _db.batchFees, _db.attendanceSessions},
        () => _load(month, placeId),
      );

  @override
  Future<AdmissionMonthSummary> monthSummary(YearMonth month,
          {String? placeId}) =>
      _load(month, placeId);
}
