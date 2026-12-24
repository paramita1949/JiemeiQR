import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:sodium/sodium_sumo.dart';
import 'package:sqlite3/sqlite3.dart';
import 'cipher_database.dart';
import 'native_crypto.dart';
import 'secure_backup_codec.dart';
import 'vault_keys.dart';

/// 两端生产安全会话。所有连接/文件在锁定后拒绝访问，导入不替换本机身份。
class VaultSession {
  VaultSession({
    required this.crypto,
    required this.root,
    required this.databasePath,
    this.beforeUnlock,
    this.validateAccess,
    this.additionalRoots = const [],
    this.legacyFiles = const [],
  });
  static VaultSession? active;
  final NativeCrypto crypto;
  final Directory root;
  final String databasePath;
  final Future<void> Function(String subject)? beforeUnlock;
  final void Function(String subject)? validateAccess;
  final List<Directory> additionalRoots;
  final List<File> legacyFiles;
  final _events = StreamController<void>.broadcast(sync: true);
  Stream<void> get changes => _events.stream;
  final _connections = <Database>[];
  SecureKey? _master;
  Map<String, dynamic>? _metadata;
  String subjectId = '';
  String vaultId = '';
  String? error;
  String? recoveryCodeOnSetup;
  String? backupCodeOnSetup;
  int generation = 0;
  bool _locking = false;
  Timer? _expiryWatch;
  bool get configured => _metadata != null;
  bool get isUnlocked => _master != null && !_locking;
  File get metadataFile => File(p.join(root.path, 'security', 'vault.json'));
  void _changed() {
    if (isUnlocked && validateAccess != null && _expiryWatch == null) {
      _expiryWatch = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!isUnlocked) return;
        try {
          validateAccess?.call(subjectId);
        } catch (e) {
          error = e.toString();
          unawaited(lock());
        }
      });
    }
    if (!_events.isClosed) {
      _events.add(null);
    }
  }

  Future<void> load() async {
    await root.create(recursive: true);
    // Metadata renames must be recoverable after a crash. Never interpret a
    // flushed password envelope as a fresh installation and replace its key.
    if (!await metadataFile.exists()) {
      for (final suffix in ['.bak', '.writing']) {
        final pending = File('${metadataFile.path}$suffix');
        final type = await FileSystemEntity.type(
          pending.path,
          followLinks: false,
        );
        if (type == FileSystemEntityType.notFound) continue;
        if (type != FileSystemEntityType.file) {
          error = '本机密钥恢复文件无效，请保留资料并联系商家';
          _changed();
          return;
        }
        await pending.rename(metadataFile.path);
        break;
      }
    }
    if (!await metadataFile.exists()) return;
    if (await metadataFile.length() > 65536) {
      error = '密钥文件过大，需恢复';
      _changed();
      return;
    }
    try {
      final value = jsonDecode(await metadataFile.readAsString());
      if (value is! Map<String, dynamic> ||
          value['version'] != 1 ||
          value['subject'] is! String ||
          value['vault_id'] is! String ||
          value['envelope'] is! Map<String, dynamic> ||
          value['backup'] is! String) {
        throw const FormatException('密钥文件格式损坏');
      }
      _metadata = value;
      subjectId = value['subject'] as String;
      vaultId = value['vault_id'] as String;
    } catch (_) {
      error = '本机密钥文件损坏，请保留资料并使用恢复备份';
    }
    _changed();
  }

  Future<void> setup({
    required String subject,
    required String password,
  }) async {
    if (configured ||
        await metadataFile.exists() ||
        await File('${metadataFile.path}.bak').exists() ||
        await File('${metadataFile.path}.writing').exists()) {
      throw StateError('已有资料保护配置，不允许覆盖初始化');
    }
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(subject)) {
      throw const FormatException('账号格式无效');
    }
    final token = generation;
    await beforeUnlock?.call(subject);
    _requireGeneration(token);
    final key = crypto.newKey();
    subjectId = subject;
    vaultId = crypto.recoveryCode();
    recoveryCodeOnSetup = crypto.recoveryCode();
    backupCodeOnSetup = crypto.recoveryCode();
    _master = key;
    try {
      final envelope = VaultKeys(crypto).create(
        key,
        password,
        recoveryCodeOnSetup!,
        subject: subjectId,
        vaultId: vaultId,
      );
      _metadata = {
        'version': 1,
        'subject': subjectId,
        'vault_id': vaultId,
        'envelope': envelope,
        'backup': base64Encode(
          _seal(
            Uint8List.fromList(utf8.encode(backupCodeOnSetup!)),
            'backup-secret',
          ),
        ),
      };
      await _saveMetadata();
      await _migrateDatabase();
      await _migrateFiles();
      _requireGeneration(token);
      error = null;
      generation++;
      _changed();
    } catch (e) {
      error = e.toString();
      await lock();
      rethrow;
    }
  }

  Future<void> unlock(String password) async {
    if (!configured) throw StateError('需要先设置资料保护');
    final token = generation;
    await beforeUnlock?.call(subjectId);
    _requireGeneration(token);
    final key = VaultKeys(crypto).unlock(
      _metadata!['envelope'] as Map<String, dynamic>,
      password,
      subject: subjectId,
      vaultId: vaultId,
    );
    _master?.dispose();
    _master = key;
    try {
      await _migrateDatabase();
      await _migrateFiles();
      _requireGeneration(token);
      error = null;
      generation++;
      _changed();
    } catch (e) {
      error = e.toString();
      await lock();
      rethrow;
    }
  }

  /// Opens the vault with the 256-bit master key recovered from a separately
  /// protected current-user key file. This is the quick-login path; login
  /// authorization is performed by the caller before invoking it.
  Future<void> unlockWithMasterKey(Uint8List keyBytes) async {
    if (!configured) throw StateError('需要先设置资料保护');
    if (keyBytes.length != 32) {
      keyBytes.fillRange(0, keyBytes.length, 0);
      throw const FormatException('本机密钥长度无效');
    }
    final token = generation;
    final key = crypto.sodium.secureCopy(keyBytes);
    keyBytes.fillRange(0, keyBytes.length, 0);
    _master?.dispose();
    _master = key;
    try {
      await _migrateDatabase();
      await _migrateFiles();
      _requireGeneration(token);
      error = null;
      generation++;
      _changed();
    } catch (e) {
      error = e.toString();
      await lock();
      rethrow;
    }
  }

  Future<void> recover(String code, String newPassword) async {
    if (!configured) throw StateError('密钥配置不存在');
    final token = generation;
    await beforeUnlock?.call(subjectId);
    _requireGeneration(token);
    final key = VaultKeys(crypto).unlock(
      _metadata!['envelope'] as Map<String, dynamic>,
      code,
      subject: subjectId,
      vaultId: vaultId,
      recovery: true,
    );
    final replacement = crypto.recoveryCode();
    try {
      final envelope = VaultKeys(crypto).create(
        key,
        newPassword,
        replacement,
        subject: subjectId,
        vaultId: vaultId,
      );
      final next = Map<String, dynamic>.from(_metadata!)
        ..['envelope'] = envelope;
      await _saveMetadata(next);
      _metadata = next;
      _master?.dispose();
      _master = key;
      recoveryCodeOnSetup = replacement;
      await _migrateDatabase();
      await _migrateFiles();
      _requireGeneration(token);
      generation++;
      error = null;
      _changed();
    } catch (_) {
      if (!identical(_master, key)) {
        key.dispose();
      } else {
        await lock();
      }
      rethrow;
    }
  }

  void _requireGeneration(int token) {
    if (token != generation) throw StateError('锁定后已取消解锁操作');
  }

  void requireUnlocked() {
    if (!isUnlocked) throw StateError('资料已锁定');
    validateAccess?.call(subjectId);
  }

  T withKey<T>(T Function(SecureKey key) action) {
    requireUnlocked();
    return action(_master!);
  }

  String get backupCode {
    requireUnlocked();
    return utf8.decode(
      _open(base64Decode(_metadata!['backup'] as String), 'backup-secret'),
    );
  }

  Database openDatabase(String path, {bool readOnly = false}) {
    requireUnlocked();
    final db = CipherDatabase.open(path, _master!, readOnly: readOnly);
    _connections.add(db);
    return db;
  }

  Future<void> lock() async {
    if (_locking) return;
    _locking = true;
    _expiryWatch?.cancel();
    _expiryWatch = null;
    generation++;
    _changed();
    try {
      for (final db in _connections) {
        try {
          db.close();
        } catch (_) {}
      }
      _connections.clear();
      _master?.dispose();
      _master = null;
    } finally {
      _locking = false;
      _changed();
    }
  }

  Future<void> dispose() async {
    await lock();
    if (identical(active, this)) active = null;
    await _events.close();
  }

  Future<String?> readText(File file) async {
    if (!await file.exists()) return null;
    return utf8.decode(await readBytes(file));
  }

  Future<void> writeText(File file, String text) =>
      writeBytes(file, Uint8List.fromList(utf8.encode(text)));
  Future<Uint8List> readBytes(File file) async {
    requireUnlocked();
    final bytes = await file.readAsBytes();
    if (isEncryptedFile(bytes)) return _open(bytes, _filePurpose(file));
    // 外部选取的原图/显式旧备份可读取；应用管理的持久化会在迁移时转换。
    return bytes;
  }

  Future<void> writeBytes(File file, Uint8List bytes) async {
    requireUnlocked();
    final token = generation;
    final encoded = _seal(bytes, _filePurpose(file));
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.secure-writing-${crypto.recoveryCode()}');
    try {
      await temp.writeAsBytes(encoded, flush: true);
      requireUnlocked();
      if (token != generation) throw StateError('锁定后取消文件保存');
      if (await file.exists()) {
        final backup = File('${file.path}.secure-old');
        if (await backup.exists()) throw StateError('存在待恢复文件，不覆盖');
        await file.rename(backup.path);
        try {
          await temp.rename(file.path);
        } catch (_) {
          await backup.rename(file.path);
          rethrow;
        }
        await backup.delete();
      } else {
        CipherDatabase.publishNoReplace(temp, file.path);
      }
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  static bool isEncryptedFile(List<int> bytes) =>
      bytes.length >= 4 &&
      bytes[0] == 74 &&
      bytes[1] == 77 &&
      bytes[2] == 70 &&
      bytes[3] == 49;
  String _filePurpose(File file) {
    var path = p.normalize(file.absolute.path).replaceAll('\\', '/');
    path = path.replaceFirst(RegExp(r'\.(tmp|bak|secure-old)$'), '');
    return Platform.isWindows ? path.toLowerCase() : path;
  }

  Uint8List _seal(Uint8List plain, String purpose) {
    if (_master == null) throw StateError('资料已锁定');
    final nonce = crypto.sodium.randombytes.buf(24);
    final key = crypto.sodium.crypto.kdf.deriveFromKey(
      masterKey: _master!,
      context: 'JMFIL001',
      subkeyId: BigInt.one,
      subkeyLen: 32,
    );
    try {
      return Uint8List.fromList([
        74,
        77,
        70,
        49,
        ...nonce,
        ...crypto.sodium.crypto.aeadXChaCha20Poly1305IETF.encrypt(
          message: plain,
          nonce: nonce,
          key: key,
          additionalData: Uint8List.fromList(
            utf8.encode(
              'JIEMEI-FILE-V1\u0000$subjectId\u0000$vaultId\u0000$purpose',
            ),
          ),
        ),
      ]);
    } finally {
      key.dispose();
    }
  }

  Uint8List _open(Uint8List encoded, String purpose) {
    if (_master == null || encoded.length < 44 || !isEncryptedFile(encoded)) {
      throw const VaultAuthenticationException();
    }
    final key = crypto.sodium.crypto.kdf.deriveFromKey(
      masterKey: _master!,
      context: 'JMFIL001',
      subkeyId: BigInt.one,
      subkeyLen: 32,
    );
    try {
      return crypto.sodium.crypto.aeadXChaCha20Poly1305IETF.decrypt(
        cipherText: Uint8List.sublistView(encoded, 28),
        nonce: Uint8List.sublistView(encoded, 4, 28),
        key: key,
        additionalData: Uint8List.fromList(
          utf8.encode(
            'JIEMEI-FILE-V1\u0000$subjectId\u0000$vaultId\u0000$purpose',
          ),
        ),
      );
    } finally {
      key.dispose();
    }
  }

  Future<void> _saveMetadata([Map<String, dynamic>? value]) async {
    await metadataFile.parent.create(recursive: true);
    final temp = File('${metadataFile.path}.writing');
    await temp.writeAsString(jsonEncode(value ?? _metadata), flush: true);
    if (await metadataFile.exists()) {
      final old = File('${metadataFile.path}.bak');
      if (await old.exists()) await old.delete();
      await metadataFile.rename(old.path);
      try {
        await temp.rename(metadataFile.path);
      } catch (_) {
        await old.rename(metadataFile.path);
        rethrow;
      }
      await old.delete();
    } else {
      CipherDatabase.publishNoReplace(temp, metadataFile.path);
    }
  }

  Future<void> _migrateDatabase() async {
    final file = File(databasePath);
    await file.parent.create(recursive: true);
    final legacy = File('${file.path}.plaintext-migration');
    final lock = File('${file.path}.security-migration.lock');
    final guard = await lock.open(mode: FileMode.append);
    await guard.lock(FileLock.exclusive);
    Directory? temp;
    try {
      // Resume an interrupted publish rather than treating it as a fresh install.
      if (!await file.exists() && await legacy.exists())
        await legacy.rename(file.path);
      if (!await file.exists()) return;
      final header = await file
          .openRead(0, 16)
          .fold<List<int>>([], (a, b) => a..addAll(b));
      if (!ascii
          .decode(header, allowInvalid: true)
          .startsWith('SQLite format 3')) {
        final check = CipherDatabase.open(file.path, _master!, readOnly: true);
        check.close();
        // A crash after the encrypted file was published must not leave the old
        // plaintext database behind. Only remove it after authenticating the new DB.
        if (await legacy.exists()) await legacy.delete();
        return;
      }
      temp = await file.parent.createTemp('.jiemei-vault-migration-');
      if (await legacy.exists()) throw StateError('存在待恢复的原资料，不覆盖');
      final source = sqlite3.open(file.path);
      try {
        final rescue = await SecureBackupCodec(
          crypto,
        ).encodeSnapshot(source, backupCode);
        final rescueFile = File(
          p.join(root.path, 'security', 'migration-recovery.jiemei'),
        );
        await rescueFile.writeAsBytes(rescue, flush: true);
        CipherDatabase.exportSnapshot(
          source,
          p.join(temp.path, 'encrypted.sqlite'),
          _master!,
        );
      } finally {
        source.close();
      }
      await file.rename(legacy.path);
      try {
        await File(p.join(temp.path, 'encrypted.sqlite')).rename(file.path);
        final check = CipherDatabase.open(file.path, _master!, readOnly: true);
        check.close();
      } catch (_) {
        if (await file.exists()) await file.delete();
        await legacy.rename(file.path);
        rethrow;
      }
      await legacy.delete();
      for (final suffix in ['-wal', '-shm', '-journal']) {
        final sidecar = File(file.path + suffix);
        if (await sidecar.exists()) await sidecar.delete();
      }
    } finally {
      if (temp != null && await temp.exists())
        await temp.delete(recursive: true);
      await guard.unlock();
      await guard.close();
    }
  }

  Future<void> _migrateFiles() async {
    final files = <File>[];
    final paths = <String>{};
    for (final directory in [root, ...additionalRoots]) {
      if (!await directory.exists()) continue;
      await for (final entry in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entry is File && paths.add(p.normalize(entry.absolute.path)))
          files.add(entry);
      }
    }
    for (final file in legacyFiles) {
      if (await FileSystemEntity.type(file.path, followLinks: false) ==
              FileSystemEntityType.file &&
          paths.add(p.normalize(file.absolute.path))) {
        files.add(file);
      }
    }
    // A crash between the two renames must not erase settings on the next boot.
    for (final old
        in files.where((f) => f.path.endsWith('.secure-old')).toList()) {
      final original = File(
        old.path.substring(0, old.path.length - '.secure-old'.length),
      );
      if (!await original.exists()) {
        await old.rename(original.path);
        files.remove(old);
        files.add(original);
      } else {
        final bytes = await original.readAsBytes();
        if (isEncryptedFile(bytes)) {
          _open(
            bytes,
            _filePurpose(original),
          ); // Only remove after authentication.
          await old.delete();
          files.remove(old);
        } else {
          throw StateError('发现未完成的资料加密，请保留目录并重试');
        }
      }
    }
    for (final file in files) {
      final relative = p
          .relative(file.path, from: root.path)
          .replaceAll('\\', '/');
      if (p.equals(
            p.normalize(file.absolute.path),
            p.normalize(File(databasePath).absolute.path),
          ) ||
          relative.startsWith('security/') ||
          relative.startsWith('.license/') ||
          relative.contains('/.')) {
        continue;
      }
      final name = p.basename(file.path);
      final ext = p.extension(name).toLowerCase();
      if (![
        '.json',
        '.jsonl',
        '.txt',
        '.jpg',
        '.jpeg',
        '.png',
        '.webp',
        '.sqlite',
        '.db',
        '.zip',
        '.jiemei',
        '.bak',
        '.tmp',
      ].contains(ext)) {
        continue;
      }
      final bytes = await file.readAsBytes();
      final portable =
          bytes.length >= 5 &&
          ascii.decode(bytes.sublist(0, 5), allowInvalid: true) == 'JMBK2';
      if (!isEncryptedFile(bytes) && !portable) await writeBytes(file, bytes);
    }
  }
}

/// 旧测试/外部旧包可读，任何密文在无会话时禁止回退成明文。
class SecurityFiles {
  static Future<Uint8List> readBytes(File file) async {
    final session = VaultSession.active;
    if (session != null) return session.readBytes(file);
    final bytes = await file.readAsBytes();
    if (VaultSession.isEncryptedFile(bytes)) throw StateError('需解锁资料');
    return bytes;
  }

  static Future<String?> readText(File file) async {
    if (!await file.exists()) return null;
    return utf8.decode(await readBytes(file));
  }

  static Future<void> writeBytes(File file, Uint8List bytes) async {
    final session = VaultSession.active;
    if (session != null) {
      await session.writeBytes(file, bytes);
      return;
    }
    if (await file.exists() &&
        VaultSession.isEncryptedFile(await file.readAsBytes())) {
      throw StateError('需解锁资料');
    }
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
  }

  static Future<void> writeText(File file, String text) =>
      writeBytes(file, Uint8List.fromList(utf8.encode(text)));
}
