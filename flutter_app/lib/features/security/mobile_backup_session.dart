import 'dart:io';
import 'dart:typed_data';

import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:sodium/sodium_sumo.dart' show SecureKey;

/// Mobile has no account, password, license or local-data lock. This adapter
/// retains the shared encrypted backup/transfer protocol, not desktop login.
class MobileBackupSession extends VaultSession {
  MobileBackupSession(
      {required super.crypto,
      required super.root,
      required super.databasePath});

  SecureKey? _databaseKey;

  @override
  bool get configured => _databaseKey != null;
  @override
  bool get isUnlocked => _databaseKey != null;
  @override
  String get backupCode => throw UnsupportedError('手机版应用内置备份加密不使用恢复码');

  @override
  Future<void> load() async {
    if (_databaseKey != null) return;
    // Never overwrite a previous password-encrypted vault or silently create
    // an empty replacement database. Its key cannot be guessed or discarded.
    for (final suffix in ['', '.bak', '.writing']) {
      if (await File('${metadataFile.path}$suffix').exists()) {
        throw StateError('检测到旧版密码加密资料，请保留原资料并联系商家恢复');
      }
    }
    await root.create(recursive: true);
    final path = File(databasePath);
    final preserved = File('$databasePath.plaintext-preserved');
    final keyFile = File('${metadataFile.parent.path}/mobile-sqlcipher.key');
    // A key and its database live in the OS app-private storage, never in a
    // portable backup. Serialize first-run provisioning across Dart engines.
    await keyFile.parent.create(recursive: true);
    final handle =
        await File('${keyFile.path}.lock').open(mode: FileMode.append);
    try {
      await handle.lock(FileLock.blockingExclusive);
      if (!await path.exists() && await preserved.exists()) {
        await preserved.rename(databasePath);
      }
      if (!await keyFile.exists()) {
        if (await path.exists() &&
            await path.length() != 0 &&
            !_isPlain(path)) {
          throw StateError('本机数据库密钥不存在，原文件未改动');
        }
        final temp = await keyFile.parent.createTemp('mobile-db-key-');
        final random = crypto.sodium.randombytes.buf(32);
        try {
          final staged = File('${temp.path}/key');
          await staged.writeAsBytes(random, flush: true);
          await staged.rename(keyFile.path);
        } finally {
          random.fillRange(0, random.length, 0);
          await temp.delete(recursive: true);
        }
      }
      if (await keyFile.length() != 32) {
        throw StateError('本机数据库密钥文件不完整，原文件未改动');
      }
      final raw = await keyFile.readAsBytes();
      try {
        _databaseKey = crypto.sodium.secureCopy(raw);
      } finally {
        raw.fillRange(0, raw.length, 0);
      }
      if (await path.exists() && await path.length() != 0) {
        if (_isPlain(path)) {
          _encryptExistingDatabase(path);
        } else {
          final verified = openDatabase(databasePath, readOnly: true);
          verified.close();
          if (await preserved.exists()) await preserved.delete();
        }
      }
    } catch (_) {
      _databaseKey?.dispose();
      _databaseKey = null;
      rethrow;
    } finally {
      await handle.close();
    }
  }

  @override
  void requireUnlocked() {
    if (_databaseKey == null) throw StateError('备份服务尚未初始化');
  }

  @override
  T withKey<T>(T Function(SecureKey key) action) {
    requireUnlocked();
    return action(_databaseKey!);
  }

  @override
  Database openDatabase(String path, {bool readOnly = false}) =>
      withKey((key) => CipherDatabase.open(path, key, readOnly: readOnly));

  bool _isPlain(File file) {
    final handle = file.openSync();
    try {
      return PortableBackup.isPlainSqlite(handle.readSync(16));
    } finally {
      handle.closeSync();
    }
  }

  void _encryptExistingDatabase(File file) {
    final key = _databaseKey!;
    final temporary = file.parent.createTempSync('.jiemei-mobile-upgrade-');
    final staged = File('${temporary.path}/encrypted.sqlite');
    final original = File('${file.path}.plaintext-preserved');
    Database? source;
    try {
      if (original.existsSync()) {
        throw StateError('发现未完成的数据库加密切换，保留原数据并停止启动');
      }
      source = sqlite3.open(file.path);
      // Ensure any committed WAL content is folded into the original before it moves.
      final checkpoint = source.select('PRAGMA wal_checkpoint(TRUNCATE)').first;
      if (checkpoint['busy'] != 0) throw StateError('数据库正在使用，未切换加密');
      CipherDatabase.exportSnapshot(source, staged.path, key);
      final verify = CipherDatabase.open(staged.path, key, readOnly: true);
      try {
        if (verify.select('PRAGMA integrity_check').first.values.first !=
            'ok') {
          throw StateError('数据库加密校验失败，原数据未替换');
        }
      } finally {
        verify.close();
      }
      source.close();
      source = null;
      file.renameSync(original.path);
      try {
        staged.renameSync(file.path);
      } catch (_) {
        original.renameSync(file.path);
        rethrow;
      }
      final active = CipherDatabase.open(file.path, key, readOnly: true);
      active.close();
      original.deleteSync();
    } catch (_) {
      try {
        source?.close();
      } catch (_) {}
      rethrow;
    } finally {
      temporary.deleteSync(recursive: true);
    }
  }

  /// Decode an authenticated snapshot into the shared SQLCipher database.
  void exportLocalSnapshot(Database source, String path) {
    requireUnlocked();
    if (File(path).existsSync()) throw StateError('拒绝覆盖现有资料');
    withKey((key) => CipherDatabase.exportSnapshot(source, path, key));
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
    _databaseKey?.dispose();
    _databaseKey = null;
    await super.dispose();
  }
}
