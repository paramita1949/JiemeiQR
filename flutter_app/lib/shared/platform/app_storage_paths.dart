import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:qrscan_flutter/shared/platform/platform_capabilities.dart';
import 'package:sqlite3/sqlite3.dart';

const _legacyRootFiles = {
  'ai_ocr_config.json',
  'cloud_auto_backup_state.json',
  'attendance_checkout_schedule.json',
  'attendance_notification_diagnostics.jsonl',
};

const _legacySupportFiles = [
  'search_preferences.json',
  'qr_preview_size.txt',
  'qr_preview_progress.json',
  'app_update_download_lines.json'
];

bool _knownLegacyBackup(String folder, String name) => switch (folder) {
      'backups' => name == '.backup_settings.json' ||
          RegExp(r'^jiemei-backup-[0-9-]+\.(sqlite|backup_info\.json|ai_ocr_config\.json)$')
              .hasMatch(name),
      'cloud_backups' => name == 'session.json' ||
          (name.startsWith('jiemei-cloud-') && name.endsWith('.jiemei')) ||
          RegExp(r'^attendance-.+-[0-9]{8}-[0-9]{6}\.json$').hasMatch(name),
      'attendance_backups' => name.startsWith('attendance-backup-') &&
          name.endsWith('.attendance.json'),
      _ => false,
    };

final _windowsDirectories = <String, Future<Directory>>{};

/// Android retains its path_provider directory; Windows owns Documents/JiemeiQR.
/// Existing injected persistence providers bypass this default as before.
Future<Directory> appDocumentsDirectory() async {
  if (isWindowsDesktop) {
    final override =
        windowsDataDirectoryOverride(Platform.environment['JIEMEI_DATA_DIR']);
    if (override != null) {
      // Isolated executable verification: do not even resolve Documents.
      await override.create(recursive: true);
      return override;
    }
  }
  final documents = await getApplicationDocumentsDirectory();
  if (!isWindowsDesktop) return documents;
  return _windowsDirectories.putIfAbsent(documents.path, () async {
    try {
      final target = Directory(p.join(documents.path, 'JiemeiQR'));
      await target.create(recursive: true);
      await _migrateKnownFiles(documents, target);
      return target;
    } catch (_) {
      _windowsDirectories.remove(documents.path);
      rethrow;
    }
  });
}

/// Unset means normal production behavior. Invalid overrides fail closed rather
/// than silently opening the user's database. No environment defaults are set.
@visibleForTesting
Directory? windowsDataDirectoryOverride(String? value) {
  if (value == null) return null;
  final path = value.trim();
  final qualified =
      RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(path) || path.startsWith(r'\\');
  if (!qualified || !p.windows.isAbsolute(path)) {
    throw ArgumentError.value(value, 'JIEMEI_DATA_DIR', '须为绝对目录');
  }
  return Directory(path);
}

/// Preserve Android support paths; isolate Windows preferences alongside data.
Future<Directory> appSupportDirectory() => isWindowsDesktop
    ? appDocumentsDirectory()
    : getApplicationSupportDirectory();

/// Only known legacy originals; main encrypts these in place for recovery.
/// No recursive scan, symbolic links, unknown user files or isolated overrides.
Future<List<File>> managedLegacySecurityFiles() async {
  if (!isWindowsDesktop) return [];
  if (windowsDataDirectoryOverride(Platform.environment['JIEMEI_DATA_DIR']) !=
      null) {
    return [];
  }
  final documents = await getApplicationDocumentsDirectory();
  final files = <File>[];
  final seen = <String>{};
  Future<void> add(File file) async {
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return;
    }
    final key = file.absolute.path.toLowerCase();
    if (seen.add(key)) files.add(file);
  }

  for (final name in [..._legacyRootFiles, 'jiemei.sqlite']) {
    await add(File(p.join(documents.path, name)));
  }
  for (final folder in ['backups', 'cloud_backups', 'attendance_backups']) {
    final directory = Directory(p.join(documents.path, folder));
    if (await FileSystemEntity.type(directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      continue;
    }
    await for (final entry in directory.list(followLinks: false)) {
      if (entry is File && _knownLegacyBackup(folder, p.basename(entry.path))) {
        await add(entry);
      }
    }
  }
  final support = await getApplicationSupportDirectory();
  if (await FileSystemEntity.type(support.path, followLinks: false) ==
      FileSystemEntityType.directory) {
    for (final name in _legacySupportFiles) {
      await add(File(p.join(support.path, name)));
    }
  }
  return files;
}

// Never move arbitrary user Documents, transient transfers or symbolic links.
// Keep the legacy copies for recovery; run with any old app process closed.
Future<void> _migrateKnownFiles(Directory source, Directory target) async {
  // Activated vaults own migration; never reintroduce legacy plaintext.
  if (await File(p.join(target.path, 'security', 'vault.json')).exists()) {
    return;
  }
  await migrateLegacyDatabase(File(p.join(source.path, 'jiemei.sqlite')),
      File(p.join(target.path, 'jiemei.sqlite')));
  for (final name in _legacyRootFiles) {
    await _copyAbsent(
        File(p.join(source.path, name)), File(p.join(target.path, name)));
  }
  for (final folder in ['backups', 'cloud_backups', 'attendance_backups']) {
    final old = Directory(p.join(source.path, folder));
    if (await FileSystemEntity.type(old.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      continue;
    }
    await for (final entity in old.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      final known = _knownLegacyBackup(folder, name);
      if (!known) continue;
      await _copyAbsent(entity, File(p.join(target.path, folder, name)));
    }
  }
  // These preferences formerly lived under path_provider's support directory.
  // Only these exact names migrate, and the isolated override never reaches here.
  final support = await getApplicationSupportDirectory();
  for (final name in _legacySupportFiles) {
    await _copyAbsent(
        File(p.join(support.path, name)), File(p.join(target.path, name)));
  }
}

/// SQLite reads a consistent snapshot, including committed WAL contents. Never
/// copy WAL/SHM/journal files or open the source as a new writable database.
@visibleForTesting
Future<void> migrateLegacyDatabase(File source, File target) async {
  final lock = File('${target.path}.migration.lock');
  var ownsLock = false;
  Directory? temporary;
  try {
    await target.parent.create(recursive: true);
    try {
      await lock.create(exclusive: true);
      ownsLock = true;
    } on FileSystemException catch (error) {
      throw StateError(
          '无法取得数据库迁移锁（${lock.path}），可能已有迁移或遗留锁。请退出所有旧程序并确认无迁移运行后人工检查；不会自动删除他人的锁。原因：$error');
    }
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      return;
    }
    final sourceType =
        await FileSystemEntity.type(source.path, followLinks: false);
    if (sourceType == FileSystemEntityType.notFound) {
      for (final suffix in ['-wal', '-shm', '-journal']) {
        if (await FileSystemEntity.type(source.path + suffix,
                followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw StateError('旧数据库主文件缺失，请退出旧程序并从备份恢复；不会创建空数据库。');
        }
      }
      return; // Genuine first run, no legacy database or orphan sidecars.
    }
    if (sourceType != FileSystemEntityType.file || await source.length() < 16) {
      throw const FormatException('旧数据库不是有效的 SQLite 文件');
    }
    // Same-volume temporary file: the final rename publishes complete bytes.
    temporary = await target.parent.createTemp('.jiemei-migration-');
    final snapshot = File(p.join(temporary.path, 'snapshot.sqlite'));
    final database = sqlite3.open(source.path, mode: OpenMode.readOnly);
    try {
      database.execute('PRAGMA busy_timeout = 5000');
      database.execute('VACUUM INTO ?', [snapshot.path]);
    } finally {
      database.close();
    }
    // Recheck while holding our interprocess lock. Never create/stream target
    // bytes: readers must only see the closed, complete VACUUM snapshot.
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      return;
    }
    await snapshot.rename(target.path);
  } catch (error) {
    throw StateError(
        '旧数据库迁移失败：请退出旧程序，保留原数据库及其 WAL，使用旧程序导出备份后恢复；不会创建空数据库。原因：$error');
  } finally {
    try {
      await temporary?.delete(recursive: true);
    } finally {
      if (ownsLock) {
        await lock.delete();
      }
    }
  }
}

Future<void> _copyAbsent(File source, File target) async {
  if (await FileSystemEntity.type(source.path, followLinks: false) !=
      FileSystemEntityType.file) {
    return;
  }
  if (await FileSystemEntity.type(target.path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    return;
  }
  await target.parent.create(recursive: true);
  try {
    // Exclusive creation also protects against concurrent startup/isolate copies.
    await target.create(exclusive: true);
  } on FileSystemException {
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      return;
    }
    rethrow;
  }
  try {
    final sink = target.openWrite();
    try {
      await sink.addStream(source.openRead());
    } finally {
      await sink.close();
    }
  } catch (_) {
    await target.delete(); // Only our incomplete, exclusively-created copy.
    rethrow;
  }
}
