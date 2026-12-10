// Providers of admission batches (v1.1 feedback item 12): the month summary
// (classes held and money earned, per batch and per place) and one batch's
// "class held" sessions of a month. Nothing here touches widgets.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/data/repositories/attendance_repository.dart';
import 'package:attendance_alamin/data/repositories/people_providers.dart';
import 'package:attendance_alamin/domain/admission/admission_summary.dart';
import 'package:attendance_alamin/domain/models/attendance.dart';

/// A month and a place (null = every place), a structural family key.
typedef AdmissionMonthKey = ({YearMonth month, String? placeId});

/// Classes held and money earned by the admission batches in a month.
final admissionMonthSummaryProvider =
    StreamProvider.family<AdmissionMonthSummary, AdmissionMonthKey>((ref, key) => ref
        .watch(admissionRepositoryProvider)
        .watchMonthSummary(key.month, placeId: key.placeId));

/// One batch and a month, a structural family key.
typedef AdmissionBatchMonthKey = ({String batchId, YearMonth month});

/// The "class held" sessions of one admission batch in a month, by date then
/// start time.
final admissionHeldSessionsProvider =
    StreamProvider.family<List<AttendanceSession>, AdmissionBatchMonthKey>((ref, key) => ref
        .watch(attendanceRepositoryProvider)
        .watchSummaries(batchId: key.batchId, from: key.month.firstDay, to: key.month.lastDay)
        .map((List<SessionSummary> list) => <AttendanceSession>[
              for (final SessionSummary s in list) s.session,
            ]));

/// The month of one batch in [summary], or null when it is not listed.
AdmissionBatchMonth? admissionBatchIn(AdmissionMonthSummary? summary, String batchId) {
  if (summary == null) return null;
  for (final AdmissionBatchMonth b in summary.batches) {
    if (b.batch.id == batchId) return b;
  }
  return null;
}
