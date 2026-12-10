// An in-memory BackupFolder for the automatic-backup and rescue tests.

import 'dart:typed_data';

import 'package:attendance_alamin/data/backup/backup_folder.dart';

class FakeBackupFolder implements BackupFolder {
  FakeBackupFolder({this.canOpen = true});

  final Map<String, Uint8List> files = <String, Uint8List>{};
  final Map<String, int> modified = <String, int>{};
  int _tick = 1000;

  /// Thrown by [write] / [list] when set.
  Object? writeError;
  Object? listError;

  int opened = 0;
  bool openResult = true;

  @override
  final bool canOpen;

  /// Adds a file as if it was already in the folder (newer than the ones
  /// before it unless [modifiedMs] says otherwise).
  void put(String name, List<int> bytes, {int? modifiedMs}) {
    files[name] = Uint8List.fromList(bytes);
    modified[name] = modifiedMs ?? ++_tick;
  }

  @override
  Future<String> path() async => r'C:\Users\Teacher\Documents\Hajira Khata\Backups';

  @override
  Future<List<BackupFolderEntry>> list() async {
    final Object? e = listError;
    if (e != null) throw e;
    return <BackupFolderEntry>[
      for (final MapEntry<String, Uint8List> f in files.entries)
        BackupFolderEntry(name: f.key, sizeBytes: f.value.length, modifiedMs: modified[f.key] ?? 0),
    ];
  }

  @override
  Future<void> write(String name, List<int> bytes) async {
    final Object? e = writeError;
    if (e != null) throw e;
    put(name, bytes);
  }

  @override
  Future<Uint8List> read(String name) async {
    final Uint8List? b = files[name];
    if (b == null) throw StateError('no file $name');
    return b;
  }

  @override
  Future<void> delete(String name) async {
    files.remove(name);
    modified.remove(name);
  }

  @override
  Future<bool> open() async {
    opened++;
    return openResult;
  }
}
