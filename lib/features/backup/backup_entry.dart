// Public surface of the backup feature (plan section 1 #32). Signatures frozen
// by M5-A; bodies by M9-A.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:attendance_alamin/app/routes.dart';
import 'package:attendance_alamin/features/backup/controllers/auto_backup.dart';
import 'package:attendance_alamin/features/backup/controllers/backup_state.dart';
import 'package:attendance_alamin/features/backup/widgets/export_sheet.dart';

export 'package:attendance_alamin/features/backup/widgets/backup_section.dart'
    show BackupSection, showSafetyCopiesPanel;

/// How long after the app opens the daily automatic backup starts, so it never
/// competes with the first screen.
const Duration kAutoBackupStartDelay = Duration(seconds: 8);

/// App start (bootstrap): runs the automatic backup in the background a few
/// seconds later — once a day, or at once after an update migrated the data.
/// Never blocks and never throws; the web has no backup folder.
void scheduleStartupAutoBackup(ProviderContainer container, {Duration delay = kAutoBackupStartDelay}) {
  if (kIsWeb) return;
  Timer(delay, () {
    try {
      container.read(autoBackupServiceProvider).runAtStartup().then(
            (AutoBackupResult r) => debugPrint('Automatic backup at start: ${r.name}'),
            onError: (Object e) => debugPrint('Automatic backup at start failed: $e'),
          );
    } on Object catch (e) {
      debugPrint('Automatic backup at start failed: $e');
    }
  });
}

/// One-tap export: build the snapshot, save or share the file.
Future<void> runExportBackup(BuildContext context) => showExportSheet(context);

/// Pick a backup file and open the review screen.
///
/// Nothing happens when the picker is cancelled. A bad file still opens the
/// review screen, which explains the problem and offers another file.
Future<void> runImportBackup(BuildContext context) async {
  final ProviderContainer container = ProviderScope.containerOf(context, listen: false);
  final ImportController controller = container.read(importControllerProvider.notifier);
  final bool picked = await controller.pickAndPreview();
  if (!picked || !context.mounted) return;
  await _openReview(context, controller);
}

/// Restore from an automatic backup: reads it with [load] and opens the same
/// review screen as a picked file (change summary, safety copy, undo).
Future<void> runImportBackupFrom(BuildContext context, Future<Uint8List> Function() load) async {
  final ProviderContainer container = ProviderScope.containerOf(context, listen: false);
  final ImportController controller = container.read(importControllerProvider.notifier);
  await controller.previewFrom(load);
  if (!context.mounted) return;
  await _openReview(context, controller);
}

Future<void> _openReview(BuildContext context, ImportController controller) async {
  try {
    await context.push<void>(Routes.moreBackupReview);
  } finally {
    // The big snapshot must not outlive the review.
    try {
      controller.reset();
    } on Object {
      // The app is shutting down; nothing to clean up.
    }
  }
}
