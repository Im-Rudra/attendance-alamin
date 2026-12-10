/// Platform [BackupFolder] of the automatic backups: `createBackupFolder()`.
/// Native (Windows, Android): `dart:io` files; web: none (null).
library;

export 'package:attendance_alamin/data/db/connection/backup_folder_native.dart'
    if (dart.library.js_interop) 'package:attendance_alamin/data/db/connection/backup_folder_web.dart';
