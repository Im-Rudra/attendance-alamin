// v1.1 #9: the automatic backup service — once a day, forced after a
// restore or a migration, never for an empty database, the clean-up, the
// on/off switch, and failures recorded quietly instead of thrown.

import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderContainer, Ref;
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_alamin/data/backup/backup_providers.dart';
import 'package:attendance_alamin/data/backup/backup_repository.dart';
import 'package:attendance_alamin/data/repositories/settings_providers.dart';
import 'package:attendance_alamin/domain/sync/snapshot_codec.dart';
import 'package:attendance_alamin/domain/sync/sync_models.dart';
import 'package:attendance_alamin/features/backup/controllers/auto_backup.dart';
import 'package:attendance_alamin/features/backup/controllers/backup_state.dart';

import '../../helpers/fakes/fake_settings_repos.dart';
import '../../helpers/pump_app.dart';
import 'backup_test_support.dart';
import 'fake_backup_folder.dart';

final int _now = kTestNowUtc.millisecondsSinceEpoch; // 2026-11-21 10:00 Dhaka
const int _day = 86400000;

class _Env {
  _Env({bool withData = true}) {
    repo.nextSnapshot = withData ? _dataSnap(_now) : snap(<String, List<RowMap>>{}, createdAtMs: _now);
  }

  final FakeBackupRepository repo = FakeBackupRepository();
  final FakeBackupFolder folder = FakeBackupFolder();
  final FakeLocalMetaRepository meta = FakeLocalMetaRepository();

  ProviderContainer container({int? nowMs}) {
    final int at = nowMs ?? _now;
    repo.nextSnapshot = repo.nextSnapshot == null ? null : _withTime(repo.nextSnapshot!, at);
    return makeContainer(
      nowUtc: DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
      overrides: <Override>[
        backupRepositoryProvider.overrideWithValue(repo),
        backupFolderProvider.overrideWithValue(folder),
        localMetaRepositoryProvider.overrideWithValue(meta),
        backupAppVersionProvider.overrideWith((Ref ref) async => '1.1.0+9'),
      ],
    );
  }

  AutoBackupStatus get status => AutoBackupStatus.decode(meta.values[AutoBackupMeta.status]);
}

Snapshot _dataSnap(int at) => snap(<String, List<RowMap>>{
      'students': <RowMap>[stu('s1', 'রহিম উদ্দিন')],
    }, createdAtMs: at);

Snapshot _withTime(Snapshot s, int at) => snap(s.tables, createdAtMs: at);

void main() {
  test('the first run writes a real backup file and records when', () async {
    final _Env env = _Env();
    final ProviderContainer c = env.container();
    expect(await c.read(autoBackupServiceProvider).run(), AutoBackupResult.written);

    expect(env.folder.files.keys, <String>['auto-backup-2026-11-21-1000.ambackup']);
    final Snapshot back = SnapshotCodec.decode(env.folder.files.values.single);
    expect(back.tables['students']!.single['name'], 'রহিম উদ্দিন');
    expect(env.status.lastAtMs, _now);
    expect(env.status.lastFile, 'auto-backup-2026-11-21-1000.ambackup');
    expect(env.status.lastFailed, isFalse);
  });

  test('at most once a day; forced runs (after a restore) still write', () async {
    final _Env env = _Env();
    final ProviderContainer c = env.container();
    final AutoBackupService s = c.read(autoBackupServiceProvider);
    expect(await s.run(), AutoBackupResult.written);
    expect(await s.run(), AutoBackupResult.notDue);
    expect(await s.runAtStartup(), AutoBackupResult.notDue);
    expect(env.folder.files.length, 1);

    expect(await s.run(force: true), AutoBackupResult.written);
    expect(env.folder.files.keys,
        containsAll(<String>['auto-backup-2026-11-21-1000.ambackup', 'auto-backup-2026-11-21-1000-2.ambackup']));
  });

  test('the next day the app start makes a new one', () async {
    final _Env env = _Env();
    expect(await env.container().read(autoBackupServiceProvider).runAtStartup(), AutoBackupResult.written);
    final ProviderContainer tomorrow = env.container(nowMs: _now + _day);
    expect(await tomorrow.read(autoBackupServiceProvider).runAtStartup(), AutoBackupResult.written);
    expect(env.folder.files.keys,
        containsAll(<String>['auto-backup-2026-11-21-1000.ambackup', 'auto-backup-2026-11-22-1000.ambackup']));
    expect(env.status.lastAtMs, _now + _day);
  });

  test('after an app update migrated the data, the start backs up again the same day', () async {
    final _Env env = _Env();
    final ProviderContainer c = env.container();
    expect(await c.read(autoBackupServiceProvider).run(), AutoBackupResult.written);
    env.repo.safetyCopies = <SafetyCopyInfo>[
      SafetyCopyInfo(id: 'm1', createdAtMs: _now + 60000, reason: SafetyCopyReason.beforeMigration),
    ];
    final ProviderContainer later = env.container(nowMs: _now + 120000);
    expect(await later.read(autoBackupServiceProvider).runAtStartup(), AutoBackupResult.written);
    expect(env.folder.files.length, 2);
    // ...but only once: the migration is now older than the last backup.
    expect(await later.read(autoBackupServiceProvider).runAtStartup(), AutoBackupResult.notDue);
  });

  test('an empty database is never backed up (it would push real backups out)', () async {
    final _Env env = _Env(withData: false);
    expect(await env.container().read(autoBackupServiceProvider).run(force: true), AutoBackupResult.empty);
    expect(env.folder.files, isEmpty);
    expect(env.meta.values[AutoBackupMeta.status], isNull);
  });

  test('turned off: nothing is written; turning it on makes today\'s at once', () async {
    final _Env env = _Env();
    final ProviderContainer c = env.container();
    final AutoBackupService s = c.read(autoBackupServiceProvider);
    await s.setEnabled(false);
    expect(env.meta.values[AutoBackupMeta.enabled], 'false');
    expect(await s.run(force: true), AutoBackupResult.off);
    expect(env.folder.files, isEmpty);

    await s.setEnabled(true);
    expect(env.meta.values.containsKey(AutoBackupMeta.enabled), isFalse);
    await settle();
    expect(env.folder.files.length, 1);
  });

  test('a failure is recorded quietly (never thrown) and cleared by the next success', () async {
    final _Env env = _Env();
    env.folder.writeError = Exception('OS Error: Access is denied');
    final ProviderContainer c = env.container();
    final AutoBackupService s = c.read(autoBackupServiceProvider);
    expect(await s.run(), AutoBackupResult.failed);
    expect(env.status.lastFailed, isTrue);
    expect(env.status.failedAtMs, _now);
    expect(env.status.error, 'OS Error: Access is denied');
    expect(env.folder.files, isEmpty);

    // Still due: a failed attempt is not today's backup.
    env.folder.writeError = null;
    expect(await s.run(), AutoBackupResult.written);
    expect(env.status.lastFailed, isFalse);
  });

  test('keeps the newest 10 (plus monthly ones) and leaves other files alone', () async {
    final _Env env = _Env();
    for (int d = 1; d <= 12; d++) {
      env.folder.put('auto-backup-2026-11-${d.toString().padLeft(2, '0')}-1000.ambackup', <int>[1]);
    }
    env.folder.put('auto-backup-2026-10-15-1000.ambackup', <int>[1]);
    env.folder.put('auto-backup-2026-10-01-1000.ambackup', <int>[1]);
    env.folder.put('coaching-backup-2026-01-01-1000.ambackup', <int>[1]);

    expect(await env.container().read(autoBackupServiceProvider).run(), AutoBackupResult.written);
    final Set<String> left = env.folder.files.keys.toSet();
    expect(left, contains('auto-backup-2026-11-21-1000.ambackup'));
    expect(left, contains('coaching-backup-2026-01-01-1000.ambackup'));
    expect(left, contains('auto-backup-2026-10-15-1000.ambackup'), reason: "October's newest stays");
    expect(left, isNot(contains('auto-backup-2026-10-01-1000.ambackup')));
    // Newest 10 = 21 Nov + 12..4 Nov; 3, 2, 1 Nov go.
    expect(left, contains('auto-backup-2026-11-04-1000.ambackup'));
    expect(left, isNot(contains('auto-backup-2026-11-03-1000.ambackup')));
    expect(left, isNot(contains('auto-backup-2026-11-01-1000.ambackup')));
    expect(left.length, 12);
  });

  test('status: decode tolerates junk', () {
    expect(AutoBackupStatus.decode('not json').lastAtMs, isNull);
    expect(AutoBackupStatus.decode(null).lastFailed, isFalse);
    const AutoBackupStatus s = AutoBackupStatus(lastAtMs: 5, failedAtMs: 4, error: 'x');
    expect(AutoBackupStatus.decode(s.encode()).lastFailed, isFalse);
    expect(shortError(Exception('  a\n b ')), 'a b');
  });
}
