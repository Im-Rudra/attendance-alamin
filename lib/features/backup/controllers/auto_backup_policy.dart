// The rules of the automatic backups (v1.1 #9), free of I/O so they are easy
// to test: the file name, when one is due (at most once a day), which old
// files are removed (keep the newest 10, plus the newest of each of the last 3
// months that have one), and whether the data is worth a backup at all.

import 'package:attendance_alamin/core/time/center_time.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/domain/sync/sync_models.dart';

/// How many automatic backups are always kept (the newest ones).
const int kAutoBackupsKept = 10;

/// The newest backup of each of this many months is kept as well.
const int kAutoBackupMonthsKept = 3;

const String _prefix = 'auto-backup-';
const String _ext = '.ambackup';
const int _msPerDay = 86400000;
const int _msPerMinute = 60000;

final RegExp _nameRe = RegExp(r'^auto-backup-(\d{4})-(\d{2})-(\d{2})-(\d{2})(\d{2})(?:-(\d+))?\.ambackup$');

/// A parsed automatic-backup file name: `auto-backup-2026-11-20-2130.ambackup`
/// (center wall-clock time), `-2`, `-3`... when one minute has more.
class AutoBackupName implements Comparable<AutoBackupName> {
  const AutoBackupName({required this.fileName, required this.date, required this.minuteOfDay, this.seq = 1});

  final String fileName;
  final LocalDate date;
  final int minuteOfDay;
  final int seq;

  /// Parses an automatic-backup file name; null for any other file (files
  /// the teacher saved there are never touched by the clean-up).
  static AutoBackupName? tryParse(String fileName) {
    final RegExpMatch? m = _nameRe.firstMatch(fileName);
    if (m == null) return null;
    final LocalDate? date = LocalDate.tryParse('${m[1]}-${m[2]}-${m[3]}');
    final int h = int.parse(m[4]!);
    final int min = int.parse(m[5]!);
    if (date == null || h > 23 || min > 59) return null;
    final int seq = m[6] == null ? 1 : int.parse(m[6]!);
    return AutoBackupName(fileName: fileName, date: date, minuteOfDay: h * 60 + min, seq: seq);
  }

  /// Newest first.
  @override
  int compareTo(AutoBackupName o) {
    final int d = o.date.compareTo(date);
    if (d != 0) return d;
    if (o.minuteOfDay != minuteOfDay) return o.minuteOfDay - minuteOfDay;
    return o.seq - seq;
  }
}

/// `auto-backup-YYYY-MM-DD-HHmm.ambackup` for [createdAtMs] in center time;
/// `-2`, `-3`... appended when [taken] already holds that name.
String autoBackupFileName(int createdAtMs, CenterTime c, {Set<String> taken = const <String>{}}) {
  final LocalDate date = c.dateOfEpochMs(createdAtMs);
  final int local = createdAtMs + c.offsetMin * _msPerMinute;
  final int minute = (local % _msPerDay) ~/ _msPerMinute;
  String two(int v) => v.toString().padLeft(2, '0');
  final String stem = '$_prefix${date.toIso()}-${two(minute ~/ 60)}${two(minute % 60)}';
  String name = '$stem$_ext';
  for (int n = 2; taken.contains(name); n++) {
    name = '$stem-$n$_ext';
  }
  return name;
}

/// Whether the daily automatic backup is due: never made yet, or the last one
/// was made on another (center) day than today.
bool autoBackupDue({required int? lastAtMs, required int nowMs, required CenterTime center}) {
  if (lastAtMs == null) return true;
  return center.dateOfEpochMs(lastAtMs) != center.dateOfEpochMs(nowMs);
}

/// The automatic backups in [fileNames] to remove: everything except the
/// newest [kept] and the newest one of each of the [months] most recent
/// months that have a backup. Other files are never listed.
List<String> autoBackupsToDelete(
  Iterable<String> fileNames, {
  int kept = kAutoBackupsKept,
  int months = kAutoBackupMonthsKept,
}) {
  final List<AutoBackupName> all = <AutoBackupName>[
    for (final String n in fileNames)
      if (AutoBackupName.tryParse(n) case final AutoBackupName p) p,
  ]..sort();
  final Set<String> keep = <String>{
    for (final AutoBackupName n in all.take(kept)) n.fileName,
  };
  final Set<int> monthsSeen = <int>{};
  for (final AutoBackupName n in all) {
    final int ym = n.date.year * 12 + n.date.month;
    if (monthsSeen.contains(ym)) continue;
    if (monthsSeen.length >= months) break;
    monthsSeen.add(ym);
    keep.add(n.fileName);
  }
  return <String>[
    for (final AutoBackupName n in all)
      if (!keep.contains(n.fileName)) n.fileName,
  ];
}

/// Live (not deleted) rows of [table] in [s].
int liveRows(Snapshot s, String table) {
  int n = 0;
  for (final RowMap r in s.tables[table] ?? const <RowMap>[]) {
    if (r['deleted_at'] == null) n++;
  }
  return n;
}

/// True when [s] holds any student, batch or payment: an empty database is
/// never backed up (it would only push real backups out of the folder), and
/// is what the first-run rescue looks for.
bool snapshotHasData(Snapshot s) =>
    liveRows(s, 'students') > 0 || liveRows(s, 'batches') > 0 || liveRows(s, 'payments') > 0;
