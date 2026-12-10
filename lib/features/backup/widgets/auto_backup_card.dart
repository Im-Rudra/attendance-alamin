// Settings > Backup: the automatic backups (v1.1 #9). A switch (on by
// default) with a quiet status line ("Last automatic backup: ..." or why the
// last one failed), "Open backup folder" on desktop, and the list of the
// automatic backups, each with a Restore that opens the usual review screen.

import 'dart:async';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/l10n/l10n_x.dart';
import 'package:attendance_alamin/core/format/app_format.dart';
import 'package:attendance_alamin/core/time/center_time.dart';
import 'package:attendance_alamin/data/backup/backup_folder.dart';
import 'package:attendance_alamin/data/backup/backup_providers.dart';
import 'package:attendance_alamin/data/infra_providers.dart';
import 'package:attendance_alamin/features/backup/backup_entry.dart';
import 'package:attendance_alamin/features/backup/controllers/auto_backup.dart';
import 'package:attendance_alamin/features/backup/controllers/auto_backup_policy.dart';
import 'package:attendance_alamin/features/backup/controllers/backup_text.dart';
import 'package:attendance_alamin/features/settings/widgets/setting_widgets.dart';
import 'package:attendance_alamin/l10n/generated/app_localizations.dart';

/// "১৮ নভেম্বর ২০২৬, রাত ৯:১৫" of an automatic backup, from its file name.
String autoBackupWhenText(AppLocalizations l10n, AppFormat fmt, AutoBackupName n) =>
    l10n.backupSafetyWhen(fmt.date(n.date), fmt.time(n.minuteOfDay));

class AutoBackupCard extends ConsumerWidget {
  const AutoBackupCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final BackupFolder? folder = ref.watch(backupFolderProvider);
    // The web keeps no files: nothing to show.
    if (folder == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final AppFormat fmt = context.fmt;
    final CenterTime center = ref.watch(centerTimeProvider);
    final bool enabled = ref.watch(autoBackupEnabledProvider).value ?? true;
    final AutoBackupStatus status = ref.watch(autoBackupStatusProvider).value ?? const AutoBackupStatus();
    final List<AutoBackupItem> items = ref.watch(autoBackupFilesProvider).value ?? const <AutoBackupItem>[];
    final String? path = ref.watch(autoBackupFolderPathProvider).value;
    final bool android = defaultTargetPlatform == TargetPlatform.android;

    final String statusText;
    if (!enabled) {
      statusText = l10n.backupAutoOff;
    } else if (status.lastFailed) {
      statusText = l10n.backupAutoFailed(
        backupWhenText(l10n, fmt, center, status.failedAtMs!),
        status.error ?? '',
      );
    } else if (status.lastAtMs != null) {
      statusText = l10n.backupAutoLast(backupWhenText(l10n, fmt, center, status.lastAtMs!));
    } else {
      statusText = l10n.backupAutoNever;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SettingsCard(children: <Widget>[
          SettingSwitchRow(
            key: const Key('backup-auto-toggle'),
            icon: BhorIcons.refresh,
            title: l10n.backupAutoTitle,
            subtitle: statusText,
            value: enabled,
            onChanged: (bool on) => unawaited(ref.read(autoBackupServiceProvider).setEnabled(on)),
          ),
          if (folder.canOpen)
            SettingRow(
              key: const Key('backup-auto-open'),
              icon: BhorIcons.archive,
              title: l10n.backupAutoOpenFolder,
              value: path,
              onTap: () async {
                final bool ok = await folder.open();
                if (!ok && context.mounted) {
                  BhorToast.show(context, message: l10n.backupAutoOpenFailed, tone: BhorTone.danger);
                }
              },
            ),
        ]),
        const SizedBox(height: BhorSpace.s12),
        _AutoBackupList(items: items, folder: folder, android: android),
      ],
    );
  }
}

class _AutoBackupList extends ConsumerWidget {
  const _AutoBackupList({required this.items, required this.folder, required this.android});

  final List<AutoBackupItem> items;
  final BackupFolder folder;
  final bool android;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final AppFormat fmt = context.fmt;
    final BhorThemeData b = context.bhor;
    return BhorCard(
      key: const Key('backup-auto-list'),
      padding: const EdgeInsets.fromLTRB(BhorSpace.s16, BhorSpace.s16, BhorSpace.s16, BhorSpace.s8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(l10n.backupAutoListTitle, style: b.type.heading),
          const SizedBox(height: BhorSpace.s4),
          Text(
            l10n.backupAutoListBody(fmt.number(kAutoBackupsKept)),
            style: b.type.body.copyWith(color: b.colors.text2),
          ),
          if (android) ...<Widget>[
            const SizedBox(height: BhorSpace.s8),
            Text(
              l10n.backupAutoAndroidNote,
              key: const Key('backup-auto-android-note'),
              style: b.type.meta,
            ),
          ],
          const SizedBox(height: BhorSpace.s8),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: BhorSpace.s12),
              child: Text(
                l10n.backupAutoListEmpty,
                key: const Key('backup-auto-empty'),
                style: b.type.body.copyWith(color: b.colors.text2),
              ),
            )
          else
            for (int i = 0; i < items.length; i++) ...<Widget>[
              if (i > 0) Container(height: 1, color: b.colors.line),
              _AutoBackupRow(item: items[i], folder: folder),
            ],
        ],
      ),
    );
  }
}

class _AutoBackupRow extends StatelessWidget {
  const _AutoBackupRow({required this.item, required this.folder});

  final AutoBackupItem item;
  final BackupFolder folder;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final AppFormat fmt = context.fmt;
    final BhorThemeData b = context.bhor;
    final int kb = (item.sizeBytes + 1023) ~/ 1024;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: BhorSpace.s8),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(autoBackupWhenText(l10n, fmt, item.name), style: b.type.body),
                  Text(l10n.backupAutoSize(fmt.number(kb)), style: b.type.meta),
                ],
              ),
            ),
            const SizedBox(width: BhorSpace.s8),
            BhorButton(
              key: Key('backup-auto-restore-${item.fileName}'),
              variant: BhorButtonVariant.secondary,
              label: l10n.backupAutoRestore,
              onPressed: () => runImportBackupFrom(context, () => folder.read(item.fileName)),
            ),
          ],
        ),
      ),
    );
  }
}
