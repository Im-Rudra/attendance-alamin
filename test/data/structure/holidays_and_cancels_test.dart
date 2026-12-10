// Schema v3: stored holidays (v1.1 feedback item 5), cancel reasons and the
// extra / make-up label (item 2).

import 'package:attendance_alamin/core/errors/app_exception.dart';
import 'package:attendance_alamin/core/errors/error_codes.dart';
import 'package:attendance_alamin/core/ids/ids.dart';
import 'package:attendance_alamin/core/time/date_range.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/data/repositories/drift/attendance_repository_drift.dart';
import 'package:attendance_alamin/data/repositories/drift/holidays_repository_drift.dart';
import 'package:attendance_alamin/domain/models/drafts.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/holiday.dart';
import 'package:attendance_alamin/domain/schedule/occ_id.dart';
import 'package:attendance_alamin/domain/schedule/schedule_engine.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'structure_fixtures.dart';

Matcher validation(String code) => throwsA(
    isA<ValidationException>().having((e) => e.code, 'code', code));

/// Physics A (Sat / Mon / Wed 16:00) and Chem B (Sun / Tue 10:00), plus the
/// holidays repository, on one harness.
class _World {
  _World._(this.h, this.holidays, this.physics, this.chem);

  static Future<_World> make() async {
    final h = Harness();
    final physics = await h.physicsA();
    final chem = await h.chemB();
    return _World._(h, DriftHolidaysRepository(h.db, h.stamper), physics, chem);
  }

  final Harness h;
  final DriftHolidaysRepository holidays;
  final String physics;
  final String chem;

  Future<ExpandResult> expand(LocalDate from, LocalDate to) async =>
      ScheduleEngine.expand(range: DateRange(from, to), batches: await h.loaded());

  Future<String> occ(String batchId, int weekday, LocalDate date) async =>
      OccId.regular(await h.slotId(batchId, weekday), date);
}

/// Sat 21 .. Wed 25 November 2026: Physics Sat 21, Mon 23, Wed 25; Chem Sun
/// 22, Tue 24.
const _from = LocalDate(2026, 11, 21);
const _to = LocalDate(2026, 11, 25);

HolidayDraft _draft({
  LocalDate from = _from,
  LocalDate to = _to,
  HolidayScope scope = HolidayScope.all,
  String? reason = 'Eid',
  Set<String> batchIds = const <String>{},
}) =>
    HolidayDraft(start: from, end: to, scope: scope, reason: reason, batchIds: batchIds);

void main() {
  group('holidays', () {
    test('create cancels every class in range with reason holiday and its id', () async {
      final w = await _World.make();
      expect((await w.holidays.previewCount(_draft())), 5);

      final id = await w.holidays.create(_draft(reason: '  Eid  '));
      final r = await w.expand(_from, _to);
      expect(r.occurrences, isEmpty);
      expect(r.cancelled, hasLength(5));
      for (final c in r.cancelled) {
        expect(c.reason, CancelReason.holiday);
        expect(c.reasonText, 'Eid');
        expect(c.holidayId, id);
      }
      expect(await w.holidays.cancelledCount(id), 5);
      final stored = (await w.holidays.getAll()).single;
      expect(stored.id, id);
      expect(stored.reason, 'Eid');
      expect(stored.scope, HolidayScope.all);
      expect((stored.start, stored.end), (_from, _to));
      // Classes outside the range are untouched.
      expect((await w.expand(const LocalDate(2026, 11, 26), const LocalDate(2026, 11, 30))).cancelled, isEmpty);
    });

    test('scope: tuitions only, batches only, custom list', () async {
      final w = await _World.make();
      final tuition = await w.h.batches.create(BatchDraft(
        subjectId: await w.h.subject('Math'),
        name: 'Rafi',
        billingType: BillingType.prepaid,
        monthlyFee: 3000,
        feeFrom: const YearMonth(2026, 11),
        slots: <SlotDraft>[slot(thu, 1200, 1260)],
        slotsFrom: today,
        kind: BatchKind.tuition,
      ));
      final t = await w.holidays.create(_draft(to: const LocalDate(2026, 11, 26), scope: HolidayScope.tuitions));
      var r = await w.expand(_from, const LocalDate(2026, 11, 26));
      expect(r.cancelled.map((c) => c.batchId).toSet(), {tuition});
      await w.holidays.delete(t);

      await w.holidays.create(_draft(to: const LocalDate(2026, 11, 26), scope: HolidayScope.batches));
      r = await w.expand(_from, const LocalDate(2026, 11, 26));
      expect(r.cancelled.map((c) => c.batchId).toSet(), {w.physics, w.chem});
      expect(r.occurrences.map((o) => o.batchId).toSet(), {tuition});
    });

    test('custom scope stores its batch list and covers only those', () async {
      final w = await _World.make();
      final id = await w.holidays.create(_draft(scope: HolidayScope.custom, batchIds: {w.chem}));
      final r = await w.expand(_from, _to);
      expect(r.cancelled.map((c) => c.batchId).toSet(), {w.chem});
      expect(r.occurrences.map((o) => o.batchId).toSet(), {w.physics});
      expect((await w.holidays.getById(id))!.batchIds, {w.chem});
      final links = await w.h.db.select(w.h.db.holidayBatches).get();
      expect(links.single.id, holidayBatchId(id, w.chem));

      await expectLater(w.holidays.create(_draft(scope: HolidayScope.custom)), throwsArgumentError);
      await expectLater(
          w.holidays.create(_draft(scope: HolidayScope.custom, batchIds: {'nope'})),
          throwsA(isA<NotFoundException>()));
    });

    test('delete restores exactly its own classes; other cancels stay', () async {
      final w = await _World.make();
      final mon23 = await w.occ(w.physics, mon, const LocalDate(2026, 11, 23));
      await w.h.schedule.cancel(mon23, reason: CancelReason.teacher);
      final id = await w.holidays.create(_draft());
      expect(await w.holidays.cancelledCount(id), 4, reason: 'Mon 23 was already cancelled by the teacher');

      await w.holidays.delete(id);
      final r = await w.expand(_from, _to);
      expect(r.cancelled, hasLength(1));
      expect(r.cancelled.single.occ, mon23);
      expect(r.cancelled.single.reason, CancelReason.teacher);
      expect(r.occurrences, hasLength(4));
      expect(await w.holidays.getAll(), isEmpty);
      final row = await (w.h.db.select(w.h.db.holidays)..where((t) => t.id.equals(id))).getSingle();
      expect(row.deletedAt, isNotNull, reason: 'tombstoned, not hard-deleted');
    });

    test('update re-applies the new range and keeps classes restored by hand', () async {
      final w = await _World.make();
      final id = await w.holidays.create(_draft());
      final sun22 = await w.occ(w.chem, sun, const LocalDate(2026, 11, 22));
      await w.h.schedule.restore(sun22); // the teacher holds this one anyway

      await w.holidays.update(id, _draft(to: const LocalDate(2026, 11, 23), reason: 'Eid-ul-Adha'));
      final r = await w.expand(_from, _to);
      expect(r.cancelled.map((c) => c.date).toList(),
          [const LocalDate(2026, 11, 21), const LocalDate(2026, 11, 23)]);
      expect(r.cancelled.every((c) => c.reasonText == 'Eid-ul-Adha'), isTrue);
      expect(r.occurrences.map((o) => o.occ), contains(sun22));
      expect(r.occurrences, hasLength(3)); // Sun 22, Tue 24, Wed 25

      // Extending it again cancels Tue 24 / Wed 25 again (they were taken back
      // by the update, not restored by hand), but Sun 22 stays restored.
      await w.holidays.update(id, _draft());
      final again = await w.expand(_from, _to);
      expect(again.occurrences.map((o) => o.occ), [sun22]);
    });

    test('a rescheduled class moved into the holiday is cancelled, and comes back moved', () async {
      final w = await _World.make();
      final sat28 = await w.occ(w.physics, sat, const LocalDate(2026, 11, 28));
      await w.h.schedule.reschedule(sat28, newDate: const LocalDate(2026, 11, 24), startMin: 1080, endMin: 1140);

      final id = await w.holidays.create(_draft());
      final r = await w.expand(_from, const LocalDate(2026, 11, 28));
      final moved = r.cancelled.singleWhere((c) => c.occ == sat28);
      expect(moved.date, const LocalDate(2026, 11, 24));
      expect(moved.startMin, 1080);
      expect(moved.originalDate, const LocalDate(2026, 11, 28));
      expect(moved.holidayId, id);
      expect(r.movedAway.map((m) => m.occ), contains(sat28));
      final info = await w.h.schedule.resolve(sat28);
      expect(info!.cancelled, isTrue);
      expect(info.cancelReason, CancelReason.holiday);
      expect(info.occurrence!.date, const LocalDate(2026, 11, 24));

      await w.holidays.delete(id);
      final back = await w.expand(_from, const LocalDate(2026, 11, 28));
      final o = back.occurrences.singleWhere((o) => o.occ == sat28);
      expect(o.kind, OccurrenceKind.rescheduled);
      expect((o.date, o.startMin, o.endMin), (const LocalDate(2026, 11, 24), 1080, 1140));
      final ex = await w.h.exceptionRow(Ids.exceptionForOcc(sat28));
      expect((ex.kind, ex.reason, ex.holidayId), ('reschedule', null, null));
    });

    test('a class with a saved roll call is never cancelled', () async {
      final w = await _World.make();
      w.h.setNow(DateTime.utc(2026, 11, 25, 9));
      final sat21 = await w.occ(w.physics, sat, _from);
      final attendance = DriftAttendanceRepository(w.h.db, w.h.stamper, addExtra: w.h.schedule.addExtra);
      await attendance.saveRollCall(
        occurrence: (await w.h.schedule.resolve(sat21))!.occurrence!,
        statuses: const <String, AttendanceStatus>{},
      );
      final id = await w.holidays.create(_draft());
      expect(await w.holidays.cancelledCount(id), 4);
      expect((await w.expand(_from, _to)).occurrences.single.occ, sat21);
    });

    test('a batch or weekly day created later inside a holiday is cancelled too', () async {
      final w = await _World.make();
      final id = await w.holidays.create(_draft());

      final bio = await w.h.batch(await w.h.subject('Biology'), 'Bio', slots: [slot(mon, 1200, 1260)]);
      var r = await w.expand(_from, _to);
      expect(r.occurrences.where((o) => o.batchId == bio), isEmpty);
      expect(r.cancelled.where((c) => c.batchId == bio).single.holidayId, id);

      await w.h.schedule.replaceSlots(w.physics, [...await w.h.draftsOf(w.physics), slot(tue, 1200, 1260)], from: today);
      r = await w.expand(_from, _to);
      expect(r.occurrences, isEmpty);
      expect(r.cancelled.where((c) => c.batchId == w.physics), hasLength(4));

      // Deleting the holiday restores them all.
      await w.holidays.delete(id);
      r = await w.expand(_from, _to);
      expect(r.cancelled, isEmpty);
      expect(r.occurrences, hasLength(7));
    });

    test('overlapping holidays: deleting one keeps the other\'s days cancelled', () async {
      final w = await _World.make();
      final a = await w.holidays.create(_draft(to: const LocalDate(2026, 11, 23), reason: 'A'));
      final b = await w.holidays.create(_draft(from: const LocalDate(2026, 11, 22), reason: 'B'));
      await w.holidays.delete(a);
      final r = await w.expand(_from, _to);
      expect(r.occurrences.map((o) => o.date), [_from]);
      expect(r.cancelled.every((c) => c.holidayId == b && c.reasonText == 'B'), isTrue);
      expect(r.cancelled, hasLength(4));
    });

    test('validation: end before start, too long', () async {
      final w = await _World.make();
      await expectLater(w.holidays.create(_draft(from: _to, to: _from)), validation(ErrorCodes.dateInvalid));
      await expectLater(w.holidays.create(_draft(to: _from.addDays(400))), validation(ErrorCodes.dateInvalid));
      await expectLater(w.holidays.delete('nope'), throwsA(isA<NotFoundException>()));
    });

    test('deleting a batch tombstones its place in custom holidays', () async {
      final w = await _World.make();
      await w.holidays.create(_draft(scope: HolidayScope.custom, batchIds: {w.chem, w.physics}));
      await w.h.batches.softDelete(w.chem);
      expect((await w.holidays.getAll()).single.batchIds, {w.physics});
    });
  });

  group('cancel reason and extra type', () {
    test('cancel keeps who cancelled and the teacher\'s words', () async {
      final w = await _World.make();
      final sat21 = await w.occ(w.physics, sat, _from);
      final mon23 = await w.occ(w.physics, mon, const LocalDate(2026, 11, 23));
      await w.h.schedule.cancel(sat21, reason: CancelReason.students);
      await w.h.schedule.cancel(mon23, reason: CancelReason.other, reasonText: '  Hartal  ');

      final r = await w.expand(_from, _to);
      final byOcc = {for (final c in r.cancelled) c.occ: c};
      expect(byOcc[sat21]!.reason, CancelReason.students);
      expect(byOcc[sat21]!.reasonText, isNull);
      expect(byOcc[mon23]!.reason, CancelReason.other);
      expect(byOcc[mon23]!.reasonText, 'Hartal');
      final row = await w.h.exceptionRow(Ids.exceptionForOcc(mon23));
      expect((row.reason, row.reasonText), ('other', 'Hartal'));
      final info = await w.h.schedule.resolve(sat21);
      expect((info!.cancelled, info.cancelReason), (true, CancelReason.students));

      // Cancelling again replaces the reason; no reason (old style) stays null.
      await w.h.schedule.cancel(sat21);
      expect((await w.h.exceptionRow(Ids.exceptionForOcc(sat21))).reason, isNull);
    });

    test('a make-up class is labelled, relabelled and keeps its label when moved', () async {
      final w = await _World.make();
      final occ = await w.h.schedule.addExtra(
        batchId: w.physics,
        date: const LocalDate(2026, 11, 26),
        startMin: 1200,
        endMin: 1260,
        extraType: ExtraType.makeup,
      );
      Future<Occurrence> found() async => (await w.expand(_from, const LocalDate(2026, 11, 30)))
          .occurrences
          .singleWhere((o) => o.occ == occ);
      expect((await found()).extraType, ExtraType.makeup);
      expect((await found()).isMakeup, isTrue);
      expect((await w.h.schedule.resolve(occ))!.occurrence!.extraType, ExtraType.makeup);

      await w.h.schedule.reschedule(occ, newDate: const LocalDate(2026, 11, 27), startMin: 1200, endMin: 1260);
      expect((await found()).isMakeup, isTrue);

      await w.h.schedule.setExtraType(occ, ExtraType.extra);
      expect((await found()).extraType, isNull, reason: 'a plain extra class');
      final ex = (await w.h.exceptionRows(w.physics)).singleWhere((e) => OccId.extra(e.id) == occ);
      expect(ex.extraType, 'extra');
      await expectLater(w.h.schedule.setExtraType('x.nope', ExtraType.makeup), throwsA(isA<NotFoundException>()));
    });

    test('an ad-hoc roll call can be saved as a make-up class', () async {
      final w = await _World.make();
      final attendance = DriftAttendanceRepository(w.h.db, w.h.stamper, addExtra: w.h.schedule.addExtra);
      final occ = await attendance.saveAdHocRollCall(
        batchId: w.physics,
        date: today,
        startMin: 600,
        endMin: 660,
        statuses: const <String, AttendanceStatus>{},
        extraType: ExtraType.makeup,
      );
      final ex = (await w.h.exceptionRows(w.physics)).singleWhere((e) => OccId.extra(e.id) == occ);
      expect(ex.extraType, 'makeup');
    });
  });
}
