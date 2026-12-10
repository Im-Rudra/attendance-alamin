// Automatic backups (v1.1 #9): once a day, a little after the app opens, and
// right after a restore or an app update that changed the database, the whole
// data is written as a normal `.ambackup` file to a folder the teacher can see
// (Windows: Documents\Hajira Khata\Backups). It never blocks the app: it runs
// in the background, and a failure is only logged and shown quietly in
// Settings > Backup. UI-free.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:attendance_alamin/core/time/center_time.dart';
import 'package:attendance_alamin/data/backup/backup_folder.dart';
import 'package:attendance_alamin/data/backup/backup_providers.dart';
import 'package:attendance_alamin/data/backup/backup_repository.dart';
import 'package:attendance_alamin/data/infra_providers.dart';
import 'package:attendance_alamin/data/repositories/local_meta_repository.dart';
import 'package:attendance_alamin/data/repositories/settings_providers.dart';
import 'package:attendance_alamin/domain/sync/snapshot_codec.dart';
import 'package:attendance_alamin/domain/sync/sync_models.dart';
import 'package:attendance_alamin/features/backup/controllers/auto_backup_policy.dart';
import 'package:attendance_alamin/features/backup/controllers/backup_state.dart';

/// Device-only `local_meta` keys of the automatic backups.
abstract final class AutoBackupMeta {
  /// `'false'` when the teacher turned automatic backups off (default on).
  static const String enabled = 'auto_backup_enabled';

  /// JSON of [AutoBackupStatus].
  static const String status = 'auto_backup_status';
}

/// What the last runs left behind (one JSON value in `local_meta`).
class AutoBackupStatus {
  const AutoBackupStatus({this.lastAtMs, this.lastFile, this.failedAtMs, this.error});

  factory AutoBackupStatus.decode(String? raw) {
    if (raw == null || raw.isEmpty) return const AutoBackupStatus();
    try {
      final Object? j = jsonDecode(raw);
      if (j is! Map<String, dynamic>) return const AutoBackupStatus();
      int? i(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
      String? s(Object? v) => v is String ? v : null;
      return AutoBackupStatus(
        lastAtMs: i(j['lastAt']),
        lastFile: s(j['file']),
        failedAtMs: i(j['failedAt']),
        error: s(j['error']),
      );
    } on Object {
      return const AutoBackupStatus();
    }
  }

  /// When the last automatic backup was written (epoch ms).
  final int? lastAtMs;
  final String? lastFile;

  /// When the last attempt failed, and why (a short technical text).
  final int? failedAtMs;
  final String? error;

  /// The most recent attempt failed.
  bool get lastFailed {
    final int? f = failedAtMs;
    if (f == null) return false;
    final int? ok = lastAtMs;
    return ok == null || f > ok;
  }

  String encode() => jsonEncode(<String, Object?>{
        'lastAt': lastAtMs,
        'file': lastFile,
        'failedAt': failedAtMs,
        'error': error,
      });
}

enum AutoBackupResult {
  /// A backup file was written.
  written,

  /// Today's backup already exists.
  notDue,

  /// The teacher turned automatic backups off.
  off,

  /// Nothing to keep yet (no student, batch or payment).
  empty,

  /// No file system (web).
  unsupported,

  /// Something went wrong; recorded in [AutoBackupStatus].
  failed,
}

/// One automatic backup file in the folder.
class AutoBackupItem {
  const AutoBackupItem({required this.name, required this.sizeBytes});

  final AutoBackupName name;
  final int sizeBytes;

  String get fileName => name.fileName;
}

class AutoBackupService {
  AutoBackupService(this._ref);

  final Ref _ref;
  Future<AutoBackupResult>? _running;

  LocalMetaRepository get _meta => _ref.read(localMetaRepositoryProvider);

  /// The app just opened: the daily backup when due, or at once after an app
  /// update migrated the database (its safety copy is newer than the last
  /// automatic backup).
  Future<AutoBackupResult> runAtStartup() async {
    bool force = false;
    try {
      final AutoBackupStatus status = await readStatus();
      final List<SafetyCopyInfo> copies = await _ref
          .read(backupRepositoryProvider)
          .watchSafetyCopies()
          .first
          .timeout(const Duration(seconds: 10));
      final int? last = status.lastAtMs;
      force = copies.any((SafetyCopyInfo c) =>
          c.reason == SafetyCopyReason.beforeMigration && last != null && c.createdAtMs > last);
    } on Object catch (e) {
      debugPrint('Automatic backup: could not read the safety copies: $e');
    }
    return run(force: force);
  }

  /// Writes an automatic backup when one is due ([force]: always, e.g. right
  /// after a restore). Never throws.
  Future<AutoBackupResult> run({bool force = false}) {
    final Future<AutoBackupResult>? running = _running;
    if (running != null) {
      // A forced run must see the data as it is now: queue it after the
      // running one.
      return force ? running.then((_) => run(force: true)) : running;
    }
    final Future<AutoBackupResult> next = _run(force: force);
    _running = next;
    return next.whenComplete(() {
      if (identical(_running, next)) _running = null;
    });
  }

  Future<AutoBackupStatus> readStatus() async {
    try {
      return AutoBackupStatus.decode(await _meta.getRaw(AutoBackupMeta.status));
    } on Object {
      return const AutoBackupStatus();
    }
  }

  Future<AutoBackupResult> _run({required bool force}) async {
    final BackupFolder? folder = _ref.read(backupFolderProvider);
    if (folder == null) return AutoBackupResult.unsupported;
    final CenterTime center = _ref.read(centerTimeProvider);
    final int nowMs = _ref.read(clockProvider).nowUtc().millisecondsSinceEpoch;
    AutoBackupStatus status = const AutoBackupStatus();
    try {
      if (await _meta.getRaw(AutoBackupMeta.enabled) == 'false') return AutoBackupResult.off;
      status = await readStatus();
      if (!force && !autoBackupDue(lastAtMs: status.lastAtMs, nowMs: nowMs, center: center)) {
        return AutoBackupResult.notDue;
      }
      final String version = await _ref.read(backupAppVersionProvider.future);
      final Snapshot snapshot = await _ref.read(backupRepositoryProvider).buildSnapshot(appVersion: version);
      if (!snapshotHasData(snapshot)) return AutoBackupResult.empty;
      final List<int> bytes = SnapshotCodec.encode(snapshot);
      final List<BackupFolderEntry> before = await folder.list();
      final Set<String> names = <String>{for (final BackupFolderEntry e in before) e.name};
      final String name = autoBackupFileName(snapshot.createdAtMs, center, taken: names);
      await folder.write(name, bytes);
      await _meta.setRaw(
        AutoBackupMeta.status,
        AutoBackupStatus(lastAtMs: nowMs, lastFile: name).encode(),
      );
      for (final String old in autoBackupsToDelete(<String>[...names, name])) {
        try {
          await folder.delete(old);
        } on Object catch (e) {
          debugPrint('Automatic backup: could not remove $old: $e');
        }
      }
      return AutoBackupResult.written;
    } on Object catch (e, st) {
      debugPrint('Automatic backup failed: $e\n$st');
      try {
        await _meta.setRaw(
          AutoBackupMeta.status,
          AutoBackupStatus(
            lastAtMs: status.lastAtMs,
            lastFile: status.lastFile,
            failedAtMs: nowMs,
            error: shortError(e),
          ).encode(),
        );
      } on Object {
        // Even the status could not be stored; the log line above is all.
      }
      return AutoBackupResult.failed;
    }
  }

  /// Turns automatic backups on or off; turning them on makes one right away
  /// when today's is missing.
  Future<void> setEnabled(bool on) async {
    await _meta.setRaw(AutoBackupMeta.enabled, on ? null : 'false');
    if (on) unawaited(run());
  }
}

/// A one-line reason for the settings row ("OS Error: Access is denied").
String shortError(Object e) {
  String t = e.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  for (final String p in <String>['Exception: ', 'FileSystemException: ', 'PathAccessException: ']) {
    if (t.startsWith(p)) t = t.substring(p.length);
  }
  return t.length > 160 ? '${t.substring(0, 157)}...' : t;
}

final autoBackupServiceProvider = Provider<AutoBackupService>(AutoBackupService.new);

/// Starts a forced automatic backup in the background (after a restore). Safe
/// to call anywhere; never throws.
void requestAutoBackupAfterRestore(Ref ref) {
  try {
    unawaited(ref.read(autoBackupServiceProvider).run(force: true));
  } on Object catch (e) {
    debugPrint('Automatic backup: could not start: $e');
  }
}

final autoBackupEnabledProvider = StreamProvider<bool>((Ref ref) => ref
    .watch(localMetaRepositoryProvider)
    .watchRaw(AutoBackupMeta.enabled)
    .map((String? v) => v != 'false'));

final autoBackupStatusProvider = StreamProvider<AutoBackupStatus>((Ref ref) => ref
    .watch(localMetaRepositoryProvider)
    .watchRaw(AutoBackupMeta.status)
    .map(AutoBackupStatus.decode));

/// The automatic backups in the folder, newest first (refreshed after every
/// run). Empty on the web or when the folder cannot be read.
final autoBackupFilesProvider = FutureProvider.autoDispose<List<AutoBackupItem>>((Ref ref) async {
  ref.watch(autoBackupStatusProvider);
  final BackupFolder? folder = ref.watch(backupFolderProvider);
  if (folder == null) return const <AutoBackupItem>[];
  final List<AutoBackupItem> items = <AutoBackupItem>[
    for (final BackupFolderEntry e in await folder.list())
      if (AutoBackupName.tryParse(e.name) case final AutoBackupName n) AutoBackupItem(name: n, sizeBytes: e.sizeBytes),
  ]..sort((AutoBackupItem a, AutoBackupItem b) => a.name.compareTo(b.name));
  return items;
});

/// The folder path shown under "Open backup folder"; null when unknown.
final autoBackupFolderPathProvider = FutureProvider.autoDispose<String?>((Ref ref) async {
  final BackupFolder? folder = ref.watch(backupFolderProvider);
  if (folder == null) return null;
  return folder.path();
});
