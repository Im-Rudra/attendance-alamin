import 'dart:typed_data';

import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/data/repositories/delete_impact.dart';
import 'package:attendance_alamin/domain/models/drafts.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/student.dart';

export 'package:attendance_alamin/data/repositories/delete_impact.dart';

/// Largest stored student photo (JPEG bytes), matching the DB CHECK.
const int kMaxPhotoBytes = 204800;

/// Longest institution name (schema v3), in characters after trimming.
const int kMaxInstitutionLength = 100;

/// Students and their photos (plan M4-B). Reads skip tombstones; every write
/// stamps sync columns. Expected failures throw `AppException` subclasses.
abstract interface class StudentsRepository {
  /// Live students (optionally one status), sorted by roll (numeric first),
  /// then name.
  Stream<List<Student>> watchAll({StudentStatus? status});
  Stream<Student?> watchById(String id);
  Future<Student?> getById(String id);

  /// Live students with the same name (trimmed, case-insensitive) or whose
  /// phone / guardian phone equals [phone] (normalised).
  Future<List<Student>> findDuplicates({required String name, String? phone});

  /// Suggestions for the institution field (schema v3): the distinct
  /// institutions of live students, most used first
  /// (`distinctInstitutions`). Re-emits after every student change.
  Stream<List<String>> watchInstitutions();

  /// One-shot [watchInstitutions].
  Future<List<String>> institutions();

  /// Max numeric roll + 1, zero-padded to 2 (`'01'` when there is none).
  Future<String> nextRoll();

  /// Validates (name, phones, institution) and returns the new id. Status =
  /// active. The institution (schema v3) is trimmed, inner spaces collapsed;
  /// blank = none; longer than [kMaxInstitutionLength] throws `nameTooLong`
  /// (field `institution`).
  Future<String> create(StudentDraft d);

  /// Replaces every draft field, institution included (a draft without one
  /// clears it: forms must pass the current value).
  Future<void> update(String id, StudentDraft d);

  /// Status left from [on]; every open enrollment ends on [on] with the LBM
  /// from [lastBillableByEnrollment] or, when absent, the Product 3.2 default
  /// (`DuesEngine.defaultLastBillableMonth(on)`). One transaction.
  Future<void> markLeft(String id,
      {required LocalDate on,
      required Map<String, YearMonth> lastBillableByEnrollment});

  /// Status active again. Re-opens the enrollments that ended with the leave
  /// (clears LBM and end date): those in [enrollmentIds] when given (an id
  /// that did not end with the leave is ignored; one in a finished batch
  /// throws `batchArchived`), else every one whose batch is not finished.
  /// [newBatchId] also enrols them in that batch from [on] (billing from
  /// that month; a finished batch throws `batchArchived`, one they are
  /// already in `duplicateOpenEnrollment`). Returns the number of distinct
  /// gap months of the re-opened enrollments (after the LBM, before the
  /// month of [on], default today); with [waiveGap] they are waived. [on]
  /// ("back from") before the leave date throws `dateInvalid`. One
  /// transaction.
  Future<int> rejoin(String id,
      {required bool waiveGap,
      LocalDate? on,
      Set<String>? enrollmentIds,
      String? newBatchId});

  Future<Uint8List?> getPhoto(String id);

  /// `null` (or empty) removes the photo. More than [kMaxPhotoBytes] throws
  /// `photoTooLarge`.
  Future<void> setPhoto(String id, Uint8List? jpeg);

  /// sessions = attendance marks, payments = receipts, students = 1.
  Future<DeleteImpact> deleteImpact(String id);

  /// Tombstones the student with its enrollments, fee overrides, payments,
  /// attendance marks and photo (all with the same `deleted_at` stamp).
  Future<void> softDelete(String id);

  /// Undoes [softDelete] for each of [ids]: the student and exactly the rows
  /// that delete took with it (same stamp) come back. Rows deleted earlier
  /// on their own stay deleted. Ids that are live or unknown are skipped.
  Future<void> restore(List<String> ids);
}
