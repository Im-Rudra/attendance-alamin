import 'dart:typed_data';

/// The user-visible folder that automatic backups are written to (v1.1 #9).
/// Web-safe interface; the `dart:io` implementation lives in
/// `data/db/connection/backup_folder_native.dart` (the only place `dart:io`
/// is allowed), the web has none (`createBackupFolder()` returns null).
///
/// - Windows: `Documents\Hajira Khata\Backups` (the real Documents known
///   folder, also when OneDrive moved it). It survives an uninstall.
/// - Android: the app-specific external files folder
///   (`Android/data/<package>/files/Backups`). Android removes it when the
///   app is uninstalled, so there it only protects against a broken database.
abstract interface class BackupFolder {
  /// Absolute folder path (created on first use). Throws when the platform
  /// gives no folder or it cannot be created.
  Future<String> path();

  /// Every `*.ambackup` file directly in the folder (any order).
  Future<List<BackupFolderEntry>> list();

  /// Writes [bytes] as [name] (via a temporary file, so a crash never leaves
  /// a half-written backup under the real name).
  Future<void> write(String name, List<int> bytes);

  Future<Uint8List> read(String name);

  Future<void> delete(String name);

  /// Whether [open] can show the folder (desktop file manager).
  bool get canOpen;

  /// Opens the folder in the file manager. False when it could not.
  Future<bool> open();
}

class BackupFolderEntry {
  const BackupFolderEntry({required this.name, required this.sizeBytes, required this.modifiedMs});

  final String name;
  final int sizeBytes;

  /// Last-modified time, epoch ms (UTC).
  final int modifiedMs;
}
