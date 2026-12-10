// v1.1 item 12: admission batches. The form in admission mode (per class /
// monthly pay, "No fixed days", a name unique among admission batches), the
// "Admission batches" group on the Batches page, the detail page (month
// summary, held classes, Add class held, Not held, month steps), the earnings
// card on Fees › Collected, and Finish / Delete without student or fee parts.

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/core/format/app_format.dart';
import 'package:attendance_alamin/core/format/lang.dart';
import 'package:attendance_alamin/core/ids/ids.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/domain/models/attendance.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/drafts.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/fee_period.dart';
import 'package:attendance_alamin/domain/models/place.dart';
import 'package:attendance_alamin/domain/models/schedule.dart';
import 'package:attendance_alamin/domain/models/subject.dart';
import 'package:attendance_alamin/domain/schedule/occ_id.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';
import 'package:attendance_alamin/features/admission/ui/admission_detail_screen.dart';
import 'package:attendance_alamin/features/admission/widgets/add_held_panel.dart';
import 'package:attendance_alamin/features/admission/widgets/admission_format.dart';
import 'package:attendance_alamin/features/batches/controllers/batch_providers.dart';
import 'package:attendance_alamin/features/batches/ui/batch_detail_screen.dart';
import 'package:attendance_alamin/features/batches/ui/batch_form_screen.dart';
import 'package:attendance_alamin/features/batches/ui/batches_screen.dart';
import 'package:attendance_alamin/features/batches/widgets/archive_dialogs.dart';
import 'package:attendance_alamin/features/dues/widgets/admission_earnings_card.dart';
import 'package:attendance_alamin/l10n/generated/app_localizations.dart';

import '../../helpers/fixtures.dart';
import '../../helpers/pump_app.dart';

final AppLocalizations bn = lookupAppLocalizations(const Locale('bn'));
const AppFormat fmtBn = AppFormat(Lang.bn);

const String kAdm = 'bat-adm';
const String kAdmName = 'মেডিকেল ভর্তি';
const String kCentre2 = 'place-2';

/// Stand-in for the slot editor: one tap reports a Thursday 18:00 slot.
Widget _slotStub(
  BuildContext context, {
  required List<SlotDraft> initial,
  required ValueChanged<List<SlotDraft>> onChanged,
  String? batchId,
  ValueChanged<SlotCheckResult>? onCheck,
}) =>
    BhorButton(
      key: const Key('slot-stub'),
      label: 'slot',
      onPressed: () {
        onChanged(const <SlotDraft>[SlotDraft(weekday: 4, startMin: 1080, endMin: 1140)]);
        onCheck?.call(const SlotCheckResult());
      },
    );

List<Override> _withStub(SeededFakes f) => <Override>[
      ...f.overrides,
      batchSlotEditorBuilderProvider.overrideWithValue(_slotStub),
    ];

/// An admission batch: per class at [rate] (or monthly at [monthly]), no
/// subject, optionally a weekly class on [weekday] at 18:00.
void _addAdmission(
  SeededFakes f, {
  String id = kAdm,
  String name = kAdmName,
  AdmissionPayType pay = AdmissionPayType.perClass,
  int rate = 500,
  int monthly = 0,
  int? weekday,
  String placeId = kDefaultPlaceId,
}) {
  f.store.batches.add(Batch(
    id: id,
    subjectId: kNoSubjectId,
    name: name,
    billingType: BillingType.prepaid,
    createdOn: const LocalDate(2026, 1, 1),
    sortOrder: f.store.batches.length,
    kind: BatchKind.admission,
    placeId: placeId,
    payType: pay,
    perClassRate: pay == AdmissionPayType.perClass ? rate : null,
  ));
  f.store.fees[id] = <FeePeriod>[FeePeriod(effective: const YearMonth(2026, 1), amount: monthly)];
  if (weekday != null) {
    f.store.slots.add(Slot(id: 'slot-$id', batchId: id, weekday: weekday, startMin: 1080, endMin: 1140));
  }
}

/// A "class held" session (an ad-hoc class) of [batchId] on [d].
AttendanceSession _held(String batchId, LocalDate d, {String? note}) {
  final String ex = 'h-$batchId-${d.toCompact()}';
  final String occ = OccId.extra(ex);
  return AttendanceSession(
    id: Ids.sessionForOcc(occ),
    occ: occ,
    batchId: batchId,
    exceptionId: ex,
    date: d,
    startMin: 1080,
    endMin: 1140,
    note: note,
  );
}

Future<void> _tall(WidgetTester tester, [double width = 1280]) async {
  tester.view.physicalSize = Size(width, 1800);
  await tester.pump();
}

Future<void> _settle(WidgetTester tester, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _tapSave(WidgetTester tester, [Finder? save]) async {
  final Finder f = save ?? find.widgetWithText(BhorButton, bn.commonSave);
  await tester.ensureVisible(f);
  await tester.tap(f);
  await _settle(tester, 12);
}

class _Launcher extends StatelessWidget {
  const _Launcher(this.onTap);

  final Future<void> Function(BuildContext context) onTap;

  @override
  Widget build(BuildContext context) =>
      Center(child: BhorButton(label: 'open', onPressed: () => onTap(context)));
}

void main() {
  group('form: new admission batch', () {
    testWidgets('per class, no fixed days: no subject, rate stored, no slots, no billing', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      await pumpApp(tester, const BatchFormScreen(kind: BatchKind.admission), overrides: _withStub(f));
      await _tall(tester);
      await _settle(tester);

      expect(find.text(bn.batchAdmNew), findsWidgets);
      expect(find.text(bn.batchAdmPayTitle), findsOneWidget);
      expect(find.text(bn.batchSubjectOptional), findsOneWidget);
      expect(find.text(bn.batchBillingTitle), findsNothing, reason: 'no student billing');
      expect(find.text(bn.batchAdmRateLabel), findsOneWidget, reason: 'per class is the default');

      await tester.enterText(find.byKey(const Key('batch-form-name')), kAdmName);
      await tester.pump();
      expect(find.text(bn.batchAdmReasonAmount), findsOneWidget);
      await tester.enterText(find.byKey(const Key('batch-form-fee')), '৫০০');
      await tester.pump();
      expect(find.text(bn.batchAdmReasonSlots), findsOneWidget);

      await tester.tap(find.byKey(const Key('batch-form-no-days-switch')));
      await tester.pump();
      expect(find.byKey(const Key('slot-stub')), findsNothing);
      expect(find.text(bn.batchAdmReasonSlots), findsNothing);
      await _tapSave(tester);

      final Batch created = f.store.batches.last;
      expect(created.name, kAdmName);
      expect(created.kind, BatchKind.admission);
      expect(created.isAdmission, isTrue);
      expect(created.subjectId, kNoSubjectId);
      expect(created.payType, AdmissionPayType.perClass);
      expect(created.perClassRate, 500);
      expect(f.store.fees[created.id]!.single.amount, 0, reason: 'per class has no monthly amount');
      expect(f.store.slots.where((Slot s) => s.batchId == created.id), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('monthly with weekly days: amount is the fee row, slots kept', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      await pumpApp(tester, const BatchFormScreen(kind: BatchKind.admission), overrides: _withStub(f));
      await _tall(tester);
      await _settle(tester);

      await tester.enterText(find.byKey(const Key('batch-form-name')), 'ভার্সিটি ভর্তি');
      await tester.tap(find.text(bn.batchAdmPayMonthly));
      await tester.pump();
      expect(find.text(bn.batchAdmMonthlyLabel), findsOneWidget);
      await tester.enterText(find.byKey(const Key('batch-form-fee')), '৮০০০');
      await tester.tap(find.byKey(const Key('slot-stub')));
      await tester.pump();
      await _tapSave(tester);

      final Batch created = f.store.batches.last;
      expect(created.kind, BatchKind.admission);
      expect(created.payType, AdmissionPayType.monthly);
      expect(created.perClassRate, isNull);
      expect(f.store.fees[created.id]!.single.amount, 8000);
      expect(f.store.slots.where((Slot s) => s.batchId == created.id).single.weekday, 4);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('the name must be unique among admission batches only', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      _addAdmission(f);
      await pumpApp(tester, const BatchFormScreen(kind: BatchKind.admission), overrides: _withStub(f));
      await _tall(tester);
      await _settle(tester);
      final int before = f.store.batches.length;

      await tester.enterText(find.byKey(const Key('batch-form-name')), '  মেডিকেল   ভর্তি ');
      await tester.enterText(find.byKey(const Key('batch-form-fee')), '৫০০');
      await tester.tap(find.byKey(const Key('batch-form-no-days-switch')));
      await tester.pump();
      expect(find.text(bn.batchAdmNameTaken), findsOneWidget);
      expect(find.text(bn.batchReasonNameTaken), findsOneWidget);
      await _tapSave(tester);
      expect(f.store.batches.length, before);

      // A regular batch's name is another kind: no clash.
      await tester.enterText(find.byKey(const Key('batch-form-name')), kBatches[0].name);
      await _settle(tester, 10);
      expect(find.text(bn.batchAdmNameTaken), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('edit: a new per-class rate is stored; monthly sets the amount from this month', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      _addAdmission(f);
      await pumpApp(tester, const BatchFormScreen(batchId: kAdm), overrides: _withStub(f));
      await _tall(tester);
      await _settle(tester);

      expect(find.text(bn.batchAdmEditTitle), findsWidgets);
      expect(find.text(fmtBn.digits('500')), findsOneWidget, reason: 'the rate is loaded');
      await tester.tap(find.text(bn.batchAdmPayMonthly));
      await tester.enterText(find.byKey(const Key('batch-form-fee')), '৬০০০');
      await tester.pump();
      await _tapSave(tester);

      final Batch b = f.store.batches.firstWhere((Batch x) => x.id == kAdm);
      expect(b.payType, AdmissionPayType.monthly);
      expect(b.perClassRate, isNull);
      expect(f.store.fees[kAdm]!.last.amount, 6000);
      expect(f.store.fees[kAdm]!.last.effective, kToday.yearMonth);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('Batches page', () {
    testWidgets('an "Admission batches" group after the subjects, with the tag and the pay', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      _addAdmission(f);
      await pumpApp(tester, const BatchesScreen(), overrides: f.overrides);
      tester.view.physicalSize = const Size(360, 1600);
      await _settle(tester);

      expect(find.text(bn.batchAdmGroup), findsOneWidget);
      expect(find.byType(AdmissionTag), findsOneWidget);
      expect(find.text(kAdmName), findsWidgets);
      expect(find.text(bn.batchAdmPerClass(fmtBn.money(500))), findsOneWidget);
      expect(find.text(bn.batchAdmNoFixedDays), findsOneWidget);
      final double physics = tester.getTopLeft(find.text(kSubjects[0].name)).dy;
      final double admission = tester.getTopLeft(find.text(bn.batchAdmGroup)).dy;
      expect(admission, greaterThan(physics));
    });

    testWidgets('desktop New… offers New admission batch and opens the admission form', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      await pumpApp(tester, const BatchesScreen(), viewport: TestViewport.desktop, overrides: _withStub(f));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('batches-new-menu')));
      await _settle(tester);
      expect(find.byKey(const ValueKey<String>('menu-new-admission')), findsOneWidget);
      await tester.tap(find.text(bn.batchAdmNew));
      await _settle(tester, 10);
      expect(find.text(bn.batchAdmPayTitle), findsOneWidget);
    });
  });

  group('detail', () {
    SeededFakes withHeld() {
      final SeededFakes f = seedFakes(withAttendance: false);
      _addAdmission(f);
      f.attendance.sessions
        ..add(_held(kAdm, const LocalDate(2026, 11, 3), note: 'মক টেস্ট'))
        ..add(_held(kAdm, const LocalDate(2026, 11, 17)))
        ..add(_held(kAdm, const LocalDate(2026, 10, 20)));
      return f;
    }

    testWidgets('month summary, held list, month steps; no students / fees tabs', (WidgetTester tester) async {
      final SeededFakes f = withHeld();
      await pumpApp(tester, const BatchDetailScreen(batchId: kAdm), overrides: f.overrides);
      await _tall(tester, 400);
      await _settle(tester, 10);

      expect(find.byType(AdmissionDetailView), findsOneWidget);
      expect(find.text(bn.batchTabStudents), findsNothing);
      expect(find.text(bn.batchTabFees), findsNothing);
      expect(find.byKey(const Key('adm-pay')), findsOneWidget);
      expect(tester.widget<BhorStatText>(find.byKey(const Key('adm-stat-held'))).value, fmtBn.number(2));
      expect(tester.widget<BhorStatText>(find.byKey(const Key('adm-stat-earned'))).amount, 1000);
      expect(find.textContaining('মক টেস্ট'), findsOneWidget);

      await tester.tap(find.byKey(const Key('adm-prev-month')));
      await _settle(tester, 8);
      expect(find.text(fmtBn.monthYear(const YearMonth(2026, 10))), findsOneWidget);
      expect(tester.widget<BhorStatText>(find.byKey(const Key('adm-stat-held'))).value, fmtBn.number(1));
      expect(tester.widget<BhorStatText>(find.byKey(const Key('adm-stat-earned'))).amount, 500);
      // Never past this month.
      await tester.tap(find.byKey(const Key('adm-next-month')));
      await _settle(tester, 8);
      expect(tester.widget<BhorIconButton>(find.byKey(const Key('adm-next-month'))).onPressed, isNull);
    });

    testWidgets('"Not held" takes a class off the count', (WidgetTester tester) async {
      final SeededFakes f = withHeld();
      await pumpApp(tester, const BatchDetailScreen(batchId: kAdm), overrides: f.overrides);
      await _tall(tester, 400);
      await _settle(tester, 10);

      final AttendanceSession first = f.attendance.sessions.first;
      await tester.tap(find.byKey(ValueKey<String>('adm-held-menu-${first.occ}')));
      await _settle(tester);
      expect(find.text(bn.batchAdmRemoveClass), findsOneWidget, reason: 'a one-off class can be deleted too');
      await tester.tap(find.text(bn.batchAdmUnmark));
      await _settle(tester, 10);

      expect(f.attendance.sessions.any((AttendanceSession s) => s.occ == first.occ), isFalse);
      expect(find.byKey(ValueKey<String>('adm-held-${first.occ}')), findsNothing);
      expect(tester.widget<BhorStatText>(find.byKey(const Key('adm-stat-held'))).value, fmtBn.number(1));
    });

    testWidgets('monthly pay: the month amount however many classes', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      _addAdmission(f, pay: AdmissionPayType.monthly, monthly: 7000);
      await pumpApp(tester, const BatchDetailScreen(batchId: kAdm), overrides: f.overrides);
      await _tall(tester, 400);
      await _settle(tester, 10);

      expect(find.byKey(const Key('adm-no-held')), findsOneWidget);
      expect(tester.widget<BhorStatText>(find.byKey(const Key('adm-stat-earned'))).amount, 7000);
      expect(find.text(bn.batchAdmMonthlyHelp), findsOneWidget);
    });

    testWidgets('Add class held (no fixed days): a one-off class held, with its note', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      _addAdmission(f);
      final Batch b = f.store.batches.last;
      await pumpApp(
        tester,
        _Launcher((BuildContext c) => showAddHeldClassPanel(c, batch: b, initialDate: kToday)),
        overrides: f.overrides,
      );
      await _tall(tester, 400);
      await tester.tap(find.text('open'));
      await _settle(tester, 10);

      expect(find.byKey(const Key('adm-held-date')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('adm-held-note')), 'বিশেষ ক্লাস');
      await tester.pump();
      await _tapSave(tester, find.byKey(const Key('adm-held-save')));

      final AttendanceSession s = f.attendance.sessions.single;
      expect(s.batchId, kAdm);
      expect(s.date, kToday);
      expect(s.startMin, 960, reason: 'no class that day: the default time');
      expect(s.note, 'বিশেষ ক্লাস');
      expect(s.occ.startsWith('x.'), isTrue);
    });

    testWidgets('Add class held on a day with its weekly class marks that class; twice says so', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      // kToday is a Saturday (ISO 6).
      _addAdmission(f, weekday: 6);
      final Batch b = f.store.batches.last;
      await pumpApp(
        tester,
        _Launcher((BuildContext c) => showAddHeldClassPanel(c, batch: b, initialDate: kToday)),
        overrides: f.overrides,
      );
      await _tall(tester, 400);
      await tester.tap(find.text('open'));
      await _settle(tester, 10);
      await _tapSave(tester, find.byKey(const Key('adm-held-save')));

      final AttendanceSession s = f.attendance.sessions.single;
      expect(s.occ, OccId.regular('slot-$kAdm', kToday));
      expect(s.startMin, 1080, reason: 'the time of that day\'s class');
      // The success moment closes the panel.
      await _settle(tester, 40);

      await tester.tap(find.text('open'));
      await _settle(tester, 10);
      await _tapSave(tester, find.byKey(const Key('adm-held-save')));
      expect(find.text(bn.batchAdmAlreadyHeld), findsOneWidget);
      expect(f.attendance.sessions.length, 1);
    });
  });

  group('earnings card (Fees › Collected)', () {
    Future<void> pumpCard(WidgetTester tester, SeededFakes f) async {
      await pumpApp(
        tester,
        const SingleChildScrollView(child: AdmissionEarningsCard(month: YearMonth(2026, 11))),
        overrides: f.overrides,
      );
      await _settle(tester, 8);
    }

    String line(int classes, int amount) => bn.batchAdmEarningsLine(
          bn.batchAdmClassCount(fmtBn.number(classes)),
          fmtBn.money(amount),
        );

    testWidgets('one place: classes and money of the month', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      _addAdmission(f);
      f.attendance.sessions
        ..add(_held(kAdm, const LocalDate(2026, 11, 3)))
        ..add(_held(kAdm, const LocalDate(2026, 11, 17)));
      await pumpCard(tester, f);
      expect(find.text(bn.batchAdmEarningsTitle), findsOneWidget);
      expect(find.text(line(2, 1000)), findsOneWidget);
    });

    testWidgets('2+ places and "All places": one line per centre', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      f.places.places.add(const Place(id: kCentre2, name: 'উত্তরা শাখা', sortOrder: 1));
      _addAdmission(f);
      _addAdmission(f, id: 'bat-adm2', name: 'ভার্সিটি', pay: AdmissionPayType.monthly, monthly: 3000, placeId: kCentre2);
      f.attendance.sessions.add(_held(kAdm, const LocalDate(2026, 11, 3)));
      await pumpCard(tester, f);
      expect(find.text(line(1, 3500)), findsOneWidget, reason: 'the total');
      expect(find.text('উত্তরা শাখা'), findsOneWidget);
      expect(find.text(line(1, 500)), findsOneWidget);
      expect(find.text(line(0, 3000)), findsOneWidget);
    });

    testWidgets('no admission batch: nothing shows', (WidgetTester tester) async {
      await pumpCard(tester, seedFakes());
      expect(find.byKey(const ValueKey<String>('coll-admission')), findsNothing);
    });
  });

  group('finish and delete', () {
    testWidgets('the finish panel asks no last fee month for an admission batch', (WidgetTester tester) async {
      await pumpApp(
        tester,
        SingleChildScrollView(
          child: ArchiveBatchBody(
            state: FinishState(on: kToday, month: kToday.yearMonth),
            today: kToday,
            earliest: const LocalDate(2026, 1, 1),
            weekStart: 6,
            admission: true,
          ),
        ),
      );
      expect(find.text(bn.batchAdmArchiveBody), findsOneWidget);
      expect(find.text(bn.batchArchiveLbmLabel), findsNothing);
    });

    testWidgets('⋮ Finish, then Delete with the admission wording', (WidgetTester tester) async {
      final SeededFakes f = seedFakes(withAttendance: false);
      _addAdmission(f);
      await pumpApp(tester, const BatchDetailScreen(batchId: kAdm), overrides: f.overrides);
      await _tall(tester, 400);
      await _settle(tester, 10);

      await tester.tap(find.byKey(const Key('adm-more')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('adm-finish')));
      await _settle(tester, 10);
      expect(find.text(bn.batchArchiveLbmLabel), findsNothing);
      await tester.tap(find.widgetWithText(BhorButton, bn.batchArchiveConfirm));
      await _settle(tester, 10);
      expect(f.store.batches.firstWhere((Batch b) => b.id == kAdm).archived, isTrue);
      expect(find.widgetWithText(BhorButton, bn.batchMenuUnarchive), findsOneWidget);

      await tester.tap(find.byKey(const Key('adm-more')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('adm-delete')));
      await _settle(tester, 10);
      expect(find.textContaining(bn.batchAdmDeleteBody(fmtBn.number(0))), findsOneWidget);
      await tester.tap(find.widgetWithText(BhorButton, bn.batchDeleteConfirm));
      await _settle(tester, 10);
      expect(f.store.batches.any((Batch b) => b.id == kAdm), isFalse);
    });
  });
}
