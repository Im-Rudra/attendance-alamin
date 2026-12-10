// v1.1 #9: first-run rescue detection — an empty database plus a backup with
// data in the backup folder — and the restore through the normal merge.

import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_alamin/data/backup/backup_repository.dart';
import 'package:attendance_alamin/domain/sync/sync_models.dart';
import 'package:attendance_alamin/features/backup/controllers/rescue.dart';

import 'backup_test_support.dart';
import 'fake_backup_folder.dart';

Snapshot _withData(int at) => snap(<String, List<RowMap>>{
      'students': <RowMap>[stu('s1', 'রহিম উদ্দিন'), stu('s2', 'করিম')],
      'batches': <RowMap>[row('b1', data: <String, Object?>{'name': 'ফিজিক্স এ'})],
    }, createdAtMs: at);

final Snapshot _empty = snap(<String, List<RowMap>>{});

void main() {
  test('empty database + a backup with data: offers the newest one', () async {
    final FakeBackupFolder folder = FakeBackupFolder()
      ..put('auto-backup-2026-11-19-1000.ambackup', encoded(_withData(19)))
      ..put('auto-backup-2026-11-20-1000.ambackup', encoded(_withData(20)));
    final RescueCandidate? c = await findRescueCandidate(current: _empty, folder: folder);
    expect(c, isNotNull);
    expect(c!.fileName, 'auto-backup-2026-11-20-1000.ambackup');
    expect(c.createdAtMs, 20);
    expect(c.students, 2);
    expect(c.batches, 1);
    expect(c.payments, 0);
  });

  test('a device that already has data is never offered anything', () async {
    final FakeBackupFolder folder = FakeBackupFolder()
      ..put('auto-backup-2026-11-20-1000.ambackup', encoded(_withData(20)));
    expect(await findRescueCandidate(current: _withData(1), folder: folder), isNull);
  });

  test('no backups, or only empty ones: nothing to offer', () async {
    expect(await findRescueCandidate(current: _empty, folder: FakeBackupFolder()), isNull);
    final FakeBackupFolder onlyEmpty = FakeBackupFolder()
      ..put('auto-backup-2026-11-20-1000.ambackup', encoded(_empty));
    expect(await findRescueCandidate(current: _empty, folder: onlyEmpty), isNull);
  });

  test('a damaged newest file is skipped for the next good one', () async {
    final FakeBackupFolder folder = FakeBackupFolder()
      ..put('auto-backup-2026-11-19-1000.ambackup', encoded(_withData(19)))
      ..put('auto-backup-2026-11-20-1000.ambackup', <int>[1, 2, 3, 4]);
    final RescueCandidate? c = await findRescueCandidate(current: _empty, folder: folder);
    expect(c?.fileName, 'auto-backup-2026-11-19-1000.ambackup');
  });

  test('a backup the teacher saved there by hand counts too', () async {
    final FakeBackupFolder folder = FakeBackupFolder()
      ..put('coaching-backup-2026-11-18-2130.ambackup', encoded(_withData(18)));
    expect((await findRescueCandidate(current: _empty, folder: folder))?.fileName,
        'coaching-backup-2026-11-18-2130.ambackup');
  });

  test('restore = the normal merge with its safety copy', () async {
    final MergingBackupRepository repo = MergingBackupRepository(<String, List<RowMap>>{});
    final RescueCandidate c = RescueCandidate(fileName: 'x.ambackup', snapshot: _withData(20));
    final int applied = await applyRescue(repo, c);
    expect(applied, 3);
    expect(repo.byId('students', 's1')?['name'], 'রহিম উদ্দিন');
    expect(repo.byId('batches', 'b1'), isNotNull);
    final List<SafetyCopyInfo> copies = await repo.watchSafetyCopies().first;
    expect(copies, hasLength(1), reason: 'a safety copy is kept before the restore');
    // Restoring the same data again changes nothing.
    expect(await applyRescue(repo, c), 0);
  });
}
