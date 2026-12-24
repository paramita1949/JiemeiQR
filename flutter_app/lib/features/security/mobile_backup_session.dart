import 'dart:io';
import 'dart:typed_data';

import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

/// Mobile has no account, password, license or local-data lock. This adapter
/// retains the shared encrypted backup/transfer protocol, not desktop login.
class MobileBackupSession extends VaultSession {
  MobileBackupSession(
      {required super.crypto,
      required super.root,
      required super.databasePath});

  String? _backupCode;
  bool _ready = false;

  @override
  bool get configured => _ready;
  @override
  bool get isUnlocked => _ready;
  @override
  String get backupCode {
    requireUnlocked();
    return _backupCode!;
  }

  @override
  Future<void> load() async {
    // Never overwrite a previous password-encrypted vault or silently create
    // an empty replacement database. Its key cannot be guessed or discarded.
    for (final suffix in ['', '.bak', '.writing']) {
      if (await File('${metadataFile.path}$suffix').exists()) {
        throw StateError('检测到旧版密码加密资料，请保留原资料并联系商家恢复');
      }
    }
    await root.create(recursive: true);
    final file = File(p.join(root.path, 'security', 'mobile-backup-code.txt'));
    if (await file.exists()) {
      final code = (await file.readAsString()).trim();
      if (!RegExp(r'^[0-9A-F]{32}$').hasMatch(code)) {
        throw StateError('备份恢复码损坏，请保留资料');
      }
      _backupCode = code;
    } else {
      final code = crypto.recoveryCode();
      await file.parent.create(recursive: true);
      final stage = File('${file.path}.writing');
      await stage.writeAsString(code, flush: true);
      await stage.rename(file.path);
      _backupCode = code;
    }
    _ready = true;
  }

  @override
  void requireUnlocked() {
    if (!_ready) throw StateError('备份服务尚未初始化');
  }

  @override
  Database openDatabase(String path, {bool readOnly = false}) {
    requireUnlocked();
    final file = File(path);
    if (file.existsSync() && file.lengthSync() != 0) {
      final handle = file.openSync();
      try {
        if (!PortableBackup.isPlainSqlite(handle.readSync(16))) {
          throw StateError('检测到旧版加密资料库，请保留资料');
        }
      } finally {
        handle.closeSync();
      }
    }
    return sqlite3.open(path,
        mode: readOnly ? OpenMode.readOnly : OpenMode.readWriteCreate);
  }

  /// Decode a verified incoming snapshot into normal mobile SQLite. Only the
  /// outgoing snapshot is encrypted; the phone database does not require login.
  void exportLocalSnapshot(Database source, String path) {
    requireUnlocked();
    if (File(path).existsSync()) throw StateError('拒绝覆盖现有资料');
    final schema =
        source.select('PRAGMA user_version').first.values.first as int;
    var attached = false;
    try {
      source.execute("ATTACH DATABASE ? AS mobile_import KEY ''", [path]);
      attached = true;
      source.select("SELECT sqlcipher_export('mobile_import')");
      source.execute('PRAGMA mobile_import.user_version = $schema');
    } finally {
      if (attached) source.execute('DETACH DATABASE mobile_import');
    }
    final check = openDatabase(path, readOnly: true);
    try {
      if (check.select('PRAGMA integrity_check').first.values.first != 'ok') {
        throw StateError('导入资料完整性检查失败');
      }
    } finally {
      check.close();
    }
  }

  @override
  Future<Uint8List> readBytes(File file) async {
    requireUnlocked();
    final bytes = await file.readAsBytes();
    if (VaultSession.isEncryptedFile(bytes)) {
      throw StateError('旧版本机加密文件需要恢复，不能当作普通文件读取');
    }
    return bytes;
  }

  @override
  Future<void> writeBytes(File file, Uint8List bytes) async {
    requireUnlocked();
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
  }

  @override
  Future<void> lock() async {} // No mobile login or background relock.

  @override
  Future<void> dispose() async {
    _ready = false;
    _backupCode = null;
    await super.dispose();
  }
}
