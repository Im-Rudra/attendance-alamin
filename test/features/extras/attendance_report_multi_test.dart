// Attendance report, several batches and several months (teacher's answer 4):
// the side-by-side month blocks with a Total block, the file names, picking
// batches grouped by centre, "Select all" per centre and "Whole year".

import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/core/format/app_format.dart';
import 'package:attendance_alamin/core/format/lang.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/data/backup/backup_files.dart';
import 'package:attendance_alamin/data/backup/backup_providers.dart';
import 'package:attendance_alamin/domain/models/attendance.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/enrollment.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/place.dart';
import 'package:attendance_alamin/domain/models/student.dart';
import 'package:attendance_alamin/features/extras/controllers/attendance_report.dart';
import 'package:attendance_alamin/features/extras/controllers/xlsx_writer.dart';
import 'package:attendance_alamin/features/extras/widgets/attendance_report_sheet.dart';
import 'package:attendance_alamin/l10n/generated/app_localizations.dart';

import '../../helpers/fixtures.dart';
import '../../helpers/pump_app.dart';

const YearMonth _nov = YearMonth(2026, 11);

AppLocalizations _l10n(Lang lang) => lookupAppLocalizations(Locale(lang.code));

AttendanceReportLabels _labels(Lang lang) => AttendanceReportLabels.fromL10n(_l10n(lang), AppFormat(lang));

AttendanceSession _session(String id, String date) => AttendanceSession(
      id: id,
      occ: id,
      batchId: kBatPhysA,
      date: LocalDate.parse(date),
      startMin: 1000,
      endMin: 1060,
    );

AttendanceRecord _rec(String session, String date, String student, AttendanceStatus s) => AttendanceRecord(
      id: '$session-$student',
      sessionId: session,
      batchId: kBatPhysA,
      studentId: student,
      date: LocalDate.parse(date),
      status: s,
    );

const Student _amin = Student(
  id: 's1',
  name: 'Amin',
  roll: '1',
  admissionDate: LocalDate(2026, 1, 1),
  status: StudentStatus.active,
);

final Enrollment _aminIn = Enrollment(
  id: 'e1',
  studentId: 's1',
  batchId: kBatPhysA,
  joinDate: const LocalDate(2026, 1, 1),
  startMonth: const YearMonth(2026, 1),
);

List<String> _texts(List<SheetCell> row) => <String>[for (final SheetCell c in row) c.csvText];

SheetData? _multi(List<YearMonth> months) => buildBatchAttendanceSheetMulti(
      labels: _labels(Lang.en),
      batch: kBatches.first,
      placeName: 'Centre',
      months: months,
      monthTextOf: AppFormat(Lang.en).monthYear,
      sessions: <AttendanceSession>[
        _session('o1', '2026-10-05'),
        _session('o2', '2026-10-12'),
        _session('n1', '2026-11-02'),
      ],
      records: <AttendanceRecord>[
        _rec('o1', '2026-10-05', 's1', AttendanceStatus.present),
        _rec('o2', '2026-10-12', 's1', AttendanceStatus.absent),
        _rec('n1', '2026-11-02', 's1', AttendanceStatus.present),
      ],
      students: const <Student>[_amin],
      enrollments: <Enrollment>[_aminIn],
    );

class _FakeFiles implements BackupFiles {
  final List<(String, Uint8List, bool)> calls = <(String, Uint8List, bool)>[];

  @override
  Future<bool> save(Uint8List bytes, {required String fileName}) async {
    calls.add((fileName, bytes, false));
    return true;
  }

  @override
  Future<void> share(Uint8List bytes, {required String fileName}) async {
    calls.add((fileName, bytes, true));
  }

  @override
  Future<Uint8List?> pick() async => null;
}

Future<void> _pumpMany(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
  for (int i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final Finder f = find.byKey(ValueKey<String>(key));
  await tester.ensureVisible(f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

/// Chemistry B moves to a second centre (so the list is grouped by centre).
SeededFakes _twoCentres() {
  final SeededFakes f = seedFakes();
  f.places.places.add(const Place(id: 'place-home', name: 'বাসার টিউশন', sortOrder: 1));
  final int k = f.store.batches.indexWhere((Batch b) => b.id == kBatChemB);
  final Batch b = f.store.batches[k];
  f.store.batches[k] = Batch(
    id: b.id,
    subjectId: b.subjectId,
    name: b.name,
    billingType: b.billingType,
    createdOn: b.createdOn,
    sortOrder: b.sortOrder,
    archivedOn: b.archivedOn,
    kind: b.kind,
    placeId: 'place-home',
  );
  return f;
}

String _countText(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey<String>('attrep-count'))).data!;

void main() {
  group('several months side by side', () {
    test('month row, dates, a block of totals per month and a Total block', () {
      final SheetData sheet = _multi(const <YearMonth>[YearMonth(2026, 10), _nov])!;
      expect(sheet.freezeRows, kReportHeaderRowsMulti);
      expect(sheet.freezeCols, kReportLeadCols);
      // Rows: place, batch, period, blank, month names, dates, weekdays, student, per-class total.
      expect(sheet.rows, hasLength(kReportHeaderRowsMulti + 2));
      expect(_texts(sheet.rows[2]).single, 'Month: October 2026 – November 2026');

      final List<String> months = _texts(sheet.rows[4]);
      expect(months[2], 'October 2026');
      // October: 2 dates + 5 totals; November: 1 date + 5 totals; then Total.
      expect(months[2 + 7], 'November 2026');
      expect(months[2 + 7 + 6], 'Total');
      expect(months, hasLength(2 + 7 + 6 + 5));

      final List<String> dates = _texts(sheet.rows[5]);
      expect(dates.sublist(0, 2), <String>['Roll', 'Name']);
      expect(dates, hasLength(months.length));

      expect(_texts(sheet.rows[7]), <String>[
        '1', 'Amin',
        'P', 'A', '1', '1', '0', '0', '50%', //
        'P', '1', '0', '0', '0', '100%',
        '2', '1', '0', '0', '67%',
      ]);
      // Present per class, under each date column.
      final List<String> last = _texts(sheet.rows[8]);
      expect(last[1], _labels(Lang.en).attendedRow);
      expect(last.sublist(2, 4), <String>['1', '0']);
      expect(last[9], '1');
    });

    test('a month without a class is left out; no class at all gives nothing', () {
      final SheetData sheet = _multi(const <YearMonth>[YearMonth(2026, 9), YearMonth(2026, 10), _nov])!;
      final List<String> months = _texts(sheet.rows[4]);
      expect(months.where((String m) => m.contains('September')), isEmpty);
      expect(_texts(sheet.rows[2]).single, 'Month: October 2026 – November 2026');
      expect(_multi(const <YearMonth>[YearMonth(2026, 8), YearMonth(2026, 9)]), isNull);
    });

    test('one month keeps the plain layout', () {
      final SheetData sheet = _multi(const <YearMonth>[YearMonth(2026, 10)])!;
      expect(sheet.freezeRows, kReportHeaderRows);
      expect(_texts(sheet.rows[2]).single, 'Month: October 2026');
    });

    test('the CSV stacks the multi-month sheets like any other', () {
      final SheetData a = _multi(const <YearMonth>[YearMonth(2026, 10), _nov])!;
      final String csv = buildAttendanceCsvText(<SheetData>[a, a]);
      expect(csv, contains('October 2026'));
      expect(csv, contains('Total'));
      expect(csv.split('\r\n').where((String l) => l.isEmpty).length, greaterThanOrEqualTo(2));
    });

    test('loading: one sheet per picked batch; the title names the picks', () async {
      final SeededFakes f = seedFakes();
      final AttendanceReport report = await loadAttendanceReportFor(
        months: const <YearMonth>[YearMonth(2026, 10), _nov],
        monthTextOf: AppFormat(Lang.en).monthYear,
        labels: _labels(Lang.en),
        batches: f.batches,
        students: f.students,
        enrollments: f.enrollments,
        attendance: f.attendance,
        places: const <Place>[Place(id: kDefaultPlaceId, name: 'Centre', sortOrder: 0)],
        batchIds: const <String>{kBatPhysA, kBatChemB},
      );
      // Chemistry B has no roll call: only Physics A has a sheet.
      expect(report.sheets, hasLength(1));
      expect(report.title, isNotEmpty);
      expect(report.title, endsWith('+1'));
      expect(_texts(report.sheets.single.rows[4]).where((String t) => t == 'November 2026'), hasLength(1));
    });
  });

  group('file names', () {
    test('one month, a range and a whole year', () {
      expect(attendanceReportFileNameFor(name: 'Phy', months: const <YearMonth>[_nov], ext: 'xlsx'),
          'attendance-Phy-2026-11.xlsx');
      expect(
        attendanceReportFileNameFor(
          name: 'Phy',
          months: const <YearMonth>[YearMonth(2026, 9), YearMonth(2026, 10), _nov],
          ext: 'csv',
        ),
        'attendance-Phy-2026-09_2026-11.csv',
      );
      final List<YearMonth> year = <YearMonth>[for (int m = 1; m <= 12; m++) YearMonth(2026, m)];
      expect(attendanceReportFileNameFor(name: '', months: year, ext: 'xlsx'), 'attendance-all-2026.xlsx');
      expect(isWholeYear(year), isTrue);
      expect(isWholeYear(year.sublist(0, 11)), isFalse);
      expect(isWholeYear(<YearMonth>[...year.sublist(1), const YearMonth(2027, 1)]), isFalse);
    });
  });

  group('panel', () {
    testWidgets('every batch starts picked; "Select all" per centre clears and picks again', (WidgetTester tester) async {
      await pumpApp(
        tester,
        const BhorScaffold(body: AttendanceReportSheet(initialMonth: _nov)),
        viewport: TestViewport.desktop,
        overrides: seedFakes().overrides,
      );
      await tester.pumpAndSettle();
      expect(_countText(tester), _l10n(Lang.bn).extraAttRepSelected('২', '২'));
      expect(find.byKey(const ValueKey<String>('attrep-none')), findsNothing);

      await _tapKey(tester, 'attrep-group-all');
      expect(_countText(tester), _l10n(Lang.bn).extraAttRepSelected('০', '২'));
      expect(find.byKey(const ValueKey<String>('attrep-none')), findsOneWidget);
      expect(tester.widget<BhorButton>(find.byKey(const ValueKey<String>('attrep-save'))).onPressed, isNull);

      await _tapKey(tester, 'attrep-batch-$kBatChemB');
      expect(_countText(tester), _l10n(Lang.bn).extraAttRepSelected('১', '২'));
      expect(tester.widget<BhorButton>(find.byKey(const ValueKey<String>('attrep-save'))).onPressed, isNotNull);

      await _tapKey(tester, 'attrep-group-all');
      expect(_countText(tester), _l10n(Lang.bn).extraAttRepSelected('২', '২'));
    });

    testWidgets('two centres: grouped, with select all per centre', (WidgetTester tester) async {
      await pumpApp(
        tester,
        const BhorScaffold(body: AttendanceReportSheet(initialMonth: _nov)),
        viewport: TestViewport.desktop,
        overrides: _twoCentres().overrides,
      );
      await tester.pumpAndSettle();
      expect(find.text('বাসার টিউশন'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('attrep-group-$kDefaultPlaceId')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('attrep-group-place-home')), findsOneWidget);

      await _tapKey(tester, 'attrep-group-place-home');
      expect(_countText(tester), _l10n(Lang.bn).extraAttRepSelected('১', '২'));
      expect(
        tester.widget<BhorCheckbox>(find.byKey(const ValueKey<String>('attrep-batch-$kBatChemB'))).value,
        isFalse,
      );
      expect(
        tester.widget<BhorCheckbox>(find.byKey(const ValueKey<String>('attrep-batch-$kBatPhysA'))).value,
        isTrue,
      );
    });

    testWidgets('Whole year picks January to December and names the file for the year', (WidgetTester tester) async {
      final _FakeFiles files = _FakeFiles();
      await pumpApp(
        tester,
        const BhorScaffold(body: AttendanceReportSheet(initialMonth: _nov, initialBatchId: kBatPhysA)),
        viewport: TestViewport.desktop,
        overrides: <Override>[...seedFakes().overrides, backupFilesProvider.overrideWithValue(files)],
      );
      await tester.pumpAndSettle();
      expect(tester.widget<BhorChip>(find.byKey(const ValueKey<String>('attrep-year'))).selected, isFalse);
      await _tapKey(tester, 'attrep-year');
      expect(tester.widget<BhorChip>(find.byKey(const ValueKey<String>('attrep-year'))).selected, isTrue);
      expect(tester.widget<BhorSelect<YearMonth>>(find.byKey(const ValueKey<String>('attrep-from'))).value,
          const YearMonth(2026, 1));
      expect(tester.widget<BhorSelect<YearMonth>>(find.byKey(const ValueKey<String>('attrep-to'))).value,
          const YearMonth(2026, 12));

      tester.widget<BhorButton>(find.byKey(const ValueKey<String>('attrep-save'))).onPressed!();
      await tester.pump();
      await _pumpMany(tester);
      expect(files.calls, hasLength(1));
      expect(files.calls.single.$1, 'attendance-ফিজিক্স-এ-2026.xlsx');
    });

    testWidgets('moving From past To drags To along', (WidgetTester tester) async {
      await pumpApp(
        tester,
        const BhorScaffold(body: AttendanceReportSheet(initialMonth: _nov)),
        viewport: TestViewport.desktop,
        overrides: seedFakes().overrides,
      );
      await tester.pumpAndSettle();
      final BhorSelect<YearMonth> from =
          tester.widget<BhorSelect<YearMonth>>(find.byKey(const ValueKey<String>('attrep-from')));
      from.onChanged!(const YearMonth(2026, 12));
      await tester.pumpAndSettle();
      expect(tester.widget<BhorSelect<YearMonth>>(find.byKey(const ValueKey<String>('attrep-to'))).value,
          const YearMonth(2026, 12));
    });
  });
}
