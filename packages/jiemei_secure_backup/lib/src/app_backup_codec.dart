import 'dart:typed_data';
import 'package:sodium/sodium_sumo.dart';
import 'package:sqlite3/sqlite3.dart';
import 'native_crypto.dart';
import 'secure_backup_codec.dart';

/// Application-managed backup encryption shared by desktop and mobile.
/// No user password or recovery code participates in JMBK3.
///
/// The compiled key is an interoperability key, not a hardware-backed secret:
/// a determined reverse engineer can extract it from an application binary.
class AppBackupCodec {
  AppBackupCodec(
    NativeCrypto crypto, {
    int maximumBytes = 128 * 1024 * 1024,
    String distributionKey = const String.fromEnvironment(
      'JIEMEI_BACKUP_DISTRIBUTION_KEY',
    ),
  }) : _applicationKey = _requireKey(distributionKey),
       _codec = SecureBackupCodec(
         crypto,
         maximumBytes: maximumBytes,
         formatMagic: v3Magic,
       );

  final SecureBackupCodec _codec;
  static const v3Magic = [74, 77, 66, 75, 51, 13, 10, 0]; // JMBK3
  final String _applicationKey;

  static String _requireKey(String value) {
    if (!RegExp(r'^[0-9A-F]{32}$').hasMatch(value) ||
        value == '00000000000000000000000000000000') {
      throw StateError('当前版本未配置备份加密，未更改资料');
    }
    return value;
  }

  Future<Uint8List> encode(Uint8List payload) =>
      _codec.encode(payload, _applicationKey);

  Future<Uint8List> decode(Uint8List encoded) =>
      _codec.decode(encoded, _applicationKey);

  Future<Uint8List> encodeSnapshot(Database source) =>
      _codec.encodeSnapshot(source, _applicationKey);

  Future<T> readSnapshot<T>(
    Uint8List encoded,
    Future<T> Function(Database snapshot) consume,
  ) => _codec.readSnapshot(encoded, _applicationKey, consume);

  Future<Uint8List> encodePayload(
    Future<Uint8List> Function(SecureKey snapshotKey) build,
  ) => _codec.encodePayload(build, _applicationKey);

  Future<T> readPayload<T>(
    Uint8List encoded,
    Future<T> Function(Uint8List payload, SecureKey snapshotKey) consume,
  ) => _codec.readPayload(encoded, _applicationKey, consume);
}
