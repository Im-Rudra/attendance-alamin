// The attendance report (feedback v1.1 items 13 and 4): the months of one or
// more batches (or private tuitions) as a matrix - students down, class dates across, P / A / L /
// E in the cells, totals and a percentage on the right and a "present per
// class" row at the bottom. Built as plain data ([SheetData]) and written as
// .xlsx (one sheet per batch) or as one CSV (batches stacked, a blank row
// between). One month keeps the plain layout (dates across, totals at the
// end). Several months sit side by side as consecutive blocks on the same
// sheet, one student list for all of them: a month-name row above each block,
// its class dates and its own totals, and a "Total" block at the far right.
// Everything here is pure; [loadAttendanceReport] reads the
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
    required this.total,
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
        total: l10n.extraAttRepTotal,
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

  /// Heading of the all-months totals block (several months only).
  final String total;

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

/// The held classes of [batch] in [month], oldest first.
List<AttendanceSession> _classesOf(List<AttendanceSession> sessions, Batch batch, YearMonth month) {
  return <AttendanceSession>[
    for (final AttendanceSession s in sessions)
      if (s.batchId == batch.id && s.date.yearMonth == month) s,
  ]..sort((AttendanceSession a, AttendanceSession b) {
      int c = a.date.compareTo(b.date);
      if (c != 0) return c;
      c = a.startMin.compareTo(b.startMin);
      return c != 0 ? c : a.occ.compareTo(b.occ);
    });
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
  final List<AttendanceSession> classes = _classesOf(sessions, batch, month);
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

/// Rows before the student rows of a several-month sheet: place, batch,
/// period, blank, month names, dates, weekdays.
const int kReportHeaderRowsMulti = 7;

/// The sheet of one batch for [months] side by side, or null when it held no
/// class in any of them. One month gives the plain [buildBatchAttendanceSheet]
/// layout. Months without a class are left out; every student who was
/// enrolled in the period or has a mark is listed once, with a block per month
/// (dates, then present / absent / late / leave / %) and a closing "Total"
/// block over all the listed months.
SheetData? buildBatchAttendanceSheetMulti({
  required AttendanceReportLabels labels,
  required Batch batch,
  required String placeName,
  required List<YearMonth> months,
  required String Function(YearMonth) monthTextOf,
  required List<AttendanceSession> sessions,
  required List<AttendanceRecord> records,
  required List<Student> students,
  required List<Enrollment> enrollments,
}) {
  final List<YearMonth> ms = <YearMonth>[...months]..sort();
  if (ms.isEmpty) return null;
  if (ms.length == 1) {
    return buildBatchAttendanceSheet(
      labels: labels,
      batch: batch,
      placeName: placeName,
      month: ms.first,
      monthText: monthTextOf(ms.first),
      sessions: sessions,
      records: records,
      students: students,
      enrollments: enrollments,
    );
  }
  final List<List<AttendanceSession>> blocks = <List<AttendanceSession>>[];
  final List<YearMonth> blockMonths = <YearMonth>[];
  for (final YearMonth m in ms) {
    final List<AttendanceSession> classes = _classesOf(sessions, batch, m);
    if (classes.isEmpty) continue;
    blocks.add(classes);
    blockMonths.add(m);
  }
  if (blocks.isEmpty) return null;

  // session id -> (block, column)
  final Map<String, (int, int)> placeOf = <String, (int, int)>{};
  for (int b = 0; b < blocks.length; b++) {
    for (int c = 0; c < blocks[b].length; c++) {
      placeOf[blocks[b][c].id] = (b, c);
    }
  }
  // studentId -> block -> column -> status
  final Map<String, Map<int, Map<int, AttendanceStatus>>> marks =
      <String, Map<int, Map<int, AttendanceStatus>>>{};
  for (final AttendanceRecord r in records) {
    if (r.batchId != batch.id) continue;
    final (int, int)? at = placeOf[r.sessionId];
    if (at == null) continue;
    final Map<int, Map<int, AttendanceStatus>> byBlock =
        marks.putIfAbsent(r.studentId, () => <int, Map<int, AttendanceStatus>>{});
    final Map<int, AttendanceStatus> byCol = byBlock.putIfAbsent(at.$1, () => <int, AttendanceStatus>{});
    byCol[at.$2] = r.status;
  }
  final Map<String, List<Enrollment>> enrolledIn = <String, List<Enrollment>>{};
  for (final Enrollment e in enrollments) {
    if (e.batchId == batch.id) (enrolledIn[e.studentId] ??= <Enrollment>[]).add(e);
  }
  final LocalDate first = ms.first.firstDay;
  final LocalDate last = ms.last.lastDay;
  bool inPeriod(Enrollment e) {
    if (e.joinDate.isAfter(last)) return false;
    final LocalDate? end = e.endDate;
    return end == null || !end.isBefore(first);
  }

  final List<Student> listed = <Student>[
    for (final Student s in students)
      if (marks.containsKey(s.id) || (enrolledIn[s.id] ?? const <Enrollment>[]).any(inPeriod)) s,
  ]..sort(_byRollThenName);

  SheetCell head(String t) => SheetCell(t, style: SheetStyle.header);
  final List<String> totalsLabels = <String>[
    labels.present,
    labels.absent,
    labels.late,
    labels.leave,
    labels.percent,
  ];
  final List<SheetCell> monthRow = <SheetCell>[head(''), head('')];
  final List<SheetCell> dateRow = <SheetCell>[head(labels.roll), head(labels.name)];
  final List<SheetCell> weekdayRow = <SheetCell>[head(''), head('')];
  for (int b = 0; b < blocks.length; b++) {
    monthRow.add(head(monthTextOf(blockMonths[b])));
    for (int i = 1; i < blocks[b].length + 5; i++) {
      monthRow.add(head(''));
    }
    for (final AttendanceSession c in blocks[b]) {
      dateRow.add(head(labels.dateOf(c.date)));
      weekdayRow.add(head(labels.weekdayOf(c.date)));
    }
    for (final String t in totalsLabels) {
      dateRow.add(head(t));
      weekdayRow.add(head(''));
    }
  }
  monthRow.add(head(labels.total));
  for (int i = 1; i < 5; i++) {
    monthRow.add(head(''));
  }
  for (final String t in totalsLabels) {
    dateRow.add(head(t));
    weekdayRow.add(head(''));
  }

  final List<List<SheetCell>> rows = <List<SheetCell>>[
    <SheetCell>[SheetCell('${labels.place}: $placeName', style: SheetStyle.title)],
    <SheetCell>[SheetCell('${labels.batch}: ${batch.name}', style: SheetStyle.title)],
    <SheetCell>[
      SheetCell(
        '${labels.month}: ${monthTextOf(blockMonths.first)} – ${monthTextOf(blockMonths.last)}',
        style: SheetStyle.title,
      ),
    ],
    <SheetCell>[],
    monthRow,
    dateRow,
    weekdayRow,
  ];

  SheetCell percentCell(AttendanceTally t) {
    final int? pct = t.percent;
    return pct == null
        ? const SheetCell(_dash, style: SheetStyle.center)
        : SheetCell.number(pct, style: SheetStyle.percent);
  }

  final List<List<int>> attendedPerClass = <List<int>>[
    for (final List<AttendanceSession> b in blocks) List<int>.filled(b.length, 0),
  ];
  for (final Student s in listed) {
    final Map<int, Map<int, AttendanceStatus>> mine =
        marks[s.id] ?? const <int, Map<int, AttendanceStatus>>{};
    final List<Enrollment> spans = enrolledIn[s.id] ?? const <Enrollment>[];
    AttendanceTally grand = const AttendanceTally();
    final List<SheetCell> cells = <SheetCell>[
      SheetCell(s.roll ?? '', style: SheetStyle.center),
      SheetCell(s.name),
    ];
    for (int b = 0; b < blocks.length; b++) {
      final Map<int, AttendanceStatus> inBlock = mine[b] ?? const <int, AttendanceStatus>{};
      AttendanceTally tally = const AttendanceTally();
      for (int c = 0; c < blocks[b].length; c++) {
        final AttendanceStatus? st = inBlock[c];
        if (st != null) {
          tally = tally.add(st);
          if (st.attended) attendedPerClass[b][c]++;
          cells.add(SheetCell(_letter(st), style: _styleOf(st)));
        } else if (spans.any((Enrollment e) => e.coversDate(blocks[b][c].date))) {
          cells.add(const SheetCell(_dash, style: SheetStyle.center));
        } else {
          cells.add(const SheetCell.blank());
        }
      }
      cells
        ..add(SheetCell.number(tally.present))
        ..add(SheetCell.number(tally.absent))
        ..add(SheetCell.number(tally.late))
        ..add(SheetCell.number(tally.leave))
        ..add(percentCell(tally));
      grand = AttendanceTally(
        present: grand.present + tally.present,
        absent: grand.absent + tally.absent,
        late: grand.late + tally.late,
        leave: grand.leave + tally.leave,
      );
    }
    cells
      ..add(SheetCell.number(grand.present, style: SheetStyle.total))
      ..add(SheetCell.number(grand.absent, style: SheetStyle.total))
      ..add(SheetCell.number(grand.late, style: SheetStyle.total))
      ..add(SheetCell.number(grand.leave, style: SheetStyle.total))
      ..add(percentCell(grand));
    rows.add(cells);
  }

  rows.add(<SheetCell>[
    const SheetCell.blank(),
    SheetCell(labels.attendedRow, style: SheetStyle.total),
    for (final List<int> counts in attendedPerClass) ...<SheetCell>[
      for (final int n in counts) SheetCell.number(n, style: SheetStyle.total),
      for (int i = 0; i < 5; i++) const SheetCell.blank(),
    ],
  ]);

  return SheetData(
    name: batch.name,
    rows: rows,
    freezeRows: kReportHeaderRowsMulti,
    freezeCols: kReportLeadCols,
    tableStartRow: kReportHeaderRowsMulti - 2,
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
  return 'attendance-${_safeName(name)}-${_ym(month)}.$ext';
}

String _ym(YearMonth m) => '${m.year}-${_two(m.month)}';

String _safeName(String name) {
  String n = name.replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001F\s]+'), '-');
  n = n.replaceAll(RegExp(r'^[-.]+|[-.]+$'), '');
  if (n.isEmpty) n = 'all';
  if (n.runes.length > 60) n = String.fromCharCodes(n.runes.take(60));
  return n;
}

/// True when [months] are exactly January to December of one year.
bool isWholeYear(List<YearMonth> months) {
  if (months.length != 12) return false;
  final List<YearMonth> sorted = <YearMonth>[...months]..sort();
  for (int i = 0; i < 12; i++) {
    if (sorted[i].year != sorted.first.year || sorted[i].month != i + 1) return false;
  }
  return true;
}

/// The file name for [months]: one month `attendance-{name}-2026-11.xlsx`, a
/// whole year `attendance-{name}-2026.xlsx`, otherwise the range
/// `attendance-{name}-2026-09_2026-11.xlsx`.
String attendanceReportFileNameFor({required String name, required List<YearMonth> months, required String ext}) {
  final List<YearMonth> sorted = <YearMonth>[...months]..sort();
  final String n = _safeName(name);
  if (sorted.isEmpty) return 'attendance-$n.$ext';
  if (sorted.length == 1) return 'attendance-$n-${_ym(sorted.first)}.$ext';
  if (isWholeYear(sorted)) return 'attendance-$n-${sorted.first.year}.$ext';
  return 'attendance-$n-${_ym(sorted.first)}_${_ym(sorted.last)}.$ext';
}

/// A built report: the sheets and what to call the file.
class AttendanceReport {
  const AttendanceReport({required this.sheets, required this.title});

  final List<SheetData> sheets;

  /// The batch name, the place name, or empty (all) - for the file name.
  final String title;
}

/// Reads what the report needs and builds the sheets of [month] (one month;
/// see [loadAttendanceReportFor] for several months and batches).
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
}) {
  return loadAttendanceReportFor(
    months: <YearMonth>[month],
    monthTextOf: (YearMonth _) => monthText,
    labels: labels,
    batches: batches,
    students: students,
    enrollments: enrollments,
    attendance: attendance,
    places: places,
    placeId: placeId,
    batchIds: batchId == null ? const <String>{} : <String>{batchId},
  );
}

/// Reads what the report needs and builds one sheet per batch for [months].
///
/// [batchIds] picks the batches; when empty it is every batch of [placeId]
/// (null = all places). Admission batches are never listed. Batches without a
/// class in any month are left out, so [AttendanceReport.sheets] may be empty.
Future<AttendanceReport> loadAttendanceReportFor({
  required List<YearMonth> months,
  required String Function(YearMonth) monthTextOf,
  required AttendanceReportLabels labels,
  required BatchesRepository batches,
  required StudentsRepository students,
  required EnrollmentsRepository enrollments,
  required AttendanceRepository attendance,
  required List<Place> places,
  String? placeId,
  Set<String> batchIds = const <String>{},
}) async {
  final List<YearMonth> ms = <YearMonth>[...months]..sort();
  if (ms.isEmpty) return const AttendanceReport(sheets: <SheetData>[], title: '');
  final List<Batch> all = await batches.watchAll(includeArchived: true).first;
  final List<Batch> chosen = <Batch>[
    for (final Batch b in all)
      // Admission batches (schema v3) have no students to list.
      if (!b.isAdmission &&
          (batchIds.isNotEmpty ? batchIds.contains(b.id) : (placeId == null || b.placeId == placeId)))
        b,
  ]..sort((a, b) => a.sortOrder != b.sortOrder ? a.sortOrder.compareTo(b.sortOrder) : a.name.compareTo(b.name));
  final Map<String, String> placeName = <String, String>{for (final Place p in places) p.id: p.name};

  final List<SessionSummary> summaries =
      await attendance.watchSummaries(from: ms.first.firstDay, to: ms.last.lastDay).first;
  final List<AttendanceSession> sessions = <AttendanceSession>[for (final SessionSummary s in summaries) s.session];
  final List<AttendanceRecord> records = await attendance.watchRecords().first;
  final List<Student> allStudents = await students.watchAll().first;
  final List<Enrollment> allEnrollments = await enrollments.watchAll().first;

  final List<SheetData> sheets = <SheetData>[];
  for (final Batch b in chosen) {
    final SheetData? sheet = buildBatchAttendanceSheetMulti(
      labels: labels,
      batch: b,
      placeName: placeName[b.placeId] ?? '',
      months: ms,
      monthTextOf: monthTextOf,
      sessions: sessions,
      records: records,
      students: allStudents,
      enrollments: allEnrollments,
    );
    if (sheet != null) sheets.add(sheet);
  }

  String title = '';
  if (batchIds.isNotEmpty) {
    final List<String> names = <String>[
      for (final Batch b in all)
        if (batchIds.contains(b.id)) b.name,
    ];
    if (names.length == 1) {
      title = names.first;
    } else if (names.length > 1) {
      title = '${names.first}+${names.length - 1}';
    }
  } else if (placeId != null) {
    title = placeName[placeId] ?? '';
  }
  return AttendanceReport(sheets: sheets, title: title);
}
