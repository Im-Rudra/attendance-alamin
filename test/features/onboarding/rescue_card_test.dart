// v1.1 #9: first-run rescue. A brand-new (empty) install with a backup in the
// backup folder offers "We found your data from {date}" on the first
// onboarding step; Restore brings it back through the normal merge, finishes
// onboarding and opens Today; Start fresh hides the card.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Ref;
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/providers/app_prefs_providers.dart';
import 'package:attendance_alamin/app/routes.dart';
import 'package:attendance_alamin/core/format/app_format.dart';
import 'package:attendance_alamin/core/format/lang.dart';
import 'package:attendance_alamin/core/settings/setting_keys.dart';
import 'package:attendance_alamin/core/time/center_time.dart';
import 'package:attendance_alamin/data/backup/backup_providers.dart';
import 'package:attendance_alamin/domain/sync/sync_models.dart';
import 'package:attendance_alamin/features/backup/controllers/backup_state.dart';
import 'package:attendance_alamin/features/backup/controllers/backup_text.dart';
import 'package:attendance_alamin/features/onboarding/ui/onboarding_screen.dart';
import 'package:attendance_alamin/l10n/generated/app_localizations.dart';

import '../../helpers/fixtures.dart';
import '../../helpers/pump_app.dart';
import '../backup/backup_test_support.dart';
import '../backup/fake_backup_folder.dart';

final AppLocalizations _bn = lookupAppLocalizations(const Locale('bn'));
const AppFormat _f = AppFormat(Lang.bn);
final int _at = DateTime.utc(2026, 11, 20, 15, 15).millisecondsSinceEpoch;

SeededFakes _empty() {
  final SeededFakes f = seedFakes(withAttendance: false, withPayments: false);
  f.store.subjects.clear();
  f.store.batches.clear();
  f.store.slots.clear();
  f.store.fees.clear();
  f.students.students.clear();
  f.enrollments.enrollments.clear();
  return f;
}

FakeBackupFolder _folderWithBackup() => FakeBackupFolder()
  ..put(
    'auto-backup-2026-11-20-2115.ambackup',
    encoded(snap(<String, List<RowMap>>{
      'students': <RowMap>[stu('nila', 'Nila'), stu('rahim', 'Rahim')],
      'batches': <RowMap>[row('b1', data: <String, Object?>{'name': 'ফিজিক্স এ'})],
    }, createdAtMs: _at)),
  );

List<Override> _overrides(SeededFakes f, MergingBackupRepository repo, FakeBackupFolder folder) => <Override>[
      ...f.overrides,
      initialPrefsProvider.overrideWithValue(const AppPrefs(
        lang: Lang.bn,
        themeMode: ThemeMode.system,
        reducedEffects: true,
        onboardingDone: false,
      )),
      backupRepositoryProvider.overrideWithValue(repo),
      backupFolderProvider.overrideWithValue(folder),
      backupAppVersionProvider.overrideWith((Ref ref) async => '1.1.0+9'),
    ];

GoRouter _router() {
  final GoRouter router = GoRouter(
    initialLocation: Routes.onboarding,
    routes: <RouteBase>[
      GoRoute(path: Routes.onboarding, builder: (_, __) => const OnboardingScreen()),
      GoRoute(
        path: Routes.today,
        builder: (_, __) => const BhorScaffold(body: Text('TODAY-PAGE')),
      ),
    ],
  );
  addTearDown(router.dispose);
  return router;
}

Widget _app(GoRouter r) => Router<Object>.withConfig(config: r);

Finder _key(String k) => find.byKey(Key(k));

void main() {
  testScreenMatrix(
    'Onboarding step 1 with the rescue card',
    () => _app(_router()),
    overrides: () => _overrides(_empty(), MergingBackupRepository(<String, List<RowMap>>{}), _folderWithBackup()),
    verify: (WidgetTester tester) async {
      await tester.pumpAndSettle();
      expect(_key('onb-rescue'), findsOneWidget);
      expect(_key('onb-primary'), findsOneWidget);
    },
  );

  testWidgets('empty install + backup found: Restore brings the data back and opens Today',
      (WidgetTester tester) async {
    final SeededFakes f = _empty();
    final MergingBackupRepository repo = MergingBackupRepository(<String, List<RowMap>>{});
    final FakeBackupFolder folder = _folderWithBackup();
    await pumpApp(tester, _app(_router()), overrides: _overrides(f, repo, folder));
    await tester.pumpAndSettle();

    final String when = backupWhenText(_bn, _f, CenterTime.dhaka, _at);
    expect(find.text(_bn.onbRescueTitle(when)), findsOneWidget);
    expect(find.text(_bn.onbRescueCounts(_f.number(2), _f.number(1), _f.number(0))), findsOneWidget);

    await tester.ensureVisible(_key('onb-rescue-restore'));
    await tester.tap(_key('onb-rescue-restore'));
    await tester.pumpAndSettle();

    expect(repo.byId('students', 'nila'), isNotNull);
    expect(repo.byId('batches', 'b1'), isNotNull);
    expect(await f.settings.get(SettingKeys.onboardingDone), isTrue);
    expect(find.text('TODAY-PAGE'), findsOneWidget);
  });

  testWidgets('Start fresh hides the card and onboarding goes on as usual', (WidgetTester tester) async {
    final MergingBackupRepository repo = MergingBackupRepository(<String, List<RowMap>>{});
    await pumpApp(tester, _app(_router()), overrides: _overrides(_empty(), repo, _folderWithBackup()));
    await tester.pumpAndSettle();
    expect(_key('onb-rescue'), findsOneWidget);

    await tester.ensureVisible(_key('onb-rescue-fresh'));
    await tester.tap(_key('onb-rescue-fresh'));
    await tester.pumpAndSettle();
    expect(_key('onb-rescue'), findsNothing);
    expect(repo.byId('students', 'nila'), isNull);
    expect(find.text(_bn.onbWelcomeTitle), findsOneWidget);
  });

  testWidgets('no card when this device already has data, or the folder is empty', (WidgetTester tester) async {
    final MergingBackupRepository withData = MergingBackupRepository(<String, List<RowMap>>{
      'students': <RowMap>[stu('sara', 'Sara')],
    });
    await pumpApp(tester, _app(_router()), overrides: _overrides(_empty(), withData, _folderWithBackup()));
    await tester.pumpAndSettle();
    expect(_key('onb-rescue'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpApp(tester, _app(_router()),
        overrides: _overrides(_empty(), MergingBackupRepository(<String, List<RowMap>>{}), FakeBackupFolder()));
    await tester.pumpAndSettle();
    expect(_key('onb-rescue'), findsNothing);
    expect(_key('onb-primary'), findsOneWidget);
  });
}
