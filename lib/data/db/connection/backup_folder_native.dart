import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'package:attendance_alamin/data/backup/backup_folder.dart';

/// The automatic-backup folder on this device (see [BackupFolder]).
BackupFolder? createBackupFolder() => const _IoBackupFolder();

class _IoBackupFolder implements BackupFolder {
  const _IoBackupFolder();

  static const String _ext = '.ambackup';

  /// Windows: `Documents\Hajira Khata\Backups` (path_provider resolves the
  /// Documents known folder, so a OneDrive-redirected Documents works).
  /// Android: `<app-specific external files>/Backups`, else the app's own
  /// documents folder. Elsewhere: `Documents/Hajira Khata/Backups`.
  Future<Directory> _dir() async {
    final String sep = Platform.pathSeparator;
    Directory base;
    String sub;
    if (Platform.isAndroid) {
      base = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
      sub = 'Backups';
    } else {
      base = await getApplicationDocumentsDirectory();
      sub = 'Hajira Khata${sep}Backups';
    }
    final Directory dir = Directory('${base.path}$sep$sub');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  File _file(Directory dir, String name) {
    // Only plain file names: never a path that leaves the folder.
    if (name.isEmpty || name.contains('/') || name.contains(r'\') || name.contains('..')) {
      throw ArgumentError.value(name, 'name', 'not a plain backup file name');
    }
    return File('${dir.path}${Platform.pathSeparator}$name');
  }

  @override
  Future<String> path() async => (await _dir()).path;

  @override
  Future<List<BackupFolderEntry>> list() async {
    final Directory dir = await _dir();
    final List<BackupFolderEntry> out = <BackupFolderEntry>[];
    await for (final FileSystemEntity e in dir.list(followLinks: false)) {
      if (e is! File) continue;
      final String name = e.path.substring(e.path.lastIndexOf(Platform.pathSeparator) + 1);
      if (!name.toLowerCase().endsWith(_ext)) continue;
      try {
        final FileStat st = await e.stat();
        out.add(BackupFolderEntry(
          name: name,
          sizeBytes: st.size,
          modifiedMs: st.modified.toUtc().millisecondsSinceEpoch,
        ));
      } on FileSystemException {
        // Removed while listing: skip it.
      }
    }
    return out;
  }

  @override
  Future<void> write(String name, List<int> bytes) async {
    final Directory dir = await _dir();
    final File target = _file(dir, name);
    final File tmp = _file(dir, '$name.part');
    await tmp.writeAsBytes(bytes, flush: true);
    if (await target.exists()) await target.delete();
    await tmp.rename(target.path);
  }

  @override
  Future<Uint8List> read(String name) async => _file(await _dir(), name).readAsBytes();

  @override
  Future<void> delete(String name) async {
    final File f = _file(await _dir(), name);
    if (await f.exists()) await f.delete();
  }

  @override
  bool get canOpen => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  @override
  Future<bool> open() async {
    if (!canOpen) return false;
    try {
      final String p = await path();
      final String cmd = Platform.isWindows ? 'explorer.exe' : (Platform.isMacOS ? 'open' : 'xdg-open');
      // explorer.exe exits with 1 even when it opened the folder.
      await Process.start(cmd, <String>[p], mode: ProcessStartMode.detached);
      return true;
    } on Object {
      return false;
    }
  }
}
