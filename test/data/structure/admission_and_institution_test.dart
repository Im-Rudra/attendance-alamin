// Schema v3: admission batches (v1.1 feedback item 12) and the student's
// institution (items 11 / 14), including the backup round trip.

import 'package:attendance_alamin/core/errors/app_exception.dart';
import 'package:attendance_alamin/core/errors/error_codes.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/data/backup/backup_repository_drift.dart';
import 'package:attendance_alamin/data/db/db_queries.dart';
import 'package:attendance_alamin/data/repositories/drift/admission_repository_drift.dart';
import 'package:attendance_alamin/data/repositories/drift/attendance_repository_drift.dart';
import 'package:attendance_alamin/data/repositories/drift/enrollments_repository_drift.dart';
import 'package:attendance_alamin/data/repositories/drift/places_repository_drift.dart';
import 'package:attendance_alamin/data/repositories/drift/students_repository_drift.dart';
import 'package:attendance_alamin/domain/admission/admission_summary.dart';
import 'package:attendance_alamin/domain/models/drafts.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/place.dart';
import 'package:attendance_alamin/domain/models/student.dart';
import 'package:attendance_alamin/domain/schedule/occ_id.dart';
import 'package:attendance_alamin/domain/sync/snapshot_codec.dart';
import 'package:flutter_test/flutter_test.dart';

import 'structure_fixtures.dart';

Matcher validation(String code) => throwsA(
    isA<ValidationException>().having((e) => e.code, 'code', code));

BatchDraft _admission(String subjectId, String name,
        {AdmissionPayType? pay,
        int? rate,
        int monthly = 0,
        List<SlotDraft> slots = const <SlotDraft>[],
        String? placeId}) =>
    BatchDraft(
      subjectId: subjectId,
      name: name,
      billingType: BillingType.prepaid,
      monthlyFee: monthly,
      feeFrom: const YearMonth(2026, 11),
      slots: slots,
      slotsFrom: today,
      kind: BatchKind.admission,
      payType: pay,
      perClassRate: rate,
      placeId: placeId,
    );

class _World {
  _World(this.h)
      : attendance = DriftAttendanceRepository(h.db, h.stamper, addExtra: h.schedule.addExtra),
        students = DriftStudentsRepository(h.db, h.stamper),
        enrollments = DriftEnrollmentsRepository(h.db, h.stamper) {
    admission = DriftAdmissionRepository(h.db, attendance: attendance);
  }

  final Harness h;
  final DriftAttendanceRepository attendance;
  final DriftStudentsRepository students;
  final DriftEnrollmentsRepository enrollments;
  late final DriftAdmissionRepository admission;
}

void main() {
  group('admission batches', () {
    test('create without weekly days; pay type and rate are stored only for admission', () async {
      final w = _World(Harness());
      final sub = await w.h.subject('Admission');
      final perClass = await w.h.batches.create(_admission(sub, 'Medical A', pay: AdmissionPayType.perClass, rate: 500));
      final b = (await w.h.batches.getById(perClass))!;
      expect(b.kind, BatchKind.admission);
      expect(b.isAdmission, isTrue);
      expect(b.payType, AdmissionPayType.perClass);
      expect(b.perClassRate, 500);
      expect((await w.h.scheduleOf(perClass)).slots, isEmpty);

      final monthly = await w.h.batches.create(_admission(sub, 'Engineering', monthly: 6000));
      expect((await w.h.batches.getById(monthly))!.payType, AdmissionPayType.monthly, reason: 'null reads as monthly');
      expect((await w.h.batches.getById(monthly))!.perClassRate, isNull);

      await expectLater(w.h.batches.create(_admission(sub, 'No rate', pay: AdmissionPayType.perClass)),
          validation(ErrorCodes.amountInvalid));

      // A normal batch ignores the pay fields and still needs weekly days.
      final normal = await w.h.physicsA();
      expect((await w.h.batches.getById(normal))!.payType, isNull);
      await expectLater(
          w.h.batches.create(BatchDraft(
            subjectId: sub,
            name: 'Plain',
            billingType: BillingType.prepaid,
            monthlyFee: 100,
            feeFrom: const YearMonth(2026, 11),
            slots: const <SlotDraft>[],
            slotsFrom: today,
          )),
          validation(ErrorCodes.slotsEmpty));

      await w.h.batches.setAdmissionPay(monthly, payType: AdmissionPayType.perClass, perClassRate: 700);
      final changed = (await w.h.batches.getById(monthly))!;
      expect((changed.payType, changed.perClassRate), (AdmissionPayType.perClass, 700));
      await expectLater(w.h.batches.setAdmissionPay(normal, payType: AdmissionPayType.monthly),
          validation(ErrorCodes.admissionBatch));

      // Weekly days can be added and dropped again.
      await w.h.schedule.replaceSlots(perClass, [slot(thu, 1200, 1260)], from: today);
      expect((await w.h.scheduleOf(perClass)).slots, hasLength(1));
      expect((await w.h.schedule.checkSlots(perClass, const <SlotDraft>[], from: today)).ok, isTrue);
      await w.h.schedule.replaceSlots(perClass, const <SlotDraft>[], from: today);
      await expectLater(w.h.schedule.replaceSlots(normal, const <SlotDraft>[], from: today),
          validation(ErrorCodes.slotsEmpty));
    });

    test('no students, no marks, no dues', () async {
      final w = _World(Harness());
      final adm = await w.h.batches.create(_admission(await w.h.subject('Adm'), 'Medical A', monthly: 5000));
      final st = await w.students.create(StudentDraft(name: 'Rahim', admissionDate: today));
      await expectLater(
          w.enrollments.enroll(studentId: st, batchId: adm, joinDate: today, startMonth: const YearMonth(2026, 11)),
          validation(ErrorCodes.admissionBatch));
      await w.students.markLeft(st, on: today, lastBillableByEnrollment: const {});
      await expectLater(w.students.rejoin(st, waiveGap: false, newBatchId: adm),
          validation(ErrorCodes.admissionBatch));
      await expectLater(
          w.attendance.saveAdHocRollCall(
              batchId: adm, date: today, startMin: 600, endMin: 660, statuses: {st: AttendanceStatus.present}),
          validation(ErrorCodes.admissionBatch));
      expect(await loadEnrollmentTerms(w.h.db, center), isEmpty);
    });

    test('class held: mark, un-mark, ad-hoc; and the month summary per place', () async {
      final w = _World(Harness());
      final places = DriftPlacesRepository(w.h.db, w.h.stamper);
      final udvash = await places.create(name: 'Udvash');
      final sub = await w.h.subject('Admission');
      final perClass = await w.h.batches.create(
          _admission(sub, 'Medical A', pay: AdmissionPayType.perClass, rate: 500, slots: [slot(fri, 600, 660)]));
      final monthly = await w.h.batches.create(_admission(sub, 'Engineering', monthly: 6000, placeId: udvash));
      final physics = await w.h.physicsA();

      // Friday 20 Nov (today) is a scheduled class of Medical A.
      final fri20 = (await w.h.schedule.resolve(OccId.regular(await w.h.slotId(perClass, fri), today)))!.occurrence!;
      await w.admission.markHeld(fri20);
      await w.admission.markHeld(fri20); // again: no-op
      expect(await w.admission.isHeld(fri20.occ), isTrue);
      final adhoc = await w.admission.markHeldAdHoc(
          batchId: perClass, date: const LocalDate(2026, 11, 18), startMin: 900, endMin: 960);
      await w.admission.markHeldAdHoc(batchId: monthly, date: today, startMin: 1200, endMin: 1260);
      final session = await w.attendance.getSession(adhoc);
      expect(session!.$2, isEmpty, reason: 'held = a session with no marks');
      expect(await w.admission.watchHeldOccs(from: today, to: today).first, contains(fri20.occ));

      var s = await w.admission.monthSummary(const YearMonth(2026, 11));
      expect(s.places.map((p) => p.placeId), [kDefaultPlaceId, udvash]);
      final med = s.batches.singleWhere((b) => b.batch.id == perClass);
      expect((med.classesHeld, med.rate, med.amount), (2, 500, 1000));
      final eng = s.batches.singleWhere((b) => b.batch.id == monthly);
      expect((eng.classesHeld, eng.payType, eng.amount), (1, AdmissionPayType.monthly, 6000));
      expect((s.classesHeld, s.amount), (3, 7000));
      expect(s.batches.any((b) => b.batch.id == physics), isFalse, reason: 'only admission batches');

      final onlyUdvash = await w.admission.monthSummary(const YearMonth(2026, 11), placeId: udvash);
      expect(onlyUdvash.batches.map((b) => b.batch.id), [monthly]);

      await w.admission.unmarkHeld(fri20.occ);
      expect(await w.admission.isHeld(fri20.occ), isFalse);
      s = await w.admission.monthSummary(const YearMonth(2026, 11));
      expect(s.batches.singleWhere((b) => b.batch.id == perClass).amount, 500);
      await expectLater(w.admission.unmarkHeld(fri20.occ), throwsA(isA<NotFoundException>()));

      // Not an admission batch.
      final sat21 = (await w.h.schedule.resolve(OccId.regular(await w.h.slotId(physics, sat), const LocalDate(2026, 11, 21))))!
          .occurrence!;
      await expectLater(w.admission.markHeld(sat21), validation(ErrorCodes.admissionBatch));

      // December: the monthly batch still counts its amount with no class.
      final dec = await w.admission.monthSummary(const YearMonth(2026, 12));
      expect(dec.batches.singleWhere((b) => b.batch.id == monthly).amount, 6000);
      expect(dec.batches.singleWhere((b) => b.batch.id == perClass).amount, 0);
    });

    test('marking a cancelled class held un-cancels it', () async {
      final w = _World(Harness());
      final adm = await w.h.batches.create(_admission(await w.h.subject('Adm'), 'Medical A',
          pay: AdmissionPayType.perClass, rate: 300, slots: [slot(fri, 600, 660)]));
      final occ = OccId.regular(await w.h.slotId(adm, fri), today);
      await w.h.schedule.cancel(occ, reason: CancelReason.students);
      final info = (await w.h.schedule.resolve(occ))!;
      expect(info.cancelled, isTrue);
      await w.admission.markHeld(info.occurrence!);
      expect((await w.h.schedule.resolve(occ))!.cancelled, isFalse);
    });

    test('the summary builder alone: rates, months, finished batches', () {
      // Pure domain: covered in detail by test/domain/admission_summary_test.dart.
      final s = buildAdmissionMonthSummary(
          month: const YearMonth(2026, 11), batches: const [], feesByBatch: const {}, sessions: const []);
      expect(s.isEmpty, isTrue);
    });
  });

  group('student institution', () {
    test('stored trimmed, suggestions distinct and most used first, too long refused', () async {
      final w = _World(Harness());
      final a = await w.students.create(StudentDraft(name: 'A', admissionDate: today, institution: '  Ideal   School '));
      await w.students.create(StudentDraft(name: 'B', admissionDate: today, institution: 'ideal school'));
      await w.students.create(StudentDraft(name: 'C', admissionDate: today, institution: 'Notre Dame College'));
      await w.students.create(StudentDraft(name: 'D', admissionDate: today, institution: '   '));
      expect((await w.students.getById(a))!.institution, 'Ideal School');
      expect(await w.students.institutions(), ['Ideal School', 'Notre Dame College']);
      expect(await w.students.watchInstitutions().first, ['Ideal School', 'Notre Dame College']);

      await w.students.update(a, StudentDraft(name: 'A', admissionDate: today, institution: 'Viqarunnisa'));
      expect((await w.students.getById(a))!.institution, 'Viqarunnisa');
      await expectLater(
          w.students.create(StudentDraft(name: 'E', admissionDate: today, institution: 'x' * 101)),
          throwsA(isA<ValidationException>().having((e) => e.field, 'field', 'institution')));
    });

    test('distinctInstitutions keeps the most used spelling', () {
      expect(distinctInstitutions(<String?>['abc', 'ABC', 'ABC', null, 'xyz', ' ']), ['ABC', 'xyz']);
    });

    test('backup round trip keeps the institution', () async {
      final w = _World(Harness());
      final id = await w.students.create(StudentDraft(name: 'A', admissionDate: today, institution: 'Ideal School'));
      final repo = DriftBackupRepository(w.h.db, w.h.stamper, center);
      final snap = await repo.buildSnapshot(appVersion: 'test');
      final decoded = SnapshotCodec.decode(SnapshotCodec.encode(snap));
      final row = decoded.tables['students']!.singleWhere((r) => r['id'] == id);
      expect(row['institution'], 'Ideal School');

      // Into a second, empty device.
      final other = Harness();
      final otherRepo = DriftBackupRepository(other.db, other.stamper, center);
      final summary = await otherRepo.preview(decoded);
      await otherRepo.apply(decoded, summary);
      final copied = await DriftStudentsRepository(other.db, other.stamper).getById(id);
      expect(copied!.institution, 'Ideal School');
    });
  });
}
