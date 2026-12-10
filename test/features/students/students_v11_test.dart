// Teacher feedback on v1.1 (docs/council/21, items 6, 7, 8, 10) on the
// students feature: bulk delete with the summed impact and Undo (and Undo
// after deleting one), "Select all (n)" in the selection bar, "Add many at
// once" from Add student with bulk add's own "Enrol in" choice, and the
// rejoin choices (which batches to go back to, or a different one).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/core/format/lang.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/data/repositories/students_repository.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/enrollment.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/place.dart';
import 'package:attendance_alamin/domain/models/student.dart';
import 'package:attendance_alamin/features/extras/ui/bulk_add_screen.dart';
import 'package:attendance_alamin/features/students/controllers/student_selection.dart';
import 'package:attendance_alamin/features/students/students_entry.dart';
import 'package:attendance_alamin/features/students/ui/left_students_screen.dart';
import 'package:attendance_alamin/features/students/ui/students_screen.dart';
import 'package:attendance_alamin/features/students/widgets/delete_students.dart';
import 'package:attendance_alamin/features/students/widgets/student_bulk_actions.dart';
import 'package:attendance_alamin/l10n/generated/app_localizations.dart';

import '../../helpers/fixtures.dart';
import '../../helpers/pump_app.dart';

final AppLocalizations bn = lookupAppLocalizations(const Locale('bn'));

class _Launcher extends StatelessWidget {
  const _Launcher(this.onTap);

  final Future<void> Function(BuildContext context) onTap;

  @override
  Widget build(BuildContext context) => Center(
        child: BhorButton(label: 'open', onPressed: () => onTap(context)),
      );
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final Finder f = find.byKey(ValueKey<String>(key));
  await tester.ensureVisible(f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> _check(WidgetTester tester, String studentId) async {
  await tester.tap(find.byKey(ValueKey<String>('stu-check-$studentId')));
  await tester.pumpAndSettle();
}

/// The red button of the open confirm dialog.
Finder get _confirmButton => find.descendant(
      of: find.byType(BhorDialog),
      matching: find.byWidgetPredicate((Widget w) => w is BhorButton && w.variant == BhorButtonVariant.danger),
    );

bool _has(SeededFakes f, String id) => f.students.students.any((Student s) => s.id == id);

Batch _copyBatch(Batch b, {LocalDate? archivedOn, String? id, String? name, String? placeId, int? sortOrder}) =>
    Batch(
      id: id ?? b.id,
      subjectId: b.subjectId,
      name: name ?? b.name,
      billingType: b.billingType,
      createdOn: b.createdOn,
      sortOrder: sortOrder ?? b.sortOrder,
      archivedOn: archivedOn ?? b.archivedOn,
      kind: b.kind,
      placeId: placeId ?? b.placeId,
    );

/// Sara left on 15 Nov; both her enrolments (Physics A, Chem B) ended then.
SeededFakes _saraLeft({bool chemFinished = false, bool twoPlaces = false}) {
  final SeededFakes f = seedFakes();
  const LocalDate left = LocalDate(2026, 11, 15);
  final int i = f.students.students.indexWhere((Student s) => s.id == kStuSara);
  final Student s = f.students.students[i];
  f.students.students[i] = Student(
    id: s.id,
    name: s.name,
    roll: s.roll,
    phone: s.phone,
    guardianName: s.guardianName,
    guardianPhone: s.guardianPhone,
    admissionDate: s.admissionDate,
    status: StudentStatus.left,
    leftDate: left,
  );
  for (final String id in <String>[kEnrSaraPhys, kEnrSaraChem]) {
    final int j = f.enrollments.enrollments.indexWhere((Enrollment e) => e.id == id);
    final Enrollment e = f.enrollments.enrollments[j];
    f.enrollments.enrollments[j] = Enrollment(
      id: e.id,
      studentId: e.studentId,
      batchId: e.batchId,
      joinDate: e.joinDate,
      startMonth: e.startMonth,
      endMonth: const YearMonth(2026, 11),
      endDate: left,
    );
  }
  if (chemFinished) {
    final int k = f.store.batches.indexWhere((Batch b) => b.id == kBatChemB);
    f.store.batches[k] = _copyBatch(f.store.batches[k], archivedOn: const LocalDate(2026, 11, 18));
  }
  if (twoPlaces) {
    f.places.places.add(const Place(id: 'place-home', name: 'বাসার টিউশন', sortOrder: 1));
    f.store.batches.add(_copyBatch(kBatches.first,
        id: 'bat-home', name: 'হোম ব্যাচ', placeId: 'place-home', sortOrder: 5));
  }
  return f;
}

Future<void> _openRejoin(WidgetTester tester, SeededFakes f) async {
  await pumpApp(tester, const LeftStudentsScreen(), overrides: f.overrides);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey<String>('stu-left-rejoin-$kStuSara')));
  await tester.pumpAndSettle();
}

void main() {
  group('item 8: Select all', () {
    testWidgets('selects the listed students and then hides', (WidgetTester tester) async {
      await pumpApp(tester, const StudentsScreen(), viewport: TestViewport.desktop, overrides: seedFakes().overrides);
      await tester.pumpAndSettle();
      await _check(tester, kStuRahim);
      expect(find.text('১ জন বাছাই করা'), findsOneWidget);
      expect(find.text(bn.stuBulkSelectAll('৪')), findsOneWidget);

      await _tapKey(tester, 'stu-bulk-select-all');
      expect(find.text('৪ জন বাছাই করা'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('stu-bulk-select-all')), findsNothing);
    });

    testWidgets('phone: Select all and Delete are in the Actions menu', (WidgetTester tester) async {
      await pumpApp(tester, const StudentsScreen(), overrides: seedFakes().overrides);
      await tester.pumpAndSettle();
      await tester.longPress(find.byKey(const ValueKey<String>('stu-row-$kStuRahim')));
      await tester.pumpAndSettle();
      await _tapKey(tester, 'stu-bulk-menu');
      expect(find.byKey(const ValueKey<String>('stu-bulk-item-delete')), findsOneWidget);
      await _tapKey(tester, 'stu-bulk-item-select-all');
      expect(find.text('৪ জন বাছাই করা'), findsOneWidget);
    });

    for (final Size size in const <Size>[Size(1214, 800), Size(910, 800)]) {
      for (final bool english in const <bool>[false, true]) {
        testWidgets('the bar with Select all and Delete never overflows '
            '[${size.width.toInt()}, ${english ? 'en' : 'bn'}]', (WidgetTester tester) async {
          await pumpApp(
            tester,
            const StudentsScreen(),
            viewport: TestViewport.desktop,
            lang: english ? Lang.en : Lang.bn,
            overrides: seedFakes().overrides,
          );
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          // At 910 the list has no hover boxes: select through the controller.
          ProviderScope.containerOf(tester.element(find.byType(StudentsScreen)))
              .read(stuSelectionProvider.notifier)
              .toggle(kStuKarim);
          await tester.pumpAndSettle();
          expect(find.byKey(StudentSelectionBar.barKey), findsOneWidget);
          // Wide bar: Delete and Select all are buttons; narrow: in Actions.
          final bool wide = find.byKey(const ValueKey<String>('stu-bulk-delete')).evaluate().isNotEmpty;
          expect(wide || find.byKey(const ValueKey<String>('stu-bulk-menu')).evaluate().isNotEmpty, isTrue);
          if (wide) expect(find.byKey(const ValueKey<String>('stu-bulk-select-all')), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('item 6: delete with Undo', () {
    test('the impact of several students is summed', () async {
      final SeededFakes f = seedFakes();
      f.students.impactById[kStuRahim] = const DeleteImpact(sessions: 10, payments: 2, students: 1);
      f.students.impactById[kStuNila] = const DeleteImpact(sessions: 5, payments: 0, students: 1);
      expect(await totalDeleteImpact(f.students, <String>[kStuRahim, kStuNila]),
          const DeleteImpact(sessions: 15, payments: 2, students: 2));
    });

    testWidgets('bulk Delete confirms the total, warns about payments, deletes and Undo restores',
        (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      f.students.impactById[kStuRahim] = const DeleteImpact(sessions: 10, payments: 2, students: 1);
      f.students.impactById[kStuNila] = const DeleteImpact(sessions: 5, payments: 0, students: 1);
      await pumpApp(tester, const StudentsScreen(), viewport: TestViewport.desktop, overrides: f.overrides);
      await tester.pumpAndSettle();
      await _check(tester, kStuRahim);
      await _check(tester, kStuNila);
      await _tapKey(tester, 'stu-bulk-delete');

      expect(find.text(bn.stuBulkDeleteTitle('২')), findsOneWidget);
      expect(find.textContaining(bn.stuBulkDeleteBody('২', '২', '১৫')), findsOneWidget);
      expect(find.textContaining(bn.stuBulkDeletePaymentsWarn), findsOneWidget);
      await tester.tap(_confirmButton);
      await tester.pumpAndSettle();

      expect(_has(f, kStuRahim), isFalse);
      expect(_has(f, kStuNila), isFalse);
      expect(_has(f, kStuKarim), isTrue);
      expect(find.byKey(StudentSelectionBar.barKey), findsNothing);
      expect(find.text(bn.stuBulkDeleted('২')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('stu-delete-undo')));
      await tester.pumpAndSettle();
      expect(f.students.restored, <String>[kStuRahim, kStuNila]);
      expect(_has(f, kStuRahim), isTrue);
      expect(_has(f, kStuNila), isTrue);
      expect(find.text(bn.stuDeleteUndone), findsOneWidget);
    });

    testWidgets('no payments: no warning; cancel deletes nothing', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      await pumpApp(tester, const StudentsScreen(), viewport: TestViewport.desktop, overrides: f.overrides);
      await tester.pumpAndSettle();
      await _check(tester, kStuKarim);
      await _check(tester, kStuNila);
      await _tapKey(tester, 'stu-bulk-delete');
      expect(find.textContaining(bn.stuBulkDeletePaymentsWarn), findsNothing);
      await tester.tap(find.descendant(
        of: find.byType(BhorDialog),
        matching: find.byWidgetPredicate((Widget w) => w is BhorIconButton && w.semanticLabel == bn.commonClose),
      ));
      await tester.pumpAndSettle();
      expect(_has(f, kStuKarim), isTrue);
      expect(f.students.deleted, isEmpty);
      expect(find.byKey(StudentSelectionBar.barKey), findsOneWidget, reason: 'still selected');
    });

    testWidgets('deleting one student (the profile flow) also offers Undo', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      f.students.impact = const DeleteImpact(sessions: 3, payments: 1, students: 1);
      var left = false;
      await pumpApp(
        tester,
        _Launcher((BuildContext c) async {
          final Student karim = f.students.students.firstWhere((Student s) => s.id == kStuKarim);
          await deleteStudentsWithUndo(c, <Student>[karim], onDeleted: () => left = true);
        }),
        overrides: f.overrides,
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text(bn.stuDeleteTitle('করিম হোসেন')), findsOneWidget);
      expect(find.text(bn.stuDeleteBody('৩', '১')), findsOneWidget);
      await tester.tap(_confirmButton);
      await tester.pumpAndSettle();
      expect(_has(f, kStuKarim), isFalse);
      expect(left, isTrue);
      expect(find.text(bn.stuDeleted('করিম হোসেন')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('stu-delete-undo')));
      await tester.pumpAndSettle();
      expect(_has(f, kStuKarim), isTrue);
    });
  });

  group('item 7: Add many at once', () {
    testWidgets('the Add student panel links to bulk add, with the chosen batch', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      await pumpApp(
        tester,
        _Launcher((BuildContext c) async {
          await openAddStudent(c, batchId: kBatChemB);
        }),
        viewport: TestViewport.desktop,
        overrides: f.overrides,
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await _tapKey(tester, 'stu-form-add-many');

      expect(find.byKey(const ValueKey<String>('stu-field-name')), findsNothing);
      expect(find.byKey(const ValueKey<String>('bulk-name')), findsOneWidget);
      expect(tester.widget<BhorSelect<String>>(find.byKey(const ValueKey<String>('bulk-form-batch'))).value,
          kBatChemB);
    });

    testWidgets('something typed: asks before leaving the form', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      await pumpApp(
        tester,
        _Launcher((BuildContext c) async {
          await openAddStudent(c);
        }),
        viewport: TestViewport.desktop,
        overrides: f.overrides,
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey<String>('stu-field-name')), 'আয়েশা');
      await tester.pumpAndSettle();
      await _tapKey(tester, 'stu-form-add-many');
      expect(find.text(bn.commonDiscardTitle), findsOneWidget);

      await tester.tap(find.text(bn.commonDiscardKeep));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('stu-field-name')), findsOneWidget, reason: 'kept editing');
      expect(find.byKey(const ValueKey<String>('bulk-name')), findsNothing);

      await _tapKey(tester, 'stu-form-add-many');
      await tester.tap(find.text(bn.commonDiscardConfirm));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('bulk-name')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('bulk-enroll-kind-none')), findsOneWidget);
    });

    testWidgets('editing a student has no Add many link', (WidgetTester tester) async {
      await pumpApp(
        tester,
        _Launcher((BuildContext c) async {
          await openEditStudent(c, studentId: kStuRahim);
        }),
        viewport: TestViewport.desktop,
        overrides: seedFakes().overrides,
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('stu-form-add-many')), findsNothing);
    });

    testWidgets('bulk add without a batch: Not yet adds students only', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      await pumpApp(tester, const BulkAddScreen(), overrides: f.overrides);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('bulk-billing-note')), findsNothing);
      final int enrolments = f.enrollments.enrollments.length;

      await tester.enterText(find.byKey(const ValueKey<String>('bulk-name')), 'আয়েশা খাতুন');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('bulk-save')));
      await tester.pumpAndSettle();
      expect(f.students.students.any((Student s) => s.name == 'আয়েশা খাতুন'), isTrue);
      expect(f.enrollments.enrollments.length, enrolments, reason: 'Not yet: no enrolment');
    });

    testWidgets('bulk add: choosing a batch enrols the next students', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      await pumpApp(tester, const BulkAddScreen(), overrides: f.overrides);
      await tester.pumpAndSettle();
      await _tapKey(tester, 'bulk-enroll-kind-batch');
      tester.widget<BhorSelect<String>>(find.byKey(const ValueKey<String>('bulk-form-batch'))).onChanged!(kBatChemB);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('bulk-billing-note')), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey<String>('bulk-name')), 'বিলাল');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('bulk-save')));
      await tester.pumpAndSettle();
      final Student added = f.students.students.firstWhere((Student s) => s.name == 'বিলাল');
      final Enrollment e = f.enrollments.enrollments.firstWhere((Enrollment e) => e.studentId == added.id);
      expect(e.batchId, kBatChemB);
    });

    testWidgets('the batch ⋮ entry keeps its batch preselected', (WidgetTester tester) async {
      await pumpApp(tester, const BulkAddScreen(batchId: kBatPhysA), overrides: seedFakes().overrides);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('bulk-enroll-kind-batch')), findsOneWidget);
      expect(tester.widget<BhorSelect<String>>(find.byKey(const ValueKey<String>('bulk-form-batch'))).value,
          kBatPhysA);
    });
  });

  group('item 10: rejoin choices', () {
    testWidgets('lists what they left; a finished batch is disabled and not re-opened',
        (WidgetTester tester) async {
      final SeededFakes f = _saraLeft(chemFinished: true);
      await _openRejoin(tester, f);
      expect(find.text(bn.stuRejoinBackTo), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('stu-rejoin-enr-$kEnrSaraPhys')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('stu-rejoin-enr-$kEnrSaraChem')), findsOneWidget);
      expect(find.text(bn.stuRejoinFinished), findsOneWidget);
      final BhorCheckbox chem = tester.widget<BhorCheckbox>(find.descendant(
          of: find.byKey(const ValueKey<String>('stu-rejoin-enr-$kEnrSaraChem')), matching: find.byType(BhorCheckbox)));
      expect((chem.value, chem.onChanged), (false, null));

      await _tapKey(tester, 'stu-rejoin-confirm');
      expect(f.students.rejoinEnrollmentIds, <String>{kEnrSaraPhys});
      expect(f.students.rejoinNewBatchId, isNull);
    });

    testWidgets('unticking a batch leaves it out', (WidgetTester tester) async {
      final SeededFakes f = _saraLeft();
      await _openRejoin(tester, f);
      await tester.tap(find.descendant(
          of: find.byKey(const ValueKey<String>('stu-rejoin-enr-$kEnrSaraPhys')), matching: find.byType(BhorCheckbox)));
      await tester.pumpAndSettle();
      await _tapKey(tester, 'stu-rejoin-confirm');
      expect(f.students.rejoinEnrollmentIds, <String>{kEnrSaraChem});
    });

    testWidgets('one place: Join a different batch goes straight to the batch picker', (WidgetTester tester) async {
      final SeededFakes f = _saraLeft();
      await _openRejoin(tester, f);
      await _tapKey(tester, 'stu-rejoin-different');
      expect(find.byKey(const ValueKey<String>('stu-rejoin-place')), findsNothing);
      expect(tester.widget<BhorButton>(find.byKey(const ValueKey<String>('stu-rejoin-confirm'))).onPressed, isNull);
      tester.widget<BhorSelect<String>>(find.byKey(const ValueKey<String>('stu-rejoin-form-batch'))).onChanged!(kBatChemB);
      await tester.pumpAndSettle();
      await _tapKey(tester, 'stu-rejoin-confirm');
      expect(f.students.rejoinNewBatchId, kBatChemB);
      expect(f.students.rejoinEnrollmentIds, isEmpty);
      expect(f.students.rejoinedOn, kToday);
    });

    testWidgets('two places: pick the centre, then a batch there', (WidgetTester tester) async {
      final SeededFakes f = _saraLeft(twoPlaces: true);
      await _openRejoin(tester, f);
      await _tapKey(tester, 'stu-rejoin-different');
      final Finder place = find.byKey(const ValueKey<String>('stu-rejoin-place'));
      expect(place, findsOneWidget);
      expect(tester.widget<BhorSelect<String>>(place).value, kDefaultPlaceId, reason: 'where she was');
      tester.widget<BhorSelect<String>>(place).onChanged!('place-home');
      await tester.pumpAndSettle();
      final BhorSelect<String> batch =
          tester.widget<BhorSelect<String>>(find.byKey(const ValueKey<String>('stu-rejoin-form-batch')));
      expect(batch.options.map((BhorOption<String> o) => o.value), <String>['bat-home']);
      batch.onChanged!('bat-home');
      await tester.pumpAndSettle();
      await _tapKey(tester, 'stu-rejoin-confirm');
      expect(f.students.rejoinNewBatchId, 'bat-home');
    });

    testWidgets('back to the same batch after looking at others', (WidgetTester tester) async {
      final SeededFakes f = _saraLeft();
      await _openRejoin(tester, f);
      await _tapKey(tester, 'stu-rejoin-different');
      await _tapKey(tester, 'stu-rejoin-same');
      await _tapKey(tester, 'stu-rejoin-confirm');
      expect(f.students.rejoinEnrollmentIds, <String>{kEnrSaraPhys, kEnrSaraChem});
      expect(f.students.rejoinNewBatchId, isNull);
    });
  });
}
