// Attendance report (feedback v1.1 item 13): the matrix (enrolment gaps,
// cancelled classes, extra classes), totals, the .xlsx bytes parsed back, the
// CSV (Bangla, BOM, stacked batches) and the panel handing a file to
// BackupFiles.

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/core/format/app_format.dart';
import 'package:attendance_alamin/core/format/lang.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/data/backup/backup_files.dart';
import 'package:attendance_alamin/data/backup/backup_providers.dart';
import 'package:attendance_alamin/domain/models/attendance.dart';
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
const Place _place = Place(id: kDefaultPlaceId, name: 'আলামিন কোচিং', sortOrder: 0);

AttendanceReportLabels _labels(Lang lang) {
  final AppLocalizations l10n = lookupAppLocalizations(Locale(lang.code));
  return AttendanceReportLabels.fromL10n(l10n, AppFormat(lang));
}

Future<AttendanceReport> _load(SeededFakes f, {Lang lang = Lang.en, String? batchId, String? placeId}) =>
    loadAttendanceReport(
      month: _nov,
      monthText: AppFormat(lang).monthYear(_nov),
      labels: _labels(lang),
      batches: f.batches,
      students: f.students,
      enrollments: f.enrollments,
      attendance: f.attendance,
      places: const <Place>[_place],
      batchId: batchId,
      placeId: placeId,
    );

List<String> _texts(List<SheetCell> row) => <String>[for (final SheetCell c in row) c.csvText];

List<SheetCell> _rowOf(SheetData sheet, String name) =>
    sheet.rows.firstWhere((List<SheetCell> r) => r.length > 1 && r[1].text == name);

AttendanceSession _session(String id, String date, {int start = 1000, String? occ}) => AttendanceSession(
      id: id,
      occ: occ ?? id,
      batchId: kBatPhysA,
      date: LocalDate.parse(date),
      startMin: start,
      endMin: start + 60,
    );

AttendanceRecord _rec(String session, String date, String student, AttendanceStatus s) => AttendanceRecord(
      id: '$session-$student',
      sessionId: session,
      batchId: kBatPhysA,
      studentId: student,
      date: LocalDate.parse(date),
      status: s,
    );

Student _stu(String id, String name, String roll) => Student(
      id: id,
      name: name,
      roll: roll,
      admissionDate: const LocalDate(2026, 1, 1),
      status: StudentStatus.active,
    );

Enrollment _enr(String id, String student, String join, {String? end}) {
  final LocalDate j = LocalDate.parse(join);
  return Enrollment(
    id: id,
    studentId: student,
    batchId: kBatPhysA,
    joinDate: j,
    startMonth: YearMonth(j.year, j.month),
    endDate: end == null ? null : LocalDate.parse(end),
  );
}

SheetData? _build({
  required List<AttendanceSession> sessions,
  required List<AttendanceRecord> records,
  required List<Student> students,
  required List<Enrollment> enrollments,
}) =>
    buildBatchAttendanceSheet(
      labels: _labels(Lang.en),
      batch: kBatches.first,
      placeName: 'Centre',
      month: _nov,
      monthText: 'November 2026',
      sessions: sessions,
      records: records,
      students: students,
      enrollments: enrollments,
    );

/// Reads the cells of an .xlsx sheet back: `A1` -> text or number as text.
Map<String, String> _cellsOfSheet(String xml) {
  final Map<String, String> out = <String, String>{};
  final RegExp cell = RegExp(r'<c r="([A-Z]+[0-9]+)"[^>]*?(?:/>|>(.*?)</c>)', dotAll: true);
  for (final RegExpMatch m in cell.allMatches(xml)) {
    final String? inner = m.group(2);
    if (inner == null) continue;
    final RegExpMatch? t = RegExp(r'<t[^>]*>(.*?)</t>', dotAll: true).firstMatch(inner);
    final RegExpMatch? v = RegExp(r'<v>(.*?)</v>').firstMatch(inner);
    final String raw = t?.group(1) ?? v?.group(1) ?? '';
    out[m.group(1)!] = raw
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&amp;', '&');
  }
  return out;
}

String _part(Archive zip, String path) {
  final ArchiveFile? f = zip.findFile(path);
  expect(f, isNotNull, reason: path);
  return utf8.decode(f!.readBytes()!);
}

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

void main() {
  group('matrix from the seed', () {
    test('title rows, header, frozen area and one sheet for the batch with classes', () async {
      final AttendanceReport report = await _load(seedFakes());
      // Chemistry B has no roll call in November: no sheet for it.
      expect(report.sheets, hasLength(1));
      final SheetData sheet = report.sheets.single;
      expect(sheet.name, 'ফিজিক্স এ');
      expect(sheet.freezeRows, kReportHeaderRows);
      expect(sheet.freezeCols, kReportLeadCols);
      expect(sheet.rows[0].single.text, 'Place: আলামিন কোচিং');
      expect(sheet.rows[1].single.text, 'Batch: ফিজিক্স এ');
      expect(sheet.rows[2].single.text, 'Month: November 2026');
      expect(sheet.rows[3], isEmpty);
      expect(_texts(sheet.rows[4]), <String>[
        'Roll',
        'Name',
        '7 Nov',
        '9 Nov',
        '11 Nov',
        '14 Nov',
        '16 Nov',
        '18 Nov',
        'Present',
        'Absent',
        'Late',
        'Leave',
        'Attended %',
      ]);
      // Class days: Sat, Mon, Wed, Sat, Mon, Wed.
      expect(_texts(sheet.rows[5]).sublist(2, 8), <String>['Sat', 'Mon', 'Wed', 'Sat', 'Mon', 'Wed']);
    });

    test('cells, totals and percent per student; Nila has blanks before she joined', () async {
      final SheetData sheet = (await _load(seedFakes())).sheets.single;
      expect(_texts(_rowOf(sheet, 'রহিম উদ্দিন')), <String>[
        '1', 'রহিম উদ্দিন', 'P', 'P', 'P', 'A', 'A', 'A', '3', '3', '0', '0', '50%',
      ]);
      expect(_texts(_rowOf(sheet, 'সারা আক্তার')), <String>[
        '3', 'সারা আক্তার', 'P', 'P', 'L', 'P', 'E', 'P', '4', '0', '1', '1', '100%',
      ]);
      final List<SheetCell> nila = _rowOf(sheet, 'নীলা বেগম');
      expect(_texts(nila), <String>[
        '4', 'নীলা বেগম', '', '', 'P', 'A', 'P', 'P', '3', '1', '0', '0', '75%',
      ]);
      expect(nila[2].isEmpty, isTrue, reason: 'not enrolled yet: blank, not a dash');
      // Roll order, and Karim (Chemistry only) is not here.
      final List<String> names = <String>[
        for (final List<SheetCell> r in sheet.rows.skip(kReportHeaderRows).take(3)) r[1].text,
      ];
      expect(names, <String>['রহিম উদ্দিন', 'সারা আক্তার', 'নীলা বেগম']);
      expect(sheet.rows.any((List<SheetCell> r) => r.length > 1 && r[1].text == 'করিম হোসেন'), isFalse);
    });

    test('last row counts students present or late in each class', () async {
      final SheetData sheet = (await _load(seedFakes())).sheets.single;
      final List<SheetCell> last = sheet.rows.last;
      expect(last[1].text, 'Present (incl. late)');
      expect(_texts(last).sublist(2), <String>['2', '2', '3', '1', '1', '2']);
    });

    test('Bangla headers and Bangla digits in the bn report', () async {
      final SheetData sheet = (await _load(seedFakes(), lang: Lang.bn)).sheets.single;
      expect(sheet.rows[0].single.text, 'জায়গা: আলামিন কোচিং');
      expect(_texts(sheet.rows[4]).sublist(0, 3), <String>['রোল', 'নাম', '৭ নভে']);
      expect(sheet.rows[4][8].text, 'উপস্থিত');
    });

    test('one batch by id and one place by id; unknown place gives nothing', () async {
      final SeededFakes f = seedFakes();
      expect((await _load(f, batchId: kBatPhysA)).sheets, hasLength(1));
      expect((await _load(f, batchId: kBatPhysA)).title, 'ফিজিক্স এ');
      expect((await _load(f, batchId: kBatChemB)).sheets, isEmpty);
      final AttendanceReport inPlace = await _load(f, placeId: kDefaultPlaceId);
      expect(inPlace.sheets, hasLength(1));
      expect(inPlace.title, 'আলামিন কোচিং');
      expect((await _load(f, placeId: 'nowhere')).sheets, isEmpty);
    });
  });

  group('matrix rules', () {
    final List<Student> students = <Student>[_stu('s1', 'Amin', '1'), _stu('s2', 'Bina', '2')];

    test('a cancelled class (no roll call) is not a column; an extra class is', () {
      final List<AttendanceSession> sessions = <AttendanceSession>[
        _session('c1', '2026-11-07'),
        // 2026-11-09 was cancelled: no session at all.
        _session('c3', '2026-11-14'),
        // An extra class on a day with no regular class, between the two.
        _session('x1', '2026-11-12', start: 1100, occ: 'extra:x1'),
        // Another month: never a column.
        _session('o1', '2026-10-31'),
      ];
      final SheetData sheet = _build(
        sessions: sessions,
        records: <AttendanceRecord>[
          _rec('c1', '2026-11-07', 's1', AttendanceStatus.present),
          _rec('x1', '2026-11-12', 's1', AttendanceStatus.late),
          _rec('c3', '2026-11-14', 's1', AttendanceStatus.absent),
          _rec('o1', '2026-10-31', 's1', AttendanceStatus.present),
        ],
        students: students,
        enrollments: <Enrollment>[_enr('e1', 's1', '2026-01-01')],
      )!;
      expect(_texts(sheet.rows[4]).sublist(2, 5), <String>['7 Nov', '12 Nov', '14 Nov']);
      expect(_texts(_rowOf(sheet, 'Amin')).sublist(2, 5), <String>['P', 'L', 'A']);
    });

    test('a month without any class gives no sheet', () {
      expect(
        _build(
          sessions: <AttendanceSession>[_session('o1', '2026-10-31')],
          records: const <AttendanceRecord>[],
          students: students,
          enrollments: <Enrollment>[_enr('e1', 's1', '2026-01-01')],
        ),
        isNull,
      );
    });

    test('enrolment gaps: blank when not enrolled that day, dash when enrolled but unmarked', () {
      final SheetData sheet = _build(
        sessions: <AttendanceSession>[
          _session('a', '2026-11-03'),
          _session('b', '2026-11-10'),
          _session('c', '2026-11-17'),
        ],
        records: <AttendanceRecord>[
          _rec('a', '2026-11-03', 's1', AttendanceStatus.present),
          _rec('c', '2026-11-17', 's1', AttendanceStatus.present),
        ],
        students: <Student>[...students, _stu('s3', 'Chitra', '3'), _stu('s4', 'Dipu', '4')],
        enrollments: <Enrollment>[
          // Amin: enrolled all month, not marked on the 10th.
          _enr('e1', 's1', '2026-01-01'),
          // Bina: joins on the 10th, so blank on the 3rd.
          _enr('e2', 's2', '2026-11-10'),
          // Chitra: left on the 9th, no marks: listed (enrolled on the 3rd),
          // dash on the 3rd, blank after.
          _enr('e3', 's3', '2026-01-01', end: '2026-11-09'),
          // Dipu: left in October: not listed at all.
          _enr('e4', 's4', '2026-01-01', end: '2026-10-31'),
        ],
      )!;
      expect(_texts(_rowOf(sheet, 'Amin')).sublist(2, 5), <String>['P', '–', 'P']);
      expect(_texts(_rowOf(sheet, 'Bina')).sublist(2, 5), <String>['', '–', '–']);
      expect(_texts(_rowOf(sheet, 'Chitra')).sublist(2, 5), <String>['–', '', '']);
      expect(sheet.rows.any((List<SheetCell> r) => r.length > 1 && r[1].text == 'Dipu'), isFalse);
      // No marks at all: no percentage.
      expect(_rowOf(sheet, 'Chitra').last.text, '–');
    });

    test('a mark outside the enrolment still shows and lists the student', () {
      final SheetData sheet = _build(
        sessions: <AttendanceSession>[_session('a', '2026-11-03')],
        records: <AttendanceRecord>[_rec('a', '2026-11-03', 's2', AttendanceStatus.leave)],
        students: students,
        enrollments: const <Enrollment>[],
      )!;
      expect(_texts(_rowOf(sheet, 'Bina')).sublist(2, 3), <String>['E']);
    });

    test('leave does not count against the percentage', () {
      final SheetData sheet = _build(
        sessions: <AttendanceSession>[
          _session('a', '2026-11-03'),
          _session('b', '2026-11-10'),
          _session('c', '2026-11-17'),
        ],
        records: <AttendanceRecord>[
          _rec('a', '2026-11-03', 's1', AttendanceStatus.present),
          _rec('b', '2026-11-10', 's1', AttendanceStatus.leave),
          _rec('c', '2026-11-17', 's1', AttendanceStatus.absent),
        ],
        students: students,
        enrollments: <Enrollment>[_enr('e1', 's1', '2026-01-01')],
      )!;
      expect(_rowOf(sheet, 'Amin').last.number, 50);
    });
  });

  group('names', () {
    test('file name keeps Bangla, drops path characters, falls back to all', () {
      expect(
        attendanceReportFileName(name: 'ফিজিক্স এ', month: _nov, ext: 'xlsx'),
        'attendance-ফিজিক্স-এ-2026-11.xlsx',
      );
      expect(
        attendanceReportFileName(name: 'a/b:c*"d', month: const YearMonth(2027, 1), ext: 'csv'),
        'attendance-a-b-c-d-2027-01.csv',
      );
      expect(attendanceReportFileName(name: '', month: _nov, ext: 'xlsx'), 'attendance-all-2026-11.xlsx');
      expect(attendanceReportFileName(name: ' / ', month: _nov, ext: 'xlsx'), 'attendance-all-2026-11.xlsx');
    });

    test('sheet names are valid and unique', () {
      final Set<String> used = <String>{};
      expect(safeSheetName('Physics A', used), 'Physics A');
      expect(safeSheetName('physics a', used), 'physics a (2)');
      expect(safeSheetName('A/B:C[1]?', used), 'A B C 1');
      expect(safeSheetName('', used), 'Sheet');
      expect(safeSheetName('x' * 50, used).length, 31);
      expect(safeSheetName('x' * 50, used).length, lessThanOrEqualTo(31));
    });

    test('column letters', () {
      expect(xlsxColumn(0), 'A');
      expect(xlsxColumn(25), 'Z');
      expect(xlsxColumn(26), 'AA');
      expect(xlsxColumn(27), 'AB');
      expect(xlsxColumn(701), 'ZZ');
      expect(xlsxColumn(702), 'AAA');
    });
  });

  group('xlsx bytes', () {
    test('zip with the workbook parts, one worksheet per batch, parsed back', () async {
      final SheetData one = (await _load(seedFakes(), lang: Lang.bn)).sheets.single;
      final SheetData two = SheetData(name: 'Second', rows: <List<SheetCell>>[
        <SheetCell>[const SheetCell('a & b <c>')],
      ]);
      final Uint8List bytes = buildAttendanceXlsx(<SheetData>[one, two]);
      expect(bytes.sublist(0, 2), <int>[0x50, 0x4B], reason: 'zip magic PK');

      final Archive zip = ZipDecoder().decodeBytes(bytes);
      for (final String p in <String>[
        '[Content_Types].xml',
        '_rels/.rels',
        'xl/workbook.xml',
        'xl/_rels/workbook.xml.rels',
        'xl/styles.xml',
        'xl/worksheets/sheet1.xml',
        'xl/worksheets/sheet2.xml',
      ]) {
        expect(zip.findFile(p), isNotNull, reason: p);
      }
      expect(zip.findFile('xl/worksheets/sheet3.xml'), isNull);

      final String book = _part(zip, 'xl/workbook.xml');
      expect(book, contains('name="ফিজিক্স এ"'));
      expect(book, contains('name="Second"'));

      final String xml = _part(zip, 'xl/worksheets/sheet1.xml');
      // Frozen: 2 columns and the 6 header rows.
      expect(xml, contains('<pane xSplit="2" ySplit="6" topLeftCell="C7" activePane="bottomRight" state="frozen"/>'));

      final Map<String, String> cells = _cellsOfSheet(xml);
      // Every non-empty cell round-trips: text as text, numbers as numbers.
      for (int r = 0; r < one.rows.length; r++) {
        for (int c = 0; c < one.rows[r].length; c++) {
          final SheetCell cell = one.rows[r][c];
          if (cell.isEmpty) continue;
          final String ref = '${xlsxColumn(c)}${r + 1}';
          expect(cells[ref], cell.number?.toString() ?? cell.text, reason: ref);
        }
      }
      expect(cells['A2'], 'ব্যাচ: ফিজিক্স এ');
      expect(cells['B7'], 'রহিম উদ্দিন');
      expect(cells['C7'], 'P');
      expect(cells['M7'], '50');
      expect(xml, contains('t="inlineStr"'));

      final String secondXml = _part(zip, 'xl/worksheets/sheet2.xml');
      expect(_cellsOfSheet(secondXml)['A1'], 'a & b <c>');
      expect(secondXml, contains('a &amp; b &lt;c&gt;'));
    });

    test('an empty list still gives a valid one-sheet file', () {
      final Archive zip = ZipDecoder().decodeBytes(writeXlsx(const <SheetData>[]));
      expect(zip.findFile('xl/worksheets/sheet1.xml'), isNotNull);
      expect(_part(zip, 'xl/workbook.xml'), contains('<sheet name="Sheet"'));
    });

    test('control characters are dropped from text', () {
      final Archive zip = ZipDecoder().decodeBytes(writeXlsx(<SheetData>[
        SheetData(name: 'S', rows: <List<SheetCell>>[
          <SheetCell>[const SheetCell('a\u0001b\u0008c')],
        ]),
      ]));
      expect(_cellsOfSheet(_part(zip, 'xl/worksheets/sheet1.xml'))['A1'], 'abc');
    });
  });

  group('csv', () {
    test('BOM, Bangla intact, stacked batches with a blank row between', () async {
      final SheetData one = (await _load(seedFakes(), lang: Lang.bn)).sheets.single;
      final SheetData two = SheetData(name: 'দ্বিতীয়', rows: <List<SheetCell>>[
        <SheetCell>[const SheetCell('ব্যাচ: দ্বিতীয়, বি')],
        <SheetCell>[const SheetCell('x')],
      ]);
      final Uint8List bytes = attendanceCsvBytes(<SheetData>[one, two]);
      expect(bytes.sublist(0, 3), <int>[0xEF, 0xBB, 0xBF]);
      final String text = utf8.decode(bytes.sublist(3));
      expect(text, contains('রহিম উদ্দিন'));
      final List<String> lines = text.split('\r\n');
      expect(lines[0], 'জায়গা: আলামিন কোচিং');
      expect(lines[3], '', reason: 'blank row under the title rows');
      expect(lines[4], startsWith('রোল,নাম,৭ নভে,'));
      final List<String> rahim = lines.firstWhere((String l) => l.contains('রহিম উদ্দিন')).split(',');
      expect(rahim, <String>['1', 'রহিম উদ্দিন', 'P', 'P', 'P', 'A', 'A', 'A', '3', '3', '0', '0', '50%']);
      // Second batch starts after one blank line; a comma in a cell is quoted.
      final int at = lines.indexOf('"ব্যাচ: দ্বিতীয়, বি"');
      expect(at, greaterThan(0));
      expect(lines[at - 1], '');
      expect(lines[at - 2], isNotEmpty, reason: 'only one blank row between batches');
      expect(lines.last, '', reason: 'ends with CRLF');
    });

    test('empty list gives an empty text', () {
      expect(buildAttendanceCsvText(const <SheetData>[]), '');
    });
  });

  group('panel', () {
    testScreenMatrix(
      'report panel: month, batch, format and both buttons; one place hides the place select',
      () => const BhorScaffold(body: AttendanceReportSheet(initialMonth: _nov)),
      overrides: () => seedFakes().overrides,
      verify: (WidgetTester tester) async {
        expect(find.byKey(const ValueKey<String>('attrep-month')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('attrep-batch')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('attrep-format')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('attrep-save')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('attrep-share')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('attrep-place')), findsNothing);
      },
    );

    testWidgets('save hands an .xlsx named for the batch and month to BackupFiles', (WidgetTester tester) async {
      final _FakeFiles files = _FakeFiles();
      await pumpApp(
        tester,
        const BhorScaffold(body: AttendanceReportSheet(initialMonth: _nov, initialBatchId: kBatPhysA)),
        overrides: <Override>[...seedFakes().overrides, backupFilesProvider.overrideWithValue(files)],
      );
      final BhorButton save = tester.widget(find.byKey(const ValueKey<String>('attrep-save')));
      save.onPressed!();
      await tester.pump();
      await _pumpMany(tester);
      expect(files.calls, hasLength(1));
      expect(files.calls.first.$1, 'attendance-ফিজিক্স-এ-2026-11.xlsx');
      expect(files.calls.first.$2.sublist(0, 2), <int>[0x50, 0x4B]);
      expect(files.calls.first.$3, isFalse);
      final Archive zip = ZipDecoder().decodeBytes(files.calls.first.$2);
      expect(_part(zip, 'xl/worksheets/sheet1.xml'), contains('রহিম উদ্দিন'));
    });

    testWidgets('a month with no class shows a message and writes nothing', (WidgetTester tester) async {
      final _FakeFiles files = _FakeFiles();
      await pumpApp(
        tester,
        const BhorScaffold(body: AttendanceReportSheet(initialMonth: YearMonth(2026, 3))),
        overrides: <Override>[...seedFakes().overrides, backupFilesProvider.overrideWithValue(files)],
      );
      final BhorButton share = tester.widget(find.byKey(const ValueKey<String>('attrep-share')));
      share.onPressed!();
      await tester.pump();
      await _pumpMany(tester);
      expect(files.calls, isEmpty);
      expect(find.text(lookupAppLocalizations(const Locale('bn')).extraAttRepEmpty), findsOneWidget);
    });
  });
}
