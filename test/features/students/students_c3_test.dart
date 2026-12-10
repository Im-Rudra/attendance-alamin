// Wave C3 (teacher's feedback items 11 + 14 and answer 5): the school /
// college field with suggestions, its place on the profile, the students
// table and filter, the CSV export and import, the receipt card and the
// shared receipt text, and "Mark as left instead" in the delete confirm.

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/core/format/app_format.dart';
import 'package:attendance_alamin/core/format/lang.dart';
import 'package:attendance_alamin/core/templates/default_templates.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/payment.dart';
import 'package:attendance_alamin/domain/models/student.dart';
import 'package:attendance_alamin/features/extras/controllers/csv_export.dart';
import 'package:attendance_alamin/features/extras/csv_student_parser.dart';
import 'package:attendance_alamin/features/payments/payments_entry.dart';
import 'package:attendance_alamin/features/payments/receipt_text.dart';
import 'package:attendance_alamin/features/students/controllers/student_form_model.dart';
import 'package:attendance_alamin/features/students/controllers/student_providers.dart';
import 'package:attendance_alamin/features/students/ui/student_form_screen.dart';
import 'package:attendance_alamin/features/students/ui/student_profile_screen.dart';
import 'package:attendance_alamin/features/students/ui/students_screen.dart';
import 'package:attendance_alamin/features/students/widgets/delete_students.dart';
import 'package:attendance_alamin/features/students/widgets/students_list_pane.dart';
import 'package:attendance_alamin/l10n/generated/app_localizations.dart';

import '../../helpers/fixtures.dart';
import '../../helpers/pump_app.dart';

final AppLocalizations bn = lookupAppLocalizations(const Locale('bn'));
final AppLocalizations en = lookupAppLocalizations(const Locale('en'));

const String _ideal = 'আইডিয়াল স্কুল';
const String _notre = 'নটর ডেম কলেজ';

class _Launcher extends StatelessWidget {
  const _Launcher(this.onTap);

  final Future<void> Function(BuildContext context) onTap;

  @override
  Widget build(BuildContext context) => BhorScaffold(
        body: Center(child: BhorButton(label: 'open', onPressed: () => onTap(context))),
      );
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final Finder f = find.byKey(ValueKey<String>(key));
  await tester.ensureVisible(f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

/// Sets the school / college of [id] in the fake store.
void _setInstitution(SeededFakes f, String id, String? institution) {
  final int i = f.students.students.indexWhere((Student s) => s.id == id);
  final Student s = f.students.students[i];
  f.students.students[i] = Student(
    id: s.id,
    name: s.name,
    roll: s.roll,
    phone: s.phone,
    guardianName: s.guardianName,
    guardianPhone: s.guardianPhone,
    admissionDate: s.admissionDate,
    status: s.status,
    leftDate: s.leftDate,
    notes: s.notes,
    hasPhoto: s.hasPhoto,
    institution: institution,
  );
}

SeededFakes _withSchools() {
  final SeededFakes f = seedFakes();
  _setInstitution(f, kStuRahim, _ideal);
  _setInstitution(f, kStuKarim, _ideal);
  _setInstitution(f, kStuSara, _notre);
  return f;
}

void main() {
  group('suggestions', () {
    const List<String> known = <String>['Ideal School', 'Notre Dame College', 'Ideal Academy', 'Holy Cross'];

    test('filtered as you type, ignoring case; the exact text is not suggested', () {
      expect(suggestInstitutions(known, 'ideal'), <String>['Ideal School', 'Ideal Academy']);
      expect(suggestInstitutions(known, 'NOTRE'), <String>['Notre Dame College']);
      expect(suggestInstitutions(known, 'ideal school'), isEmpty);
      expect(suggestInstitutions(known, 'zzz'), isEmpty);
      expect(suggestInstitutions(known, '  dame  '), <String>['Notre Dame College']);
    });

    test('nothing typed gives the first few, in the given order; the limit holds', () {
      expect(suggestInstitutions(known, ''), known);
      expect(suggestInstitutions(known, '', limit: 2), <String>['Ideal School', 'Notre Dame College']);
    });

    test('Bangla names match too', () {
      expect(suggestInstitutions(<String>[_ideal, _notre], 'নটর'), <String>[_notre]);
    });
  });

  group('the school / college filter', () {
    StudentRow row(String id, String? school) => StudentRow(
          student: Student(
            id: id,
            name: id,
            admissionDate: const LocalDate(2026, 1, 1),
            status: StudentStatus.active,
            institution: school,
          ),
          batches: const [],
        );

    test('matches ignoring case and extra spaces; clearing shows everyone', () {
      final List<StudentRow> rows = <StudentRow>[
        row('a', 'Ideal School'),
        row('b', ' ideal   school '),
        row('c', 'Notre Dame'),
        row('d', null),
      ];
      List<String> ids(StudentFilter f) => <String>[for (final StudentRow r in applyStudentFilter(rows, f)) r.id];
      expect(ids(const StudentFilter(institution: 'Ideal School')), <String>['a', 'b']);
      expect(ids(const StudentFilter()), <String>['a', 'b', 'c', 'd']);
      expect(ids(const StudentFilter(institution: 'Ideal School').copyWith(clearInstitution: true)),
          <String>['a', 'b', 'c', 'd']);
      expect(institutionKey('  Ideal   School '), 'ideal school');
    });
  });

  group('csv', () {
    test('the students export has a School / college column', () {
      final SeededFakes f = _withSchools();
      final CsvFile file = buildStudentsCsv(
        l10n: en,
        month: const YearMonth(2026, 11),
        students: f.students.students,
        enrollments: const [],
        batches: const [],
      );
      final List<String> lines = utf8.decode(file.bytes.sublist(3)).trimRight().split('\r\n');
      expect(lines.first, 'Roll,Name,Phone,Guardian,Guardian phone,School / college,Status,Admission date,Batches');
      expect(lines.where((String l) => l.contains(_ideal)), hasLength(2));
      expect(lines.where((String l) => l.contains(_notre)), hasLength(1));
    });

    test('import: an optional school column, found by its header', () {
      final List<CsvStudentRow> rows =
          parseStudentCsv('name,phone,roll,school\nRahim,01712345678,5,Ideal School\nKarim,01812345678,6,\n');
      expect(rows[0].institution, 'Ideal School');
      expect(rows[1].institution, isNull);
      expect(rows[0].phone, '01712345678');
      expect(rows[0].roll, '05');
    });

    test('import: Bangla header, any column order, spaces collapsed', () {
      final List<CsvStudentRow> rows = parseStudentCsv('স্কুল / কলেজ,নাম,ফোন\n"নটর  ডেম কলেজ",আয়েশা,০১৭১২৩৪৫৬৭৮\n');
      expect(rows.single.name, 'আয়েশা');
      expect(rows.single.institution, 'নটর ডেম কলেজ');
      expect(rows.single.phone, '01712345678');
    });

    test('import: without a header the fourth column is the school; old three-column files still work', () {
      expect(parseStudentCsv('Rahim,01712345678,5,Ideal School').single.institution, 'Ideal School');
      expect(parseStudentCsv('Rahim,01712345678,5').single.institution, isNull);
    });

    test('a flagged row keeps its school', () {
      final List<CsvStudentRow> rows = parseStudentCsv(
        'name,phone,school\nRahim,01712345678,Ideal\nRahim,01712345678,Ideal\n',
      );
      expect(rows[1].problem, CsvProblem.duplicate);
      expect(rows[1].institution, 'Ideal');
    });
  });

  group('the shared receipt text', () {
    final ReceiptFacts facts = ReceiptFacts(
      studentName: 'Rahim',
      roll: '12',
      batchName: 'Physics A',
      guardianPhone: '01811223344',
      institution: 'Ideal School',
      rows: <Payment>[
        Payment(
          id: 'p',
          receiptId: 'r',
          studentId: 's',
          enrollmentId: 'e',
          batchId: 'b',
          billingMonth: const YearMonth(2026, 11),
          amount: 1000,
          paidOn: const LocalDate(2026, 11, 21),
          method: PaymentMethod.cash,
          receiptNo: '2026-0007',
        ),
      ],
      partialMonths: const <YearMonth>{},
      remaining: 0,
    );

    String render(Lang lang, ReceiptFacts f, {String? template}) => renderReceiptText(
          facts: f,
          template: template ?? DefaultTemplates.receipt(lang),
          center: 'Alo',
          fmt: AppFormat(lang),
          l10n: lookupAppLocalizations(Locale(lang.code)),
          today: const LocalDate(2026, 11, 21),
          methodLabel: 'Cash',
          paidOn: const LocalDate(2026, 11, 21),
        );

    ReceiptFacts without({bool phone = false, bool school = false}) => ReceiptFacts(
          studentName: facts.studentName,
          roll: facts.roll,
          batchName: facts.batchName,
          guardianPhone: phone ? null : facts.guardianPhone,
          institution: school ? null : facts.institution,
          rows: facts.rows,
          partialMonths: facts.partialMonths,
          remaining: facts.remaining,
        );

    test('English default: guardian phone and school on their own lines under the student', () {
      final List<String> lines = render(Lang.en, facts).split('\n');
      final int at = lines.indexWhere((String l) => l.startsWith('Student:'));
      expect(lines[at + 1], "Guardian's phone: 01811223344");
      expect(lines[at + 2], 'School / college: Ideal School');
      expect(lines[at + 3], 'Batch: Physics A');
    });

    test('Bangla default: the same two lines, with Bangla digits', () {
      final List<String> lines = render(Lang.bn, facts).split('\n');
      final int at = lines.indexWhere((String l) => l.startsWith('শিক্ষার্থী:'));
      expect(lines[at + 1], 'অভিভাবকের ফোন: ০১৮১১২২৩৩৪৪');
      expect(lines[at + 2], 'স্কুল/কলেজ: Ideal School');
      expect(lines[at + 3], startsWith('ব্যাচ:'));
    });

    test('a missing value drops its whole line (never an empty label)', () {
      final String noSchool = render(Lang.en, without(school: true));
      expect(noSchool, isNot(contains('School')));
      expect(noSchool, contains("Guardian's phone: 01811223344"));
      final String noPhone = render(Lang.bn, without(phone: true));
      expect(noPhone, isNot(contains('অভিভাবকের ফোন')));
      expect(noPhone, contains('স্কুল/কলেজ: Ideal School'));
      final String neither = render(Lang.en, without(phone: true, school: true));
      expect(neither, contains('Student: Rahim (12)\nBatch: Physics A\nMonths:'));
    });

    test("a teacher's own template is not touched", () {
      expect(render(Lang.en, facts, template: 'Hi {student}'), 'Hi Rahim');
      expect(render(Lang.en, facts, template: 'School: {institution}'), 'School: Ideal School');
      expect(render(Lang.en, without(school: true), template: 'Hi {student}, {institution} thanks'),
          'Hi Rahim thanks');
    });
  });

  group('receipt card', () {
    Future<void> openReceipt(WidgetTester tester, SeededFakes f) async {
      await pumpApp(
        tester,
        _Launcher((BuildContext c) => showReceiptSheet(c, receiptId: 'rcp-2')),
        overrides: f.overrides,
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('the school sits under the guardian phone', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      _setInstitution(f, kStuRahim, _ideal);
      await openReceipt(tester, f);
      expect(tester.widget<Text>(find.byKey(const ValueKey<String>('pay-receipt-institution'))).data, _ideal);
      expect(find.byKey(const ValueKey<String>('pay-receipt-guardian-phone')), findsOneWidget);
      final double phoneY = tester.getTopLeft(find.byKey(const ValueKey<String>('pay-receipt-guardian-phone'))).dy;
      final double schoolY = tester.getTopLeft(find.byKey(const ValueKey<String>('pay-receipt-institution'))).dy;
      expect(schoolY, greaterThan(phoneY));
      expect(find.text(bn.payInstitution), findsOneWidget);
    });

    testWidgets('no school, no line', (WidgetTester tester) async {
      await openReceipt(tester, seedFakes());
      expect(find.byKey(const ValueKey<String>('pay-receipt-institution')), findsNothing);
    });
  });

  group('the form', () {
    testWidgets('typing shows matching schools; a tap fills the field; it is saved', (WidgetTester tester) async {
      final SeededFakes f = _withSchools();
      await pumpApp(tester, const StudentFormScreen(), overrides: f.overrides);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('stu-field-institution')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('stu-institution-suggestions')), findsNothing);

      await tester.enterText(find.byKey(const ValueKey<String>('stu-field-name')), 'নতুন ছাত্র');
      await tester.enterText(find.byKey(const ValueKey<String>('stu-field-institution')), 'নটর');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('stu-institution-$_notre')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('stu-institution-$_ideal')), findsNothing);

      await _tapKey(tester, 'stu-institution-$_notre');
      expect(tester.widget<BhorTextField>(find.byKey(const ValueKey<String>('stu-field-institution'))).controller!.text,
          _notre);
      // Exactly what was typed in full is no longer suggested.
      expect(find.byKey(const ValueKey<String>('stu-institution-suggestions')), findsNothing);

      await tester.tap(find.widgetWithText(BhorButton, bn.stuSave));
      await tester.pumpAndSettle();
      final Student saved = f.students.students.firstWhere((Student s) => s.name == 'নতুন ছাত্র');
      expect(saved.institution, _notre);
    });

    testWidgets('editing a student shows and keeps the school', (WidgetTester tester) async {
      final SeededFakes f = _withSchools();
      await pumpApp(tester, const StudentFormScreen(studentId: kStuSara), overrides: f.overrides);
      await tester.pumpAndSettle();
      expect(tester.widget<BhorTextField>(find.byKey(const ValueKey<String>('stu-field-institution'))).controller!.text,
          _notre);
      await tester.tap(find.widgetWithText(BhorButton, bn.stuSave));
      await tester.pumpAndSettle();
      expect(f.students.students.firstWhere((Student s) => s.id == kStuSara).institution, _notre);
    });
  });

  group('profile', () {
    testWidgets('the header names the school; none, no line', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      _setInstitution(f, kStuRahim, _ideal);
      await pumpApp(tester, const StudentProfileScreen(studentId: kStuRahim), overrides: f.overrides);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const ValueKey<String>('stu-institution-line'))).data,
          bn.stuInstitutionLine(_ideal));
    });

    testWidgets('a student without one shows no line', (WidgetTester tester) async {
      await pumpApp(tester, const StudentProfileScreen(studentId: kStuKarim), overrides: seedFakes().overrides);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('stu-institution-line')), findsNothing);
    });
  });

  group('students table', () {
    testWidgets('column and filter chip when somebody has a school; the chip filters', (WidgetTester tester) async {
      await pumpApp(
        tester,
        const BhorScaffold(body: StudentsListPane(table: true)),
        viewport: TestViewport.desktop,
        overrides: _withSchools().overrides,
      );
      await tester.pumpAndSettle();
      // The column header and the chip carry the same words.
      expect(find.text(bn.stuColInstitution), findsNWidgets(2));
      expect(find.text(_ideal), findsNWidgets(2));
      expect(find.text('সারা আক্তার'), findsOneWidget);

      await _tapKey(tester, 'stu-filter-institution');
      await _tapKey(tester, 'stu-institution-choice-$_notre');
      expect(find.text('সারা আক্তার'), findsOneWidget);
      expect(find.text('রহিম উদ্দিন'), findsNothing);
      expect(find.text('করিম হোসেন'), findsNothing);

      await _tapKey(tester, 'stu-filter-institution');
      await _tapKey(tester, 'stu-institution-choice-');
      expect(find.text('রহিম উদ্দিন'), findsOneWidget);
    });

    testWidgets('nobody has a school: no column, no chip', (WidgetTester tester) async {
      await pumpApp(
        tester,
        const BhorScaffold(body: StudentsListPane(table: true)),
        viewport: TestViewport.desktop,
        overrides: seedFakes().overrides,
      );
      await tester.pumpAndSettle();
      expect(find.text(bn.stuColInstitution), findsNothing);
      expect(find.byKey(const ValueKey<String>('stu-filter-institution')), findsNothing);
    });
  });

  group('delete offers "Mark as left instead"', () {
    testWidgets('single: the secondary button opens the mark-left form and deletes nothing', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      await pumpApp(
        tester,
        _Launcher((BuildContext c) async {
          final Student karim = f.students.students.firstWhere((Student s) => s.id == kStuKarim);
          await deleteStudentsWithUndo(c, <Student>[karim]);
        }),
        viewport: TestViewport.desktop,
        overrides: f.overrides,
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text(bn.stuDeleteMarkLeft), findsOneWidget);
      // Delete stays the red one.
      final Finder red = find.byWidgetPredicate(
        (Widget w) => w is BhorButton && w.variant == BhorButtonVariant.danger && w.label == bn.commonDelete,
      );
      expect(red, findsOneWidget);

      await tester.tap(find.text(bn.stuDeleteMarkLeft));
      await tester.pumpAndSettle();
      expect(find.text(bn.stuLeftTitle), findsOneWidget);
      expect(f.students.deleted, isEmpty);
      expect(f.students.students.any((Student s) => s.id == kStuKarim), isTrue);
    });

    testWidgets('bulk: the secondary button runs the bulk mark-left form', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      await pumpApp(tester, const StudentsScreen(), viewport: TestViewport.desktop, overrides: f.overrides);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('stu-check-$kStuKarim')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('stu-check-$kStuNila')));
      await tester.pumpAndSettle();
      await _tapKey(tester, 'stu-bulk-delete');
      expect(find.textContaining(bn.stuDeleteLeftHint), findsOneWidget);

      await tester.tap(find.text(bn.stuDeleteMarkLeft));
      await tester.pumpAndSettle();
      expect(find.text(bn.stuBulkLeftTitle('২')), findsOneWidget);
      expect(f.students.deleted, isEmpty);
    });

    testWidgets('the delete button itself still deletes (with Undo)', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      await pumpApp(
        tester,
        _Launcher((BuildContext c) async {
          final Student karim = f.students.students.firstWhere((Student s) => s.id == kStuKarim);
          await deleteStudentsWithUndo(c, <Student>[karim]);
        }),
        viewport: TestViewport.desktop,
        overrides: f.overrides,
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(BhorButton, bn.commonDelete));
      await tester.pumpAndSettle();
      expect(f.students.students.any((Student s) => s.id == kStuKarim), isFalse);
      expect(find.byKey(const ValueKey<String>('stu-delete-undo')), findsOneWidget);
    });

    testWidgets('a student who already left: no "mark as left" (plain confirm)', (WidgetTester tester) async {
      final SeededFakes f = seedFakes();
      final int i = f.students.students.indexWhere((Student s) => s.id == kStuSara);
      final Student s = f.students.students[i];
      f.students.students[i] = Student(
        id: s.id,
        name: s.name,
        admissionDate: s.admissionDate,
        status: StudentStatus.left,
        leftDate: const LocalDate(2026, 11, 15),
      );
      await pumpApp(
        tester,
        _Launcher((BuildContext c) async {
          await deleteStudentsWithUndo(c, <Student>[f.students.students[i]]);
        }),
        viewport: TestViewport.desktop,
        overrides: f.overrides,
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text(bn.stuDeleteMarkLeft), findsNothing);
      expect(find.text(bn.commonCancel), findsOneWidget);
    });
  });
}
