// Schema v3 domain pieces: codes, holiday scope, the admission month summary
// and the engine's cancel reasons / cancelled reschedules / make-up label.

import 'package:attendance_alamin/core/time/date_range.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/domain/admission/admission_summary.dart';
import 'package:attendance_alamin/domain/models/attendance.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/fee_period.dart';
import 'package:attendance_alamin/domain/models/holiday.dart';
import 'package:attendance_alamin/domain/models/schedule.dart';
import 'package:attendance_alamin/domain/schedule/occ_id.dart';
import 'package:attendance_alamin/domain/schedule/schedule_engine.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';
import 'package:flutter_test/flutter_test.dart';

const _nov = YearMonth(2026, 11);

Batch _batch(String id,
        {BatchKind kind = BatchKind.batch,
        AdmissionPayType? pay,
        int? rate,
        String placeId = 'p1',
        int sort = 0,
        LocalDate created = const LocalDate(2026, 1, 1),
        LocalDate? archivedOn}) =>
    Batch(
      id: id,
      subjectId: 's',
      name: id,
      billingType: BillingType.prepaid,
      createdOn: created,
      sortOrder: sort,
      kind: kind,
      payType: pay,
      perClassRate: rate,
      placeId: placeId,
      archivedOn: archivedOn,
    );

AttendanceSession _held(String batchId, LocalDate date, int n) => AttendanceSession(
      id: 'ses-$batchId-$date-$n',
      occ: 'x.$batchId.$n',
      batchId: batchId,
      date: date,
      startMin: 600,
      endMin: 660,
    );

void main() {
  group('codes', () {
    test('parse leniently and round-trip', () {
      expect(BatchKind.parse('admission'), BatchKind.admission);
      expect(BatchKind.parse('weird'), BatchKind.batch);
      expect(AdmissionPayType.parse('per_class'), AdmissionPayType.perClass);
      expect(AdmissionPayType.perClass.code, 'per_class');
      expect(AdmissionPayType.parse(null), isNull);
      expect(CancelReason.parse(null), isNull);
      expect(CancelReason.parse('students'), CancelReason.students);
      expect(CancelReason.parse('weird'), CancelReason.other);
      expect(ExtraType.parse('makeup'), ExtraType.makeup);
      expect(ExtraType.parse(null), ExtraType.extra);
      expect(HolidayScope.parse('custom'), HolidayScope.custom);
      expect(HolidayScope.parse(null), HolidayScope.all);
      for (final s in HolidayScope.values) {
        expect(HolidayScope.parse(s.code), s);
      }
    });
  });

  group('holiday scope', () {
    final batch = _batch('b');
    final tuition = _batch('t', kind: BatchKind.tuition);
    final admission = _batch('a', kind: BatchKind.admission);

    test('all / batches / tuitions / custom', () {
      for (final b in [batch, tuition, admission]) {
        expect(holidayCovers(HolidayScope.all, const {}, b), isTrue);
      }
      expect(holidayCovers(HolidayScope.batches, const {}, batch), isTrue);
      expect(holidayCovers(HolidayScope.batches, const {}, admission), isTrue);
      expect(holidayCovers(HolidayScope.batches, const {}, tuition), isFalse);
      expect(holidayCovers(HolidayScope.tuitions, const {}, tuition), isTrue);
      expect(holidayCovers(HolidayScope.tuitions, const {}, batch), isFalse);
      expect(holidayCovers(HolidayScope.custom, const {'t'}, tuition), isTrue);
      expect(holidayCovers(HolidayScope.custom, const {'t'}, batch), isFalse);
    });

    test('dates are inclusive', () {
      const h = Holiday(
          id: 'h', start: LocalDate(2026, 11, 21), end: LocalDate(2026, 11, 22), scope: HolidayScope.all);
      expect(h.containsDate(const LocalDate(2026, 11, 21)), isTrue);
      expect(h.containsDate(const LocalDate(2026, 11, 22)), isTrue);
      expect(h.containsDate(const LocalDate(2026, 11, 23)), isFalse);
    });
  });

  group('admission month summary', () {
    test('per class × held, monthly amount, grouped by place in batch order', () {
      final perClass = _batch('med', kind: BatchKind.admission, pay: AdmissionPayType.perClass, rate: 500);
      final monthly = _batch('eng', kind: BatchKind.admission, pay: AdmissionPayType.monthly, placeId: 'p2', sort: 1);
      final noPay = _batch('old', kind: BatchKind.admission, sort: 2); // null pay type = monthly
      final normal = _batch('phy');
      final s = buildAdmissionMonthSummary(
        month: _nov,
        batches: [noPay, monthly, perClass, normal],
        feesByBatch: {
          'eng': const [
            FeePeriod(effective: YearMonth(2026, 1), amount: 5000),
            FeePeriod(effective: YearMonth(2026, 11), amount: 6000),
            FeePeriod(effective: YearMonth(2027, 1), amount: 7000),
          ],
          'old': const [FeePeriod(effective: YearMonth(2026, 12), amount: 900)],
        },
        sessions: [
          _held('med', const LocalDate(2026, 11, 3), 1),
          _held('med', const LocalDate(2026, 11, 10), 2),
          _held('med', const LocalDate(2026, 10, 31), 3), // October
          _held('phy', const LocalDate(2026, 11, 3), 4), // not admission
        ],
      );
      expect(s.places.map((p) => p.placeId), ['p1', 'p2']);
      expect(s.places.first.batches.map((b) => b.batch.id), ['med', 'old']);
      final med = s.batches.firstWhere((b) => b.batch.id == 'med');
      expect((med.classesHeld, med.rate, med.amount), (2, 500, 1000));
      final eng = s.batches.firstWhere((b) => b.batch.id == 'eng');
      expect((eng.classesHeld, eng.rate, eng.amount), (0, 6000, 6000));
      final old = s.batches.firstWhere((b) => b.batch.id == 'old');
      expect((old.payType, old.amount), (AdmissionPayType.monthly, 900), reason: 'first fee applies backwards');
      expect(s.places.first.amount, 1900);
      expect((s.classesHeld, s.amount), (2, 7900));

      final p2 = buildAdmissionMonthSummary(
          month: _nov, batches: [perClass, monthly], feesByBatch: const {}, sessions: const [], placeId: 'p2');
      expect(p2.batches.map((b) => b.batch.id), ['eng']);
      expect(p2.amount, 0, reason: 'no fee history');
    });

    test('batches that did not exist that month are left out unless a class was held', () {
      final later = _batch('new', kind: BatchKind.admission, created: const LocalDate(2026, 12, 5));
      final finished =
          _batch('done', kind: BatchKind.admission, archivedOn: const LocalDate(2026, 10, 15), sort: 1);
      final s = buildAdmissionMonthSummary(
        month: _nov,
        batches: [later, finished],
        feesByBatch: {
          'done': const [FeePeriod(effective: YearMonth(2026, 1), amount: 100)],
        },
        sessions: [_held('new', const LocalDate(2026, 11, 30), 1)],
      );
      expect(s.batches.map((b) => b.batch.id), ['new']);
    });
  });

  group('engine (schema v3)', () {
    final b = _batch('b');
    const slot = Slot(id: 'sl', batchId: 'b', weekday: 6, startMin: 960, endMin: 1020);
    final sat21 = OccId.regular('sl', const LocalDate(2026, 11, 21));
    final sat28 = OccId.regular('sl', const LocalDate(2026, 11, 28));

    test('cancels carry reason / text / holiday; a cancelled reschedule shows on its new date', () {
      final r = ScheduleEngine.expand(
        range: DateRange(const LocalDate(2026, 11, 20), const LocalDate(2026, 11, 30)),
        batches: [
          BatchSchedule(batch: b, subjectName: '', slots: const [slot], exceptions: [
            ScheduleException(
              id: 'e1',
              batchId: 'b',
              kind: ExceptionKind.cancel,
              slotId: 'sl',
              originalDate: const LocalDate(2026, 11, 21),
              reason: CancelReason.other,
              reasonText: 'Hartal',
            ),
            ScheduleException(
              id: 'e2',
              batchId: 'b',
              kind: ExceptionKind.cancel,
              slotId: 'sl',
              originalDate: const LocalDate(2026, 11, 28),
              newDate: const LocalDate(2026, 11, 24),
              newStartMin: 1080,
              newEndMin: 1140,
              reason: CancelReason.holiday,
              holidayId: 'h1',
            ),
            const ScheduleException(
              id: 'x1',
              batchId: 'b',
              kind: ExceptionKind.extra,
              newDate: LocalDate(2026, 11, 26),
              newStartMin: 600,
              newEndMin: 660,
              extraType: ExtraType.makeup,
            ),
          ]),
        ],
      );
      expect(r.occurrences.map((o) => o.occ), ['x.x1']);
      expect(r.occurrences.single.extraType, ExtraType.makeup);
      final byOcc = {for (final c in r.cancelled) c.occ: c};
      expect(byOcc[sat21]!.reason, CancelReason.other);
      expect(byOcc[sat21]!.reasonText, 'Hartal');
      expect(byOcc[sat21]!.originalDate, isNull);
      final moved = byOcc[sat28]!;
      expect((moved.date, moved.startMin, moved.endMin), (const LocalDate(2026, 11, 24), 1080, 1140));
      expect((moved.originalDate, moved.holidayId), (const LocalDate(2026, 11, 28), 'h1'));
      expect(r.movedAway.single.occ, sat28);
    });
  });
}
