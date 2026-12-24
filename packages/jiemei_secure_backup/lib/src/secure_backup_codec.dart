import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:sodium/sodium_sumo.dart';
import 'package:sqlite3/sqlite3.dart';
import 'cipher_database.dart';
import 'native_crypto.dart';

/// 认证/格式错误不暴露备份密钥，接收端不能用坏包覆盖原库。
class BackupAuthenticationException implements Exception {
  const BackupAuthenticationException();
  @override
  String toString() => '备份保护码错误，或加密备份不完整';
}

/// JMBK2版本化认证包。调用者传入密文SQLite快照，不能裸复制活动主文件。
class SecureBackupCodec {
  SecureBackupCodec(
    this.crypto, {
    this.maximumBytes = 128 * 1024 * 1024,
    this.formatMagic = v2Magic,
  });
  final NativeCrypto crypto;
  final int maximumBytes;
  final List<int> formatMagic;
  static const chunkBytes = 64 * 1024;
  static const maximumHeaderBytes = 4096;
  static const v2Magic = [74, 77, 66, 75, 50, 13, 10, 0];

  /// 在同一包密钥生命周期中建立加密快照/容器，避免传输裸本机密钥。
  Future<Uint8List> encodePayload(
    FutureOr<Uint8List> Function(SecureKey snapshotKey) build,
    String code,
  ) async {
    final packageKey = crypto.newKey();
    SecureKey? snapshotKey;
    try {
      snapshotKey = _snapshotKey(packageKey);
      final payload = await build(snapshotKey);
      final output = BytesBuilder(copy: false);
      await for (final frame in _encodeStreamWithKey(
        Stream.value(payload),
        code,
        packageKey,
      )) {
        output.add(frame);
      }
      return output.takeBytes();
    } finally {
      snapshotKey?.dispose();
      packageKey.dispose();
    }
  }

  Future<T> readPayload<T>(
    Uint8List encoded,
    String code,
    FutureOr<T> Function(Uint8List payload, SecureKey snapshotKey) consume,
  ) => _decodeWithKey(encoded, code, (payload, packageKey) async {
    final key = _snapshotKey(packageKey);
    try {
      return await consume(payload, key);
    } finally {
      key.dispose();
    }
  });

  /// 小包便利入口；大包调用encodeStream，输出仅密文。
  Future<Uint8List> encode(Uint8List payload, String recoveryCode) async {
    if (payload.length > maximumBytes) {
      throw const BackupAuthenticationException();
    }
    final output = BytesBuilder(copy: false);
    await for (final bytes in encodeStream(
      Stream.value(payload),
      recoveryCode,
    )) {
      output.add(bytes);
    }
    return output.takeBytes();
  }

  /// 分块写密文；流头、原始公共头、块序号都纳入认证，终块显式FINAL。
  Stream<Uint8List> encodeStream(
    Stream<List<int>> input,
    String recoveryCode,
  ) async* {
    final packageKey = crypto.newKey();
    try {
      yield* _encodeStreamWithKey(input, recoveryCode, packageKey);
    } finally {
      packageKey.dispose();
    }
  }

  /// 密文快照子密钥由同一个K_package派生，恢复仅需包和备份恢复码。
  Future<Uint8List> encodeSnapshot(Database source, String recoveryCode) async {
    final packageKey = crypto.newKey();
    SecureKey? snapshotKey;
    Directory? directory;
    try {
      snapshotKey = _snapshotKey(packageKey);
      directory = await Directory.systemTemp.createTemp(
        'jiemei-backup-snapshot-',
      );
      final file = File('${directory.path}/snapshot.sqlite');
      CipherDatabase.exportSnapshot(source, file.path, snapshotKey);
      final output = BytesBuilder(copy: false);
      await for (final frame in _encodeStreamWithKey(
        file.openRead(),
        recoveryCode,
        packageKey,
      )) {
        output.add(frame);
      }
      return output.takeBytes();
    } finally {
      snapshotKey?.dispose();
      packageKey.dispose();
      await directory?.delete(recursive: true);
    }
  }

  /// 全包认证后才打开临时密文快照；不把源本机密钥传给接收设备。
  Future<T> readSnapshot<T>(
    Uint8List encoded,
    String recoveryCode,
    FutureOr<T> Function(Database snapshot) consume,
  ) => _decodeWithKey(encoded, recoveryCode, (ciphertext, packageKey) async {
    SecureKey? snapshotKey;
    Directory? directory;
    Database? database;
    try {
      snapshotKey = _snapshotKey(packageKey);
      directory = await Directory.systemTemp.createTemp(
        'jiemei-backup-restore-',
      );
      final file = File('${directory.path}/snapshot.sqlite');
      await file.writeAsBytes(ciphertext, flush: true);
      // 这是本方法拥有的、认证后的临时密文快照；允许消费者将其重新
      // 导出为接收端密钥。原备份和接收端真实数据库均未在此打开。
      database = CipherDatabase.open(file.path, snapshotKey);
      return await consume(database);
    } finally {
      database?.close();
      snapshotKey?.dispose();
      await directory?.delete(recursive: true);
    }
  });

  SecureKey _snapshotKey(SecureKey packageKey) =>
      crypto.sodium.crypto.kdf.deriveFromKey(
        masterKey: packageKey,
        context: 'JMBKSNAP',
        subkeyId: BigInt.one,
        subkeyLen: 32,
      );

  Stream<Uint8List> _encodeStreamWithKey(
    Stream<List<int>> input,
    String recoveryCode,
    SecureKey packageKey,
  ) async* {
    final sodium = crypto.sodium;
    final salt = sodium.randombytes.buf(16);
    final metadata = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'version': 2,
          'algorithm': 'xchacha20poly1305-secretstream',
          'package_id': base64Encode(sodium.randombytes.buf(16)),
          'salt': base64Encode(salt),
          'nonce': base64Encode(sodium.randombytes.buf(24)),
        }),
      ),
    );
    final map = jsonDecode(utf8.decode(metadata)) as Map<String, dynamic>;
    final wrapping = crypto.recoveryKey(
      recoveryCode,
      purpose: 'JIEMEI-BACKUP-V2/${base64Encode(salt)}',
    );
    try {
      final wrapped = packageKey.runUnlockedSync(
        (key) => sodium.crypto.aeadXChaCha20Poly1305IETF.encrypt(
          message: key,
          nonce: base64Decode(map['nonce'] as String),
          key: wrapping,
          additionalData: metadata,
        ),
      );
      final header = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'metadata_b64': base64Encode(metadata),
            'wrapped_key_b64': base64Encode(wrapped),
          }),
        ),
      );
      yield Uint8List.fromList([
        ...formatMagic,
        ..._u32(header.length),
        ...header,
      ]);
      var index = 0;
      final messages = _plainMessages(input, header);
      await for (final frame in sodium.crypto.secretStream.pushEx(
        messageStream: messages,
        key: packageKey,
      )) {
        if (index++ == 0 &&
            frame.message.length != sodium.crypto.secretStream.headerBytes) {
          throw const BackupAuthenticationException();
        }
        yield Uint8List.fromList([
          ..._u32(frame.message.length),
          ...frame.message,
        ]);
      }
    } finally {
      wrapping.dispose();
    }
  }

  Stream<SecretStreamPlainMessage> _plainMessages(
    Stream<List<int>> input,
    Uint8List header,
  ) async* {
    var total = 0;
    var index = 0;
    final pending = BytesBuilder(copy: false);
    await for (final chunk in input) {
      total += chunk.length;
      if (total > maximumBytes) {
        throw const BackupAuthenticationException();
      }
      var offset = 0;
      while (offset < chunk.length) {
        final available = chunkBytes - pending.length;
        final remaining = chunk.length - offset;
        final count = available < remaining ? available : remaining;
        pending.add(chunk.sublist(offset, offset + count));
        offset += count;
        if (pending.length == chunkBytes) {
          yield SecretStreamPlainMessage(
            pending.takeBytes(),
            additionalData: _aad(header, index++),
          );
        }
      }
    }
    if (pending.isNotEmpty) {
      yield SecretStreamPlainMessage(
        pending.takeBytes(),
        additionalData: _aad(header, index++),
      );
    }
    yield SecretStreamPlainMessage(
      Uint8List(0),
      additionalData: _aad(header, index),
      tag: SecretStreamMessageTag.finalPush,
    );
  }

  /// 直到全包认证和FINAL通过才返回；调用方此时才可改动接收数据库。
  Future<Uint8List> decode(Uint8List encoded, String recoveryCode) =>
      _decodeWithKey(encoded, recoveryCode, (payload, _) => payload);

  Future<T> _decodeWithKey<T>(
    Uint8List encoded,
    String recoveryCode,
    FutureOr<T> Function(Uint8List payload, SecureKey packageKey) consume,
  ) async {
    SecureKey? wrapping;
    SecureKey? packageKey;
    var authenticated = false;
    try {
      if (encoded.length < 16 ||
          encoded.length > maximumBytes + maximumBytes ~/ 16 + 8192) {
        throw const BackupAuthenticationException();
      }
      for (var i = 0; i < formatMagic.length; i++) {
        if (encoded[i] != formatMagic[i]) {
          throw const BackupAuthenticationException();
        }
      }
      final length = ByteData.sublistView(
        encoded,
        8,
        12,
      ).getUint32(0, Endian.little);
      if (length == 0 ||
          length > maximumHeaderBytes ||
          12 + length > encoded.length) {
        throw const BackupAuthenticationException();
      }
      final header = Uint8List.sublistView(encoded, 12, 12 + length);
      final outer = _object(header, {'metadata_b64', 'wrapped_key_b64'});
      final metadata = base64Decode(outer['metadata_b64'] as String);
      final map = _object(metadata, {
        'version',
        'algorithm',
        'package_id',
        'salt',
        'nonce',
      });
      if (map['version'] != 2 ||
          map['algorithm'] != 'xchacha20poly1305-secretstream' ||
          base64Decode(map['package_id'] as String).length != 16) {
        throw const BackupAuthenticationException();
      }
      final salt = base64Decode(map['salt'] as String);
      final nonce = base64Decode(map['nonce'] as String);
      final wrapped = base64Decode(outer['wrapped_key_b64'] as String);
      if (salt.length != 16 || nonce.length != 24 || wrapped.length != 48) {
        throw const BackupAuthenticationException();
      }
      wrapping = crypto.recoveryKey(
        recoveryCode,
        purpose: 'JIEMEI-BACKUP-V2/${base64Encode(salt)}',
      );
      final raw = crypto.sodium.crypto.aeadXChaCha20Poly1305IETF.decrypt(
        cipherText: wrapped,
        nonce: nonce,
        key: wrapping,
        additionalData: metadata,
      );
      try {
        packageKey = crypto.sodium.secureCopy(raw);
      } finally {
        raw.fillRange(0, raw.length, 0);
      }
      final output = BytesBuilder(copy: false);
      var finalized = false;
      await for (final message in crypto.sodium.crypto.secretStream.pullEx(
        cipherStream: _cipherFrames(encoded, 12 + length, header),
        key: packageKey,
      )) {
        if (finalized) throw const BackupAuthenticationException();
        finalized = message.tag == SecretStreamMessageTag.finalPush;
        output.add(message.message);
        if (output.length > maximumBytes) {
          throw const BackupAuthenticationException();
        }
      }
      if (!finalized) throw const BackupAuthenticationException();
      authenticated = true;
      return await consume(output.takeBytes(), packageKey);
    } catch (_) {
      if (authenticated) rethrow;
      throw const BackupAuthenticationException();
    } finally {
      wrapping?.dispose();
      packageKey?.dispose();
    }
  }

  Stream<SecretStreamCipherMessage> _cipherFrames(
    Uint8List bytes,
    int offset,
    Uint8List header,
  ) async* {
    var index = -1;
    while (offset < bytes.length) {
      if (bytes.length - offset < 4) {
        throw const BackupAuthenticationException();
      }
      final length = ByteData.sublistView(
        bytes,
        offset,
        offset + 4,
      ).getUint32(0, Endian.little);
      offset += 4;
      if (length == 0 ||
          length > chunkBytes + 17 ||
          offset + length > bytes.length ||
          (index == -1 &&
              length != crypto.sodium.crypto.secretStream.headerBytes)) {
        throw const BackupAuthenticationException();
      }
      yield SecretStreamCipherMessage(
        Uint8List.sublistView(bytes, offset, offset + length),
        additionalData: index == -1 ? null : _aad(header, index),
      );
      offset += length;
      index++;
      if (index > maximumBytes ~/ chunkBytes + 2) {
        throw const BackupAuthenticationException();
      }
    }
    if (index < 1) throw const BackupAuthenticationException();
  }

  // 格式固定为单层键，拒绝重复JSON字段和任何额外字段。
  Map<String, dynamic> _object(Uint8List bytes, Set<String> fields) {
    final source = utf8.decode(bytes);
    final map = jsonDecode(source);
    if (map is! Map<String, dynamic> ||
        map.length != fields.length ||
        !map.keys.every(fields.contains)) {
      throw const BackupAuthenticationException();
    }
    // Canonical encoder output is the only accepted header representation.
    if (jsonEncode(map) != source) throw const BackupAuthenticationException();
    return map;
  }

  Uint8List _aad(Uint8List header, int index) =>
      Uint8List.fromList([...header, ..._u32(index)]);
  Uint8List _u32(int value) =>
      (ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List();
}
