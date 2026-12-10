// v1.1 feedback 6 + 10 on the drift students repository: restore() undoes
// exactly what softDelete() took, and rejoin re-opens only the chosen
// enrolments (never a finished batch) or joins a different batch.

import 'dart:typed_data';

import 'package:attendance_alamin/core/errors/error_codes.dart';
import 'package:attendance_alamin/data/repositories/students_repository.dart';
import 'package:attendance_alamin/domain/models/enrollment.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/schedule/occ_id.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'people_harness.dart';

void main() {
  group('restore', () {
    test('brings back exactly what the delete took', () async {
      final h = PeopleHarness(today: '2026-11-21');
      await h.seedBatches();
      final r = await h.enrolled('Rahim', fbm: 202609, feeOverride: 900);
      final keep = await h.enrolled('Karim', fbm: 202610);
      await h.payments.record(h.draft(r.student, r.enrollment, {202609: 900}));
      final gone = await h.payments.record(h.draft(r.student, r.enrollment, {202610: 900}));
      await h.payments.record(h.draft(r.student, r.enrollment, {202611: 900}));
      await h.payments.waive(r.enrollment, ym(202612));
      await h.students.setPhoto(r.student, Uint8List.fromList([7]));
      final date = d('2026-11-21');
      await h.attendance.saveRollCall(
        occurrence: Occurrence(
            occ: OccId.regular(slotPhySat, date), batchId: batPhy, date: date, startMin: 960, endMin: 1020,
            kind: OccurrenceKind.regular, slotId: slotPhySat, originalDate: date),
        statuses: {r.student: AttendanceStatus.present, keep.student: AttendanceStatus.absent},
      );
      // Deleted on its own earlier: must stay deleted after the undo.
      h.clock.tick();
      await h.payments.deleteReceipt(gone);

      h.clock.tick();
      await h.students.softDelete(r.student);
      expect(await h.students.getById(r.student), isNull);

      h.clock.tick();
      await h.students.restore([r.student]);

      final s = await h.students.getById(r.student);
      expect(s?.name, 'Rahim');
      expect(s?.hasPhoto, isTrue);
      expect(await h.students.getPhoto(r.student), [7]);
      expect((await h.enrollments.watchForStudent(r.student).first).map((Enrollment e) => e.id), [r.enrollment]);
      expect(await h.enrollments.watchOverrides(r.enrollment).first, isNotEmpty);
      final pays = await h.payments.watchForStudent(r.student).first;
      expect(pays.where((p) => !p.waived).map((p) => p.billingMonth.toInt()).toSet(), {202609, 202611});
      expect(pays.where((p) => p.waived).map((p) => p.billingMonth.toInt()), [202612]);
      expect(pays.any((p) => p.receiptId == gone), isFalse, reason: 'deleted before, stays deleted');
      final marks = await h.attendance.watchRecords().first;
      expect(marks.map((m) => m.studentId).toSet(), {r.student, keep.student});
      final row = (await h.db.select(h.db.students).get()).firstWhere((x) => x.id == r.student);
      expect((row.deletedAt, row.updatedAt, row.deviceId), (null, h.stamper.nowMs(), dev));
      expect(await h.students.deleteImpact(r.student), const DeleteImpact(sessions: 1, payments: 2, students: 1));
    });

    test('several at once; live and unknown ids are skipped', () async {
      final h = PeopleHarness();
      await h.seedBatches();
      final a = await h.enrolled('A');
      final b = await h.enrolled('B');
      final c = await h.addStudent('C');
      await h.students.softDelete(a.student);
      await h.students.softDelete(b.student);
      await h.students.restore([a.student, b.student, c, 'missing']);
      expect((await h.students.watchAll().first).map((s) => s.name), ['A', 'B', 'C']);
      expect(await h.enrollments.watchForStudent(b.student).first, hasLength(1));
      final cRow = (await h.db.select(h.db.students).get()).firstWhere((x) => x.id == c);
      expect(cRow.rev, 1, reason: 'a live student is not touched');
    });
  });

  group('rejoin choices', () {
    Future<({PeopleHarness h, String student, String phy, String chem})> leftFromBoth() async {
      final h = PeopleHarness(today: '2026-08-05');
      await h.seedBatches();
      final r = await h.enrolled('Rahim', fbm: 202606);
      final chem = await h.enrollments.enroll(
          studentId: r.student, batchId: batChem, joinDate: d('2026-06-01'), startMonth: ym(202606));
      await h.students.markLeft(r.student, on: d('2026-08-05'), lastBillableByEnrollment: const {}); // LBM Jul
      h.setToday('2026-11-20');
      return (h: h, student: r.student, phy: r.enrollment, chem: chem);
    }

    Future<Map<String, Enrollment>> byId(PeopleHarness h, String student) async => {
          for (final e in await h.enrollments.watchForStudent(student).first) e.id: e,
        };

    test('only the chosen enrolments re-open; the gap counts only them', () async {
      final x = await leftFromBoth();
      final gap = await x.h.students.rejoin(x.student, waiveGap: true, enrollmentIds: {x.chem});
      expect(gap, 3);
      final e = await byId(x.h, x.student);
      expect(e[x.chem]?.endDate, isNull);
      expect(e[x.phy]?.endDate, d('2026-08-05'), reason: 'not chosen: stays ended');
      final waived = {
        for (final p in await x.h.payments.watchForStudent(x.student).first)
          if (p.waived) p.enrollmentId,
      };
      expect(waived, {x.chem});
      expect((await x.h.students.getById(x.student))?.status, StudentStatus.active);
    });

    test('none chosen: active again with nothing re-opened', () async {
      final x = await leftFromBoth();
      expect(await x.h.students.rejoin(x.student, waiveGap: true, enrollmentIds: <String>{}), 0);
      final e = await byId(x.h, x.student);
      expect(e.values.every((Enrollment en) => en.endDate != null), isTrue);
      expect((await x.h.students.getById(x.student))?.status, StudentStatus.active);
    });

    test('a finished batch is never re-opened by default and refused when chosen', () async {
      final x = await leftFromBoth();
      await x.h.archiveBatch(batChem);
      await expectLater(
          x.h.students.rejoin(x.student, waiveGap: false, enrollmentIds: {x.chem}), throwsCode(ErrorCodes.batchArchived));
      expect((await x.h.students.getById(x.student))?.status, StudentStatus.left, reason: 'rolled back');

      await x.h.students.rejoin(x.student, waiveGap: false);
      final e = await byId(x.h, x.student);
      expect(e[x.phy]?.endDate, isNull);
      expect(e[x.chem]?.endDate, d('2026-08-05'));
    });

    test('join a different batch instead: a new enrolment from the back-from day', () async {
      final h = PeopleHarness(today: '2026-08-05');
      await h.seedBatches();
      final r = await h.enrolled('Rahim', fbm: 202606);
      await h.students.markLeft(r.student, on: d('2026-08-05'), lastBillableByEnrollment: const {});
      h.setToday('2026-11-20');

      final gap = await h.students.rejoin(r.student,
          waiveGap: true, on: d('2026-11-10'), enrollmentIds: <String>{}, newBatchId: batChem);
      expect(gap, 0);
      final all = await h.enrollments.watchForStudent(r.student).first;
      final fresh = all.singleWhere((Enrollment e) => e.batchId == batChem);
      expect((fresh.joinDate, fresh.startMonth, fresh.endDate), (d('2026-11-10'), ym(202611), null));
      expect(all.singleWhere((Enrollment e) => e.batchId == batPhy).endDate, d('2026-08-05'));
      expect(await h.payments.watchForStudent(r.student).first, isEmpty, reason: 'nothing to waive');
    });

    test('a different batch they are already in, or a finished one, is refused', () async {
      final x = await leftFromBoth();
      await expectLater(
          x.h.students.rejoin(x.student, waiveGap: false, enrollmentIds: {x.chem}, newBatchId: batChem),
          throwsCode(ErrorCodes.duplicateOpenEnrollment));
      await x.h.archiveBatch(batChem);
      await expectLater(
          x.h.students.rejoin(x.student, waiveGap: false, enrollmentIds: {x.phy}, newBatchId: batChem),
          throwsCode(ErrorCodes.batchArchived));
      expect((await x.h.students.getById(x.student))?.status, StudentStatus.left);
    });
  });
}
