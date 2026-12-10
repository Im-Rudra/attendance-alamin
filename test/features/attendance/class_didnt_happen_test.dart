// v1.1 feedback items 2 and 12 (roll-call side): "Class didn't happen" with
// reasons, the Extra / Make-up choice of an unscheduled class, the "class
// held" screen of an admission batch, and how Today and the batch tab show
// all of it.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/core/format/lang.dart';
import 'package:attendance_alamin/core/ids/ids.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/domain/models/attendance.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/schedule.dart';
import 'package:attendance_alamin/domain/schedule/occ_id.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';
import 'package:attendance_alamin/features/attendance/attendance_entry.dart';
import 'package:attendance_alamin/features/attendance/ui/batch_roll_call_launcher.dart';
import 'package:attendance_alamin/features/attendance/ui/roll_call_screen.dart';
import 'package:attendance_alamin/features/attendance/widgets/admission_held_view.dart';
import 'package:attendance_alamin/features/attendance/widgets/roll_header.dart';
import 'package:attendance_alamin/features/attendance/widgets/roll_row.dart';
import 'package:attendance_alamin/features/home/widgets/timeline.dart';

import '../../helpers/fixtures.dart';
import '../../helpers/pump_app.dart';

const LocalDate _friday = LocalDate(2026, 11, 20);
const LocalDate _wednesday = LocalDate(2026, 11, 18);

const String _kBatAdm = 'bat-admission';
const String _kSlotAdmSat = 'slot-admission-sat';

/// An admission batch (no students) with a Saturday 08:00-09:00 class, so
/// "today" (Saturday, 10:00) already had it.
void _addAdmission(SeededFakes f) {
  f.store.batches.add(const Batch(
    id: _kBatAdm,
    subjectId: kSubPhysics,
    name: 'মেডিকেল অ্যাডমিশন',
    billingType: BillingType.prepaid,
    createdOn: LocalDate(2026, 1, 1),
    sortOrder: 2,
    kind: BatchKind.admission,
    payType: AdmissionPayType.perClass,
    perClassRate: 500,
  ));
  f.store.slots.add(const Slot(id: _kSlotAdmSat, batchId: _kBatAdm, weekday: 6, startMin: 480, endMin: 540));
}

String _admOcc(LocalDate d) => OccId.regular(_kSlotAdmSat, d);

Finder _moreButton() => find.byWidgetPredicate(
      (Widget w) => w is BhorIconButton && w.icon == BhorIcons.overflowVertical,
      description: 'the ⋮ button',
    );

Future<void> _open(
  WidgetTester tester,
  Widget screen,
  SeededFakes f, {
  TestViewport viewport = TestViewport.phone,
  Lang lang = Lang.en,
}) async {
  await pumpApp(tester, screen, lang: lang, viewport: viewport, overrides: f.overrides);
  await tester.pumpAndSettle();
}

Future<void> _unmount(WidgetTester tester) async {
  // Let the 8 s undo toast time out first.
  await tester.pump(const Duration(seconds: 9));
  await tester.pumpWidget(const SizedBox.shrink());
}

void main() {
  // ---- extra / make-up -------------------------------------------------------

  group('extra or make-up class', () {
    testWidgets('a day without a class can be saved as a make-up class', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      await _open(tester, const BatchRollCallLauncher(batchId: kBatPhysA, date: _friday), f);

      expect(find.byType(RollKindCard), findsOneWidget);
      await tester.tap(find.text('Make-up class'));
      await tester.pump();
      await tester.tap(find.text('Save attendance (3)'));
      await tester.pumpAndSettle();

      final AttendanceSession s = f.attendance.sessions.single;
      expect(f.attendance.adHocTypes[s.occ], ExtraType.makeup);
      await _unmount(tester);
    });

    testWidgets('a saved make-up class can be relabelled an extra class', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      final String occ = await f.schedule.addExtra(
        batchId: kBatPhysA,
        date: _friday,
        startMin: 1080,
        endMin: 1140,
        extraType: ExtraType.makeup,
      );
      await _open(tester, RollCallScreen(occ: occ), f);

      expect(find.text('Type of class'), findsOneWidget);
      final BhorSegmented<ExtraType> seg =
          tester.widget<BhorSegmented<ExtraType>>(find.byType(BhorSegmented<ExtraType>));
      expect(seg.value, ExtraType.makeup);
      await tester.tap(find.text('Extra class'));
      await tester.pumpAndSettle();
      expect(f.store.exceptions.single.extraType, ExtraType.extra);
      await _unmount(tester);
    });

    testWidgets('a scheduled class has no extra / make-up choice', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      await _open(tester, RollCallScreen(occ: physOcc('2026-11-21')), f);
      expect(find.byType(RollKindCard), findsNothing);
      await _unmount(tester);
    });
  });

  // ---- class didn't happen -----------------------------------------------------

  group("class didn't happen", () {
    testWidgets('phone: the ⋮ menu cancels with a reason; the roster gives way to the reason',
        (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      final String occ = physOcc('2026-11-21');
      await _open(tester, RollCallScreen(occ: occ), f);

      await tester.tap(_moreButton());
      await tester.pumpAndSettle();
      await tester.tap(find.text("Class didn't happen"));
      await tester.pumpAndSettle();
      expect(find.text('Cancelled by students'), findsOneWidget);
      expect(find.text('Cancelled by me'), findsOneWidget);
      expect(find.text('Other reason…'), findsOneWidget);
      await tester.tap(find.text('Cancelled by students'));
      await tester.pumpAndSettle();

      final ScheduleException e = f.store.exceptions.single;
      expect(e.kind, ExceptionKind.cancel);
      expect(e.reason, CancelReason.students);
      expect(f.attendance.sessions, isEmpty, reason: 'a cancelled class records no attendance');
      expect(find.text('Cancelled — by students'), findsOneWidget);
      expect(find.byType(RollRow), findsNothing);
      expect(f.localMeta.values.keys, isNot(contains('rollcall_draft:$occ')));
      await _unmount(tester);
    });

    testWidgets('the toast Undo brings the class back', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      await _open(tester, RollCallScreen(occ: physOcc('2026-11-21')), f);
      await tester.tap(_moreButton());
      await tester.pumpAndSettle();
      await tester.tap(find.text("Class didn't happen"));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelled by me'));
      await tester.pumpAndSettle();
      expect(f.store.exceptions.single.reason, CancelReason.teacher);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(f.store.exceptions, isEmpty);
      expect(find.byType(RollRow), findsNWidgets(3));
      await _unmount(tester);
    });

    testWidgets('desktop: "Class didn\'t happen ▾" → other reason asks for the words', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      await _open(tester, RollCallScreen(occ: physOcc('2026-11-21')), f, viewport: TestViewport.desktop);

      await tester.tap(find.byKey(const ValueKey<String>('roll-didnt-happen')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Other reason…'));
      await tester.pumpAndSettle();
      expect(find.text("Why didn't the class happen?"), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey<String>('cancel-reason-other-field')),
          matching: find.byType(EditableText),
        ),
        'Exam',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('cancel-reason-other-save')));
      await tester.pumpAndSettle();

      final ScheduleException e = f.store.exceptions.single;
      expect(e.reason, CancelReason.other);
      expect(e.reasonText, 'Exam');
      expect(find.text('Cancelled — Exam'), findsWidgets);
      expect(find.byKey(const ValueKey<String>('roll-didnt-happen')), findsNothing);
      await _unmount(tester);
    });

    testWidgets('a class with saved attendance asks first, then removes the attendance', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      final String occ = physOcc('2026-11-18');
      expect(f.attendance.sessions.where((AttendanceSession s) => s.occ == occ), isNotEmpty);
      await _open(tester, RollCallScreen(occ: occ), f);

      await tester.tap(_moreButton());
      await tester.pumpAndSettle();
      await tester.tap(find.text("Class didn't happen"));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelled by students'));
      await tester.pumpAndSettle();
      expect(find.text('Cancel this class and remove its attendance?'), findsOneWidget);
      await tester.tap(find.text('Cancel class'));
      await tester.pumpAndSettle();

      expect(f.attendance.sessions.where((AttendanceSession s) => s.occ == occ), isEmpty);
      expect(f.store.exceptions.single.reason, CancelReason.students);
      expect(find.text('Cancelled — by students'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('an extra class offers no "Class didn\'t happen"', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      final String occ = await f.schedule.addExtra(batchId: kBatPhysA, date: _friday, startMin: 1080, endMin: 1140);
      await _open(tester, RollCallScreen(occ: occ), f, viewport: TestViewport.desktop);
      expect(find.byKey(const ValueKey<String>('roll-didnt-happen')), findsNothing);
      await _unmount(tester);
    });
  });

  // ---- admission batches -----------------------------------------------------

  group('admission batch: class held', () {
    testWidgets('the roll call is a "class held" screen, not a student list', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      _addAdmission(f);
      final String occ = _admOcc(kToday);
      await _open(tester, RollCallScreen(occ: occ), f);

      expect(find.byType(AdmissionHeldView), findsOneWidget);
      expect(find.byType(RollRow), findsNothing);
      expect(find.text('Admission'), findsOneWidget);
      expect(find.text('Not marked yet'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('held-toggle')));
      await tester.pumpAndSettle();
      final AttendanceSession held = f.attendance.sessions.single;
      expect(held.occ, occ);
      expect(f.attendance.records, isEmpty, reason: 'held = a session with no marks');
      expect(find.text('Class held'), findsOneWidget);
      expect(find.text('Remove the held mark'), findsOneWidget);

      await tester.pump(const Duration(seconds: 9));
      await tester.tap(find.byKey(const ValueKey<String>('held-toggle')));
      await tester.pumpAndSettle();
      expect(f.attendance.sessions, isEmpty);
      expect(find.text('Not marked yet'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('desktop: held class with a note', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      _addAdmission(f);
      await _open(tester, RollCallScreen(occ: _admOcc(kToday)), f, viewport: TestViewport.desktop);

      await tester.tap(find.byKey(const ValueKey<String>('held-toggle')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 9));
      await tester.tap(find.byKey(const ValueKey<String>('held-note')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey<String>('roll-note-field')),
          matching: find.byType(EditableText),
        ),
        'Chapter 3',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('held-note-save')));
      await tester.pumpAndSettle();
      expect(f.attendance.sessions.single.note, 'Chapter 3');
      expect(f.attendance.records, isEmpty);
      await _unmount(tester);
    });

    testWidgets('a day without a class: pick the time, marking it held adds the class', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      _addAdmission(f);
      await _open(tester, const BatchRollCallLauncher(batchId: _kBatAdm, date: _friday), f);

      expect(find.byType(AdHocTimeCard), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('held-toggle')));
      await tester.pumpAndSettle();
      final AttendanceSession s = f.attendance.sessions.single;
      expect(s.occ, startsWith('x.'));
      expect(s.date, _friday);
      expect((s.startMin, s.endMin), (480, 540));
      expect(find.text('Class held'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets("class didn't happen: removes the held mark and stores the reason", (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      _addAdmission(f);
      final String occ = _admOcc(kToday);
      await f.admission.markHeld(Occurrence(
        occ: occ,
        batchId: _kBatAdm,
        date: kToday,
        startMin: 480,
        endMin: 540,
        kind: OccurrenceKind.regular,
        slotId: _kSlotAdmSat,
      ));
      await _open(tester, RollCallScreen(occ: occ), f);
      expect(find.text('Class held'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('held-didnt-happen')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelled by me'));
      await tester.pumpAndSettle();

      expect(f.attendance.sessions, isEmpty);
      expect(f.store.exceptions.single.reason, CancelReason.teacher);
      expect(find.text('Cancelled — by me'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('held-toggle')), findsNothing);

      await tester.pump(const Duration(seconds: 9));
      await tester.tap(find.byKey(const ValueKey<String>('roll-undo-cancel')));
      await tester.pumpAndSettle();
      expect(f.store.exceptions, isEmpty);
      expect(find.byKey(const ValueKey<String>('held-toggle')), findsOneWidget);
      await _unmount(tester);
    });

  });

  // ---- the matrix (phone / desktop, bn / en, light / dark) ---------------------

  testScreenMatrix(
    'AdmissionHeldView',
    () => RollCallScreen(occ: _admOcc(kToday)),
    overrides: () {
      final SeededFakes f = seedFakes(withAttendance: false);
      _addAdmission(f);
      return f.overrides;
    },
    verify: (WidgetTester tester) async {
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('held-toggle')), findsOneWidget);
    },
  );

  testScreenMatrix(
    'RollCallScreen cancelled with a reason',
    () => RollCallScreen(occ: physOcc('2026-11-21')),
    overrides: () {
      final SeededFakes f = seedFakes(withAttendance: false);
      f.store.exceptions.add(ScheduleException(
        id: Ids.exceptionForOcc(physOcc('2026-11-21')),
        batchId: kBatPhysA,
        kind: ExceptionKind.cancel,
        slotId: kSlotPhysSat,
        originalDate: kToday,
        reason: CancelReason.other,
        reasonText: 'বিদ্যুৎ ছিল না, তাই আজ ক্লাস হয়নি',
      ));
      return f.overrides;
    },
    verify: (WidgetTester tester) async {
      await tester.pumpAndSettle();
      expect(find.byType(RollCancelledCard), findsOneWidget);
    },
  );

  testScreenMatrix(
    'RollCallScreen unscheduled day (extra / make-up choice)',
    () => const BatchRollCallLauncher(batchId: kBatPhysA, date: _friday),
    overrides: () => seedFakes(withAttendance: false).overrides,
    verify: (WidgetTester tester) async {
      await tester.pumpAndSettle();
      expect(find.byType(RollKindCard), findsOneWidget);
    },
  );

  // ---- Today and the batch tab -------------------------------------------------

  group('Today and the batch tab', () {
    testWidgets('Today names why a class was cancelled and tags a make-up class', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      await f.schedule.cancel(physOcc('2026-11-21'), reason: CancelReason.students);
      await f.schedule.addExtra(
        batchId: kBatChemB,
        date: kToday,
        startMin: 1140,
        endMin: 1200,
        extraType: ExtraType.makeup,
      );
      await _open(tester, const BhorScaffold(body: TodayTimeline(date: kToday)), f);

      expect(find.text('Cancelled — by students'), findsOneWidget);
      expect(find.text('Make-up'), findsOneWidget);
    });

    testWidgets('Today: an admission class is tagged and marked held in one tap', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      _addAdmission(f);
      await _open(tester, const BhorScaffold(body: TodayTimeline(date: kToday)), f);

      expect(find.text('Admission'), findsOneWidget);
      expect(find.text('Not marked yet'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('today-mark-held')));
      await tester.pumpAndSettle();
      expect(f.attendance.sessions.single.occ, _admOcc(kToday));
      expect(find.byKey(const ValueKey<String>('today-held-chip')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('today-mark-held')), findsNothing);

      // Undo on the toast takes it back.
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(f.attendance.sessions, isEmpty);
      await _unmount(tester);
    });

    testWidgets('the batch tab lists a cancelled class with its reason and counts it', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      await f.schedule.cancel(physOcc('2026-11-02'), reason: CancelReason.students);
      await _open(tester, const BatchAttendanceTab(batchId: kBatPhysA), f);

      expect(find.text('Cancelled — by students'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('roll-tab-cancelled')), findsOneWidget);
      expect(find.text('Cancelled this month: 1'), findsOneWidget);
    });

    testWidgets('the batch tab of an admission batch shows "Held", not counts', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      _addAdmission(f);
      await f.admission.markHeld(Occurrence(
        occ: _admOcc(kToday),
        batchId: _kBatAdm,
        date: kToday,
        startMin: 480,
        endMin: 540,
        kind: OccurrenceKind.regular,
        slotId: _kSlotAdmSat,
      ));
      await _open(tester, const BatchAttendanceTab(batchId: _kBatAdm), f);

      expect(find.text('Held'), findsOneWidget);
      expect(find.text('Average attendance this month'), findsNothing);
      expect(find.text('Mark as held'), findsOneWidget);
    });

    testWidgets('the batch tab says "Make-up" on a make-up class', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      final String occ = await f.schedule.addExtra(
        batchId: kBatPhysA,
        date: _wednesday,
        startMin: 1080,
        endMin: 1140,
        extraType: ExtraType.makeup,
      );
      await f.attendance.saveRollCall(
        occurrence: Occurrence(
          occ: occ,
          batchId: kBatPhysA,
          date: _wednesday,
          startMin: 1080,
          endMin: 1140,
          kind: OccurrenceKind.extra,
          exceptionId: occ.substring(2),
        ),
        statuses: const <String, AttendanceStatus>{kStuRahim: AttendanceStatus.present},
      );
      await _open(tester, const BatchAttendanceTab(batchId: kBatPhysA), f);
      expect(find.textContaining('Make-up'), findsOneWidget);
    });
  });
}
