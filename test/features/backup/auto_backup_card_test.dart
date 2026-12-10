// v1.1 #9: Settings > Backup, automatic backups — the switch with its quiet
// status line, "Open backup folder", the list of automatic backups and their
// Restore (the usual review screen), in the 8-case matrix.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/routes.dart';
import 'package:attendance_alamin/core/format/app_format.dart';
import 'package:attendance_alamin/core/format/lang.dart';
import 'package:attendance_alamin/core/time/center_time.dart';
import 'package:attendance_alamin/data/backup/backup_providers.dart';
import 'package:attendance_alamin/domain/sync/sync_models.dart';
import 'package:attendance_alamin/features/backup/controllers/auto_backup.dart';
import 'package:attendance_alamin/features/backup/controllers/backup_state.dart';
import 'package:attendance_alamin/features/backup/controllers/backup_text.dart';
import 'package:attendance_alamin/features/backup/ui/backup_review_screen.dart';
import 'package:attendance_alamin/features/backup/ui/backup_screen.dart';
import 'package:attendance_alamin/features/backup/widgets/auto_backup_card.dart';
import 'package:attendance_alamin/l10n/generated/app_localizations.dart';

import '../../helpers/fakes/fake_settings_repos.dart';
import '../../helpers/fixtures.dart';
import '../../helpers/pump_app.dart';
import 'backup_test_support.dart';
import 'fake_backup_folder.dart';

AppLocalizations get _bn => lookupAppLocalizations(const Locale('bn'));
const AppFormat _f = AppFormat(Lang.bn);
final int _now = kTestNowUtc.millisecondsSinceEpoch;
const String _newest = 'auto-backup-2026-11-21-1000.ambackup';
const String _older = 'auto-backup-2026-11-20-1000.ambackup';

Snapshot _data(int at) => snap(<String, List<RowMap>>{
      'students': <RowMap>[stu('nila', 'Nila', u: 200)],
    }, createdAtMs: at);

FakeBackupFolder _folder() => FakeBackupFolder()
  ..put(_older, encoded(_data(_now - 86400000)))
  ..put(_newest, encoded(_data(_now)));

SeededFakes _fakes({AutoBackupStatus? status, bool off = false}) {
  final SeededFakes f = seedFakes();
  if (status != null) f.localMeta.setRaw(AutoBackupMeta.status, status.encode());
  if (off) f.localMeta.setRaw(AutoBackupMeta.enabled, 'false');
  return f;
}

List<Override> _overrides(SeededFakes fakes, FakeBackupFolder folder,
        {MergingBackupRepository? repo}) =>
    <Override>[
      ...fakes.overrides,
      ...backupOverrides(repo: repo ?? MergingBackupRepository(<String, List<RowMap>>{}), files: FakeBackupFiles()),
      backupFolderProvider.overrideWithValue(folder),
    ];

Widget _card() => const SingleChildScrollView(child: AutoBackupCard());

void main() {
  group('matrix', () {
    testScreenMatrix(
      'AutoBackupCard with backups',
      _card,
      overrides: () => _overrides(_fakes(status: AutoBackupStatus(lastAtMs: _now, lastFile: _newest)), _folder()),
    );
    testScreenMatrix(
      'AutoBackupCard failed, empty folder',
      _card,
      overrides: () => _overrides(
        _fakes(status: AutoBackupStatus(failedAtMs: _now, error: 'OS Error: Access is denied, errno = 5')),
        FakeBackupFolder(),
      ),
    );
    testScreenMatrix(
      'BackupScreen with automatic backups',
      () => const BackupScreen(),
      overrides: () => _overrides(_fakes(status: AutoBackupStatus(lastAtMs: _now)), _folder()),
    );
  });

  testWidgets('status line, newest first list with sizes, open folder', (WidgetTester tester) async {
    final FakeBackupFolder folder = _folder();
    await pumpApp(tester, _card(),
        overrides: _overrides(_fakes(status: AutoBackupStatus(lastAtMs: _now, lastFile: _newest)), folder));
    await tester.pumpAndSettle();
    final String when = backupWhenText(_bn, _f, CenterTime.dhaka, _now);
    expect(find.text(_bn.backupAutoLast(when)), findsOneWidget, reason: allTexts(tester));

    final Finder newest = find.byKey(const Key('backup-auto-restore-$_newest'));
    final Finder older = find.byKey(const Key('backup-auto-restore-$_older'));
    expect(newest, findsOneWidget);
    expect(older, findsOneWidget);
    expect(tester.getTopLeft(newest).dy, lessThan(tester.getTopLeft(older).dy));

    await tester.ensureVisible(find.byKey(const Key('backup-auto-open')));
    await tester.tap(find.byKey(const Key('backup-auto-open')));
    await tester.pumpAndSettle();
    expect(folder.opened, 1);
    expect(find.text(r'C:\Users\Teacher\Documents\Hajira Khata\Backups'), findsOneWidget);
  });

  testWidgets('a failed run shows why, quietly', (WidgetTester tester) async {
    await pumpApp(tester, _card(),
        overrides: _overrides(
          _fakes(status: AutoBackupStatus(lastAtMs: _now - 86400000, failedAtMs: _now, error: 'disk full')),
          FakeBackupFolder(),
        ));
    await tester.pumpAndSettle();
    final String when = backupWhenText(_bn, _f, CenterTime.dhaka, _now);
    expect(find.text(_bn.backupAutoFailed(when, 'disk full')), findsOneWidget, reason: allTexts(tester));
    expect(find.byKey(const Key('backup-auto-empty')), findsOneWidget);
  });

  testWidgets('the switch is on by default and turns automatic backups off', (WidgetTester tester) async {
    final SeededFakes fakes = _fakes();
    await pumpApp(tester, _card(), overrides: _overrides(fakes, _folder()));
    await tester.pumpAndSettle();
    expect(find.text(_bn.backupAutoNever), findsOneWidget);
    expect(tester.widget<BhorSwitch>(find.byType(BhorSwitch)).value, isTrue);

    await tester.tap(find.byKey(const Key('backup-auto-toggle')));
    await tester.pumpAndSettle();
    expect(fakes.localMeta.values[AutoBackupMeta.enabled], 'false');
    expect(find.text(_bn.backupAutoOff), findsOneWidget);
    expect(tester.widget<BhorSwitch>(find.byType(BhorSwitch)).value, isFalse);
  });

  testWidgets('no "Open backup folder" where the folder cannot be shown (phones)', (WidgetTester tester) async {
    await pumpApp(tester, _card(), overrides: _overrides(_fakes(), FakeBackupFolder(canOpen: false)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backup-auto-open')), findsNothing);
    expect(find.byKey(const Key('backup-auto-toggle')), findsOneWidget);
  });

  testWidgets('Restore opens the usual review with that backup, and applying it brings the data back',
      (WidgetTester tester) async {
    final MergingBackupRepository repo = MergingBackupRepository(<String, List<RowMap>>{});
    final FakeBackupFolder folder = _folder();
    final GoRouter router = GoRouter(
      initialLocation: '/',
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (BuildContext context, GoRouterState state) => BhorScaffold(body: _card()),
        ),
        GoRoute(
          path: Routes.moreBackupReview,
          builder: (BuildContext context, GoRouterState state) => const BackupReviewScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await pumpApp(tester, Router<Object>.withConfig(config: router), overrides: _overrides(seedFakes(), folder, repo: repo));
    await tester.pumpAndSettle();

    final Finder restore = find.byKey(const Key('backup-auto-restore-$_older'));
    await tester.ensureVisible(restore);
    await tester.tap(restore);
    // Lets the controller's 3 s guard on the schedules read run out if the
    // fake stream were silent (as in backup_flow_test).
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    expect(find.byType(BackupReviewScreen), findsOneWidget);
    final ImportState s = containerOf(tester).read(importControllerProvider);
    expect(s.phase, ImportPhase.ready, reason: allTexts(tester));
    expect(s.snapshot!.createdAtMs, _now - 86400000);

    await tester.tap(find.byKey(const Key('review-apply')));
    await tester.pumpAndSettle();
    expect(repo.byId('students', 'nila'), isNotNull);
    // After the restore a fresh automatic backup of the restored data is kept.
    expect(folder.files.length, 3);
  });
}
