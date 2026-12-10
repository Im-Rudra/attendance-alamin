// v1.1 #9: the pure rules of the automatic backups (file name, once a day,
// what the clean-up keeps, what counts as "has data").

import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_alamin/core/time/center_time.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/domain/sync/sync_models.dart';
import 'package:attendance_alamin/features/backup/controllers/auto_backup_policy.dart';

import 'backup_test_support.dart';

int _ms(int y, int mo, int d, int h, int min) => DateTime.utc(y, mo, d, h, min).millisecondsSinceEpoch;

String _name(int mo, int d, {int y = 2026, String hhmm = '1000'}) =>
    'auto-backup-$y-${mo.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}-$hhmm.ambackup';

void main() {
  const CenterTime dhaka = CenterTime.dhaka;

  group('file name', () {
    test('center wall-clock date and time, then -2, -3 when the minute is taken', () {
      // 15:30 UTC = 21:30 in Dhaka.
      final int at = _ms(2026, 11, 20, 15, 30);
      expect(autoBackupFileName(at, dhaka), 'auto-backup-2026-11-20-2130.ambackup');
      expect(
        autoBackupFileName(at, dhaka, taken: <String>{'auto-backup-2026-11-20-2130.ambackup'}),
        'auto-backup-2026-11-20-2130-2.ambackup',
      );
      expect(
        autoBackupFileName(at, dhaka, taken: <String>{
          'auto-backup-2026-11-20-2130.ambackup',
          'auto-backup-2026-11-20-2130-2.ambackup',
        }),
        'auto-backup-2026-11-20-2130-3.ambackup',
      );
      // 19:00 UTC is already the next day in Dhaka.
      expect(autoBackupFileName(_ms(2026, 11, 20, 19, 5), dhaka), 'auto-backup-2026-11-21-0105.ambackup');
    });

    test('parses its own names only', () {
      final AutoBackupName? n = AutoBackupName.tryParse('auto-backup-2026-11-20-2130-2.ambackup');
      expect(n, isNotNull);
      expect(n!.date, const LocalDate(2026, 11, 20));
      expect(n.minuteOfDay, 21 * 60 + 30);
      expect(n.seq, 2);
      expect(AutoBackupName.tryParse('coaching-backup-2026-11-20-2130.ambackup'), isNull);
      expect(AutoBackupName.tryParse('auto-backup-2026-13-20-2130.ambackup'), isNull);
      expect(AutoBackupName.tryParse('auto-backup-2026-11-20-2575.ambackup'), isNull);
      expect(AutoBackupName.tryParse('auto-backup-2026-11-20-2130.ambackup.part'), isNull);
    });
  });

  group('once a day', () {
    test('due when never made, not again the same center day, due the next day', () {
      final int now = _ms(2026, 11, 21, 4, 0); // 10:00 Dhaka
      expect(autoBackupDue(lastAtMs: null, nowMs: now, center: dhaka), isTrue);
      expect(autoBackupDue(lastAtMs: _ms(2026, 11, 21, 0, 30), nowMs: now, center: dhaka), isFalse);
      expect(autoBackupDue(lastAtMs: _ms(2026, 11, 20, 4, 0), nowMs: now, center: dhaka), isTrue);
    });

    test('the day is the center day, not the UTC day', () {
      // 23:50 and 00:10 Dhaka time fall on the same UTC day but on two center days.
      final int lastEvening = _ms(2026, 11, 20, 17, 50);
      final int afterMidnight = _ms(2026, 11, 20, 18, 10);
      expect(autoBackupDue(lastAtMs: lastEvening, nowMs: afterMidnight, center: dhaka), isTrue);
      // 00:10 and 05:00 Dhaka: two UTC days, one center day.
      expect(autoBackupDue(lastAtMs: afterMidnight, nowMs: _ms(2026, 11, 20, 23, 0), center: dhaka), isFalse);
    });

    test('a clock set back still allows one backup (another day), not one per start', () {
      final int future = _ms(2026, 12, 25, 4, 0);
      final int now = _ms(2026, 11, 21, 4, 0);
      expect(autoBackupDue(lastAtMs: future, nowMs: now, center: dhaka), isTrue);
      expect(autoBackupDue(lastAtMs: now, nowMs: now + 3600000, center: dhaka), isFalse);
    });
  });

  group('clean-up', () {
    test('keeps the newest 10 and the newest of each of the last 3 months; deletes the rest', () {
      final List<String> names = <String>[
        for (int d = 1; d <= 14; d++) _name(11, d),
        _name(10, 31),
        _name(10, 5),
        _name(9, 10),
        _name(8, 1),
      ];
      final List<String> gone = autoBackupsToDelete(names);
      expect(gone.toSet(), <String>{
        _name(11, 1),
        _name(11, 2),
        _name(11, 3),
        _name(11, 4),
        _name(10, 5),
        _name(8, 1),
      });
      final Set<String> kept = names.toSet().difference(gone.toSet());
      expect(kept.length, 12);
      expect(kept, containsAll(<String>[_name(11, 14), _name(11, 5), _name(10, 31), _name(9, 10)]));
    });

    test('never touches files it did not make, and keeps everything while there are few', () {
      final List<String> names = <String>[
        'coaching-backup-2026-01-01-1000.ambackup',
        'my copy.ambackup',
        _name(11, 1),
        _name(11, 2),
      ];
      expect(autoBackupsToDelete(names), isEmpty);
    });

    test('the same minute: the -2 file is newer than the first', () {
      final List<String> names = <String>[
        for (int d = 1; d <= 10; d++) _name(11, d),
        'auto-backup-2026-11-10-1000-2.ambackup',
      ];
      // 11 files in one month: the oldest goes; both of 10 Nov stay.
      expect(autoBackupsToDelete(names), <String>[_name(11, 1)]);
    });

    test('a long gap: monthly anchors are the 3 most recent months that have a backup', () {
      final List<String> names = <String>[
        _name(3, 1, y: 2027),
        _name(11, 20),
        _name(7, 2),
        _name(7, 1),
        _name(1, 5),
      ];
      // Only 5 files: all fit in the newest 10.
      expect(autoBackupsToDelete(names), isEmpty);
      expect(autoBackupsToDelete(names, kept: 1).toSet(), <String>{_name(7, 1), _name(1, 5)});
    });
  });

  group('has data', () {
    test('students, batches or payments that are not deleted', () {
      expect(snapshotHasData(snap(<String, List<RowMap>>{})), isFalse);
      expect(snapshotHasData(snap(<String, List<RowMap>>{'students': <RowMap>[stu('s1', 'রহিম')]})), isTrue);
      expect(
        snapshotHasData(snap(<String, List<RowMap>>{
          'students': <RowMap>[stu('s1', 'রহিম', del: 500)],
          'settings': <RowMap>[row('center_name', data: <String, Object?>{'value': '"x"'})],
        })),
        isFalse,
        reason: 'deleted rows and settings alone are not data',
      );
      expect(
        snapshotHasData(snap(<String, List<RowMap>>{'batches': <RowMap>[row('b1', data: <String, Object?>{'name': 'এ'})]})),
        isTrue,
      );
    });
  });
}
