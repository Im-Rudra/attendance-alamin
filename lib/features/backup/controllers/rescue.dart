// First-run rescue (v1.1 #9): when the app starts with an empty database but
// the backup folder still holds a backup with data (the app was removed and
// installed again, or the database was lost), onboarding offers to bring that
// data back. The restore is the usual merge apply, so it keeps a safety copy
// first. UI-free.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:attendance_alamin/data/backup/backup_folder.dart';
import 'package:attendance_alamin/data/backup/backup_providers.dart';
import 'package:attendance_alamin/data/backup/backup_repository.dart';
import 'package:attendance_alamin/domain/sync/snapshot_codec.dart';
import 'package:attendance_alamin/domain/sync/sync_models.dart';
import 'package:attendance_alamin/features/backup/controllers/auto_backup_policy.dart';

/// How many of the newest files are tried before giving up (a damaged file is
/// skipped).
const int kRescueFilesTried = 5;

/// A backup worth offering on an empty start.
class RescueCandidate {
  const RescueCandidate({required this.fileName, required this.snapshot});

  final String fileName;
  final Snapshot snapshot;

  int get createdAtMs => snapshot.createdAtMs;
  int get students => liveRows(snapshot, 'students');
  int get batches => liveRows(snapshot, 'batches');
  int get payments => liveRows(snapshot, 'payments');
}

/// The newest readable backup with data in [folder] when [current] (this
/// device's data) is empty; null otherwise. Files are tried newest first
/// (by modification time), at most [kRescueFilesTried].
Future<RescueCandidate?> findRescueCandidate({required Snapshot current, required BackupFolder folder}) async {
  if (snapshotHasData(current)) return null;
  final List<BackupFolderEntry> entries = <BackupFolderEntry>[...await folder.list()];
  entries.sort((BackupFolderEntry a, BackupFolderEntry b) {
    final int byTime = b.modifiedMs.compareTo(a.modifiedMs);
    return byTime != 0 ? byTime : b.name.compareTo(a.name);
  });
  for (final BackupFolderEntry e in entries.take(kRescueFilesTried)) {
    try {
      final Snapshot s = SnapshotCodec.decode(await folder.read(e.name));
      if (snapshotHasData(s)) return RescueCandidate(fileName: e.name, snapshot: s);
    } on Object {
      // Damaged or unreadable: try the next one.
    }
  }
  return null;
}

/// Null on the web, when this device already has data, or when the folder
/// holds no usable backup. Any failure reads as "nothing to offer".
final rescueCandidateProvider = FutureProvider.autoDispose<RescueCandidate?>((Ref ref) async {
  final BackupFolder? folder = ref.watch(backupFolderProvider);
  if (folder == null) return null;
  try {
    final Snapshot current = await ref.watch(backupRepositoryProvider).buildSnapshot(appVersion: 'rescue-check');
    return await findRescueCandidate(current: current, folder: folder);
  } on Object {
    return null;
  }
});

/// Brings [candidate]'s data back through the normal merge (preview, then
/// apply with its safety copy). Returns the rows written. Throws the
/// repository's `AppException`s.
Future<int> applyRescue(BackupRepository repo, RescueCandidate candidate) async {
  final ChangeSummary summary = await repo.preview(candidate.snapshot);
  if (summary.isEmpty) return 0;
  final ApplyOutcome outcome = await repo.apply(candidate.snapshot, summary);
  return outcome.applied;
}
