import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/domain/admission/admission_summary.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';

/// Admission batches (schema v3, v1.1 feedback item 12): the teacher's own
/// classes at a coaching centre. No students, no marks, no dues: a class is
/// "held" when it has an attendance session with zero marks (session id
/// `v5("ses:"+occ)`, like any roll call). Every write throws
/// `admissionBatch` for a batch that is not an admission batch, plus the
/// roll-call errors (`rollCallFutureDate`, `batchArchived`,
/// `slotTimeInvalid`, `NotFoundException`).
abstract interface class AdmissionRepository {
  /// Marks a scheduled (regular / rescheduled / extra) class held. Marking
  /// it again is a no-op. A cancelled class marked held is un-cancelled (it
  /// happened after all).
  Future<void> markHeld(Occurrence occurrence);

  /// A class on a day without a scheduled one (no fixed weekdays): creates
  /// an extra class (clash-checked) and marks it held, in one transaction.
  /// Returns its occurrence id `x.<id>`.
  Future<String> markHeldAdHoc({
    required String batchId,
    required LocalDate date,
    required int startMin,
    required int endMin,
  });

  /// Takes the "held" mark back (tombstones the session). The class itself
  /// stays (delete an ad-hoc one with `ScheduleRepository.deleteExtra`).
  /// Throws `NotFoundException` when it was not marked.
  Future<void> unmarkHeld(String occ);

  /// Whether [occ] is marked held.
  Future<bool> isHeld(String occ);

  /// Occurrence ids marked held in [from]..[to] (inclusive), for Today / the
  /// week view. Re-emits after every change.
  Stream<Set<String>> watchHeldOccs({required LocalDate from, required LocalDate to});

  /// Classes held and money earned in [month] per admission batch and per
  /// place ([placeId] = one place only; null = all), see
  /// `buildAdmissionMonthSummary`. Re-emits after batch, fee or session
  /// changes.
  Stream<AdmissionMonthSummary> watchMonthSummary(YearMonth month, {String? placeId});

  /// One-shot [watchMonthSummary].
  Future<AdmissionMonthSummary> monthSummary(YearMonth month, {String? placeId});
}
