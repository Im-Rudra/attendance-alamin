// The attendance report (feedback v1.1 item 13): one month of one batch (or
// private tuition) as a matrix - students down, class dates across, P / A / L /
// E in the cells, totals and a percentage on the right and a "present per
// class" row at the bottom. Built as plain data ([SheetData]) and written as
// .xlsx (one sheet per batch) or as one CSV (batches stacked, a blank row
// between). Everything here is pure; [loadAttendanceReport] reads the
// repositories once.
//
// Columns are the held classes (attendance sessions) of the month: a class
// that was cancelled has no session and so no column; an extra class that was
// taken has one. A cell is blank when the student was not enrolled that day
// and has no mark, an en dash when enrolled but not marked.

import 'dart:typed_data';

import 'package:attendance_alamin/core/format/app_format.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/data/repositories/attendance_repository.dart';
import 'package:attendance_alamin/data/repositories/batches_repository.dart';
import 'package:attendance_alamin/data/repositories/enrollments_repository.dart';
import 'package:attendance_alamin/data/repositories/students_repository.dart';
import 'package:attendance_alamin/domain/attendance_stats/attendance_stats.dart';
import 'package:attendance_alamin/domain/models/attendance.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/enrollment.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/place.dart';
import 'package:attendance_alamin/domain/models/student.dart';
import 'package:attendance_alamin/features/extras/controllers/csv_builder.dart';
import 'package:attendance_alamin/features/extras/controllers/xlsx_writer.dart';
import 'package:attendance_alamin/l10n/generated/app_localizations.dart';

/// The words and date styles of a report (so the builders stay pure).
class AttendanceReportLabels {
  const AttendanceReportLabels({
    required this.roll,
    required this.name,
    required this.present,
    required this.absent,
    required this.late,
    required this.leave,
    required this.percent,
    required this.attendedRow,
    required this.place,
    required this.batch,
    required this.month,
    required this.dateOf,
    required this.weekdayOf,
  });

  factory AttendanceReportLabels.fromL10n(AppLocalizations l10n, AppFormat fmt) =>
      AttendanceReportLabels(
        roll: l10n.extraColRoll,
        name: l10n.extraColName,
        present: l10n.extraAttPresent,
        absent: l10n.extraAttAbsent,
        late: l10n.extraAttLate,
        leave: l10n.extraAttLeave,
        percent: l10n.extraAttRepPercent,
        attendedRow: l10n.extraAttRepAttendedRow,
        place: l10n.extraColPlace,
        batch: l10n.extraColBatch,
        month: l10n.extraAttRepMonth,
        dateOf: fmt.dateShort,
        weekdayOf: (LocalDate d) => fmt.weekdayShort(d.isoWeekday),
      );

  final String roll;
  final String name;
  final String present;
  final String absent;
  final String late;
  final String leave;

  /// Heading of the "% attended" column.
  final String percent;

  /// Label of the last row ("present or late, per class").
  final String attendedRow;
  final String place;
  final String batch;
  final String month;

  /// `7 Nov` / `৭ নভে`.
  final String Function(LocalDate) dateOf;

  /// `Sat` / `শনি`.
  final String Function(LocalDate) weekdayOf;
}

/// Rows before the student rows: place, batch, month, blank, dates, weekdays.
const int kReportHeaderRows = 6;

/// Columns before the first class: roll, name.
const int kReportLeadCols = 2;

const String _dash = '–';

String _letter(AttendanceStatus s) => s.code;

SheetStyle _styleOf(AttendanceStatus s) => switch (s) {
      AttendanceStatus.present => SheetStyle.present,
      AttendanceStatus.absent => SheetStyle.absent,
      AttendanceStatus.late => SheetStyle.late,
      AttendanceStatus.leave => SheetStyle.leave,
    };

int _byRollThenName(Student a, Student b) {
  final int? ra = int.tryParse(AppFormat.toAsciiDigits(a.roll ?? ''));
  final int? rb = int.tryParse(AppFormat.toAsciiDigits(b.roll ?? ''));
  if (ra != null && rb != null && ra != rb) return ra.compareTo(rb);
  if (ra != null && rb == null) return -1;
  if (ra == null && rb != null) return 1;
  return a.name.compareTo(b.name);
}

/// The sheet of one batch for [month], or null when it held no class that
/// month (nothing to show).
SheetData? buildBatchAttendanceSheet({
  required AttendanceReportLabels labels,
  required Batch batch,
  required String placeName,
  required YearMonth month,
  required String monthText,
  required List<AttendanceSession> sessions,
  required List<AttendanceRecord> records,
  required List<Student> students,
  required List<Enrollment> enrollments,
}) {
  final List<AttendanceSession> classes = <AttendanceSession>[
    for (final AttendanceSession s in sessions)
      if (s.batchId == batch.id && s.date.yearMonth == month) s,
  ]..sort((a, b) {
      int c = a.date.compareTo(b.date);
      if (c != 0) return c;
      c = a.startMin.compareTo(b.startMin);
      return c != 0 ? c : a.occ.compareTo(b.occ);
    });
  if (classes.isEmpty) return null;

  final Map<String, int> columnOf = <String, int>{
    for (int i = 0; i < classes.length; i++) classes[i].id: i,
  };
  // studentId -> column -> status
  final Map<String, Map<int, AttendanceStatus>> marks = <String, Map<int, AttendanceStatus>>{};
  for (final AttendanceRecord r in records) {
    if (r.batchId != batch.id) continue;
    final int? col = columnOf[r.sessionId];
    if (col == null) continue;
    (marks[r.studentId] ??= <int, AttendanceStatus>{})[col] = r.status;
  }
  final Map<String, List<Enrollment>> enrolledIn = <String, List<Enrollment>>{};
  for (final Enrollment e in enrollments) {
    if (e.batchId == batch.id) (enrolledIn[e.studentId] ??= <Enrollment>[]).add(e);
  }
  final LocalDate first = month.firstDay;
  final LocalDate last = month.lastDay;
  bool inMonth(Enrollment e) {
    if (e.joinDate.isAfter(last)) return false;
    final LocalDate? end = e.endDate;
    return end == null || !end.isBefore(first);
  }

  final List<Student> listed = <Student>[
    for (final Student s in students)
      if (marks.containsKey(s.id) || (enrolledIn[s.id] ?? const <Enrollment>[]).any(inMonth)) s,
  ]..sort(_byRollThenName);

  final List<List<SheetCell>> rows = <List<SheetCell>>[
    <SheetCell>[SheetCell('${labels.place}: $placeName', style: SheetStyle.title)],
    <SheetCell>[SheetCell('${labels.batch}: ${batch.name}', style: SheetStyle.title)],
    <SheetCell>[SheetCell('${labels.month}: $monthText', style: SheetStyle.title)],
    <SheetCell>[],
    <SheetCell>[
      SheetCell(labels.roll, style: SheetStyle.header),
      SheetCell(labels.name, style: SheetStyle.header),
      for (final AttendanceSession c in classes) SheetCell(labels.dateOf(c.date), style: SheetStyle.header),
      SheetCell(labels.present, style: SheetStyle.header),
      SheetCell(labels.absent, style: SheetStyle.header),
      SheetCell(labels.late, style: SheetStyle.header),
      SheetCell(labels.leave, style: SheetStyle.header),
      SheetCell(labels.percent, style: SheetStyle.header),
    ],
    <SheetCell>[
      const SheetCell('', style: SheetStyle.header),
      const SheetCell('', style: SheetStyle.header),
      for (final AttendanceSession c in classes) SheetCell(labels.weekdayOf(c.date), style: SheetStyle.header),
      for (int i = 0; i < 5; i++) const SheetCell('', style: SheetStyle.header),
    ],
  ];

  final List<int> attendedPerClass = List<int>.filled(classes.length, 0);
  for (final Student s in listed) {
    final Map<int, AttendanceStatus> mine = marks[s.id] ?? const <int, AttendanceStatus>{};
    final List<Enrollment> spans = enrolledIn[s.id] ?? const <Enrollment>[];
    AttendanceTally tally = const AttendanceTally();
    final List<SheetCell> cells = <SheetCell>[
      SheetCell(s.roll ?? '', style: SheetStyle.center),
      SheetCell(s.name),
    ];
    for (int c = 0; c < classes.length; c++) {
      final AttendanceStatus? st = mine[c];
      if (st != null) {
        tally = tally.add(st);
        if (st.attended) attendedPerClass[c]++;
        cells.add(SheetCell(_letter(st), style: _styleOf(st)));
      } else if (spans.any((Enrollment e) => e.coversDate(classes[c].date))) {
        cells.add(const SheetCell(_dash, style: SheetStyle.center));
      } else {
        cells.add(const SheetCell.blank());
      }
    }
    final int? pct = tally.percent;
    cells
      ..add(SheetCell.number(tally.present))
      ..add(SheetCell.number(tally.absent))
      ..add(SheetCell.number(tally.late))
      ..add(SheetCell.number(tally.leave))
      ..add(pct == null
          ? const SheetCell(_dash, style: SheetStyle.center)
          : SheetCell.number(pct, style: SheetStyle.percent));
    rows.add(cells);
  }

  rows.add(<SheetCell>[
    const SheetCell.blank(),
    SheetCell(labels.attendedRow, style: SheetStyle.total),
    for (final int n in attendedPerClass) SheetCell.number(n, style: SheetStyle.total),
  ]);

  return SheetData(
    name: batch.name,
    rows: rows,
    freezeRows: kReportHeaderRows,
    freezeCols: kReportLeadCols,
    tableStartRow: kReportHeaderRows - 2,
  );
}

/// One .xlsx with a worksheet per entry of [sheets].
Uint8List buildAttendanceXlsx(List<SheetData> sheets) => writeXlsx(sheets);

/// The same matrices as one CSV text: batches stacked, a blank row between
/// (CRLF, no BOM; see [attendanceCsvBytes]).
String buildAttendanceCsvText(List<SheetData> sheets) {
  final List<List<String>> lines = <List<String>>[];
  for (int i = 0; i < sheets.length; i++) {
    if (i > 0) lines.add(const <String>[]);
    for (final List<SheetCell> row in sheets[i].rows) {
      lines.add(<String>[for (final SheetCell c in row) c.csvText]);
    }
  }
  if (lines.isEmpty) return '';
  return buildCsv(lines.first, lines.sublist(1));
}

/// BOM + UTF-8, so Excel opens Bangla text correctly.
Uint8List attendanceCsvBytes(List<SheetData> sheets) => csvBytes(buildAttendanceCsvText(sheets));

String _two(int v) => v.toString().padLeft(2, '0');

/// `attendance-{name}-{YYYY-MM}.{ext}`; characters a file name cannot hold
/// become `-`, an empty name becomes `all`.
String attendanceReportFileName({required String name, required YearMonth month, required String ext}) {
  String n = name.replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001F\s]+'), '-');
  n = n.replaceAll(RegExp(r'^[-.]+|[-.]+$'), '');
  if (n.isEmpty) n = 'all';
  if (n.runes.length > 60) n = String.fromCharCodes(n.runes.take(60));
  return 'attendance-$n-${month.year}-${_two(month.month)}.$ext';
}

/// A built report: the sheets and what to call the file.
class AttendanceReport {
  const AttendanceReport({required this.sheets, required this.title});

  final List<SheetData> sheets;

  /// The batch name, the place name, or empty (all) - for the file name.
  final String title;
}

/// Reads what the report needs and builds the sheets of [month].
///
/// [batchId] picks one batch; otherwise every batch of [placeId] (null = all
/// places) that held a class that month. Batches without a class are left out,
/// so [AttendanceReport.sheets] may be empty.
Future<AttendanceReport> loadAttendanceReport({
  required YearMonth month,
  required String monthText,
  required AttendanceReportLabels labels,
  required BatchesRepository batches,
  required StudentsRepository students,
  required EnrollmentsRepository enrollments,
  required AttendanceRepository attendance,
  required List<Place> places,
  String? placeId,
  String? batchId,
}) async {
  final List<Batch> all = await batches.watchAll(includeArchived: true).first;
  final List<Batch> chosen = <Batch>[
    for (final Batch b in all)
      // Admission batches (schema v3) have no students to list.
      if (!b.isAdmission &&
          (batchId != null ? b.id == batchId : (placeId == null || b.placeId == placeId)))
        b,
  ]..sort((a, b) => a.sortOrder != b.sortOrder ? a.sortOrder.compareTo(b.sortOrder) : a.name.compareTo(b.name));
  final Map<String, String> placeName = <String, String>{for (final Place p in places) p.id: p.name};

  final List<SessionSummary> summaries =
      await attendance.watchSummaries(from: month.firstDay, to: month.lastDay).first;
  final List<AttendanceSession> sessions = <AttendanceSession>[for (final SessionSummary s in summaries) s.session];
  final List<AttendanceRecord> records = await attendance.watchRecords().first;
  final List<Student> allStudents = await students.watchAll().first;
  final List<Enrollment> allEnrollments = await enrollments.watchAll().first;

  final List<SheetData> sheets = <SheetData>[];
  for (final Batch b in chosen) {
    final SheetData? sheet = buildBatchAttendanceSheet(
      labels: labels,
      batch: b,
      placeName: placeName[b.placeId] ?? '',
      month: month,
      monthText: monthText,
      sessions: sessions,
      records: records,
      students: allStudents,
      enrollments: allEnrollments,
    );
    if (sheet != null) sheets.add(sheet);
  }

  String title = '';
  if (batchId != null) {
    for (final Batch b in all) {
      if (b.id == batchId) title = b.name;
    }
  } else if (placeId != null) {
    title = placeName[placeId] ?? '';
  }
  return AttendanceReport(sheets: sheets, title: title);
}
