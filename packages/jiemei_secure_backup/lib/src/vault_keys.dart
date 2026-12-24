import 'dart:convert';
import 'dart:typed_data';
import 'package:sodium/sodium_sumo.dart';
import 'native_crypto.dart';

/// 口令/恢复码错误统一报错，不泄露密钥或密码。
class VaultAuthenticationException implements Exception {
  const VaultAuthenticationException();
  @override
  String toString() => '密码或恢复码错误，或密钥包装已损坏';
}

/// 本机包装绑定主体和资料库，恢复不签发许可证。
class VaultKeys {
  VaultKeys(this.crypto);
  final NativeCrypto crypto;

  Map<String, Object> create(
    SecureKey masterKey,
    String password,
    String recoveryCode, {
    required String subject,
    required String vaultId,
  }) {
    if (masterKey.length != 32 ||
        subject.isEmpty ||
        subject.length > 128 ||
        vaultId.isEmpty ||
        vaultId.length > 128) {
      throw ArgumentError('本机密钥/主体/资料库标识无效');
    }
    final salt = crypto.sodium.randombytes.buf(16);
    final passwordKey = crypto.passwordKey(password, salt);
    SecureKey? recoveryKey;
    try {
      recoveryKey = crypto.recoveryKey(
        recoveryCode,
        purpose: 'JIEMEI-LOCAL-RECOVERY-V1',
      );
      return {
        'version': 1,
        'subject': subject,
        'vault_id': vaultId,
        'salt': base64Encode(salt),
        'algorithm': 'argon2id-2-64m',
        'password': _wrap(
          masterKey,
          passwordKey,
          _aad(subject, vaultId, 'password'),
        ),
        'recovery': _wrap(
          masterKey,
          recoveryKey,
          _aad(subject, vaultId, 'recovery'),
        ),
      };
    } finally {
      passwordKey.dispose();
      recoveryKey?.dispose();
    }
  }

  SecureKey unlock(
    Map<String, dynamic> envelope,
    String credential, {
    required String subject,
    required String vaultId,
    bool recovery = false,
  }) {
    SecureKey? wrapping;
    try {
      if (envelope['version'] != 1 ||
          envelope['algorithm'] != 'argon2id-2-64m' ||
          envelope['subject'] != subject ||
          envelope['vault_id'] != vaultId) {
        throw const VaultAuthenticationException();
      }
      // 先限制所有字段，再解码/执行Argon2，避免恶意元数据放大资源成本。
      if (envelope['salt'] is! String ||
          (envelope['salt'] as String).length != 24 ||
          envelope['password'] is! String ||
          (envelope['password'] as String).length != 96 ||
          envelope['recovery'] is! String ||
          (envelope['recovery'] as String).length != 96) {
        throw const VaultAuthenticationException();
      }
      final salt = base64Decode(envelope['salt'] as String);
      if (salt.length != 16) throw const VaultAuthenticationException();
      final passwordBytes = base64Decode(envelope['password'] as String);
      final recoveryBytes = base64Decode(envelope['recovery'] as String);
      if (passwordBytes.length != 72 || recoveryBytes.length != 72) {
        throw const VaultAuthenticationException();
      }
      wrapping = recovery
          ? crypto.recoveryKey(credential, purpose: 'JIEMEI-LOCAL-RECOVERY-V1')
          : crypto.passwordKey(credential, salt);
      final label = recovery ? 'recovery' : 'password';
      final bytes = recovery ? recoveryBytes : passwordBytes;
      if (bytes.length != 24 + 32 + 16) {
        throw const VaultAuthenticationException();
      }
      final decoded = crypto.sodium.crypto.aeadXChaCha20Poly1305IETF.decrypt(
        cipherText: Uint8List.sublistView(bytes, 24),
        nonce: Uint8List.sublistView(bytes, 0, 24),
        key: wrapping,
        additionalData: _aad(subject, vaultId, label),
      );
      try {
        return crypto.sodium.secureCopy(decoded);
      } finally {
        decoded.fillRange(0, decoded.length, 0);
      }
    } catch (_) {
      throw const VaultAuthenticationException();
    } finally {
      wrapping?.dispose();
    }
  }

  String _wrap(SecureKey master, SecureKey wrapping, Uint8List aad) {
    final nonce = crypto.sodium.randombytes.buf(24);
    final ciphertext = master.runUnlockedSync(
      (data) => crypto.sodium.crypto.aeadXChaCha20Poly1305IETF.encrypt(
        message: data,
        nonce: nonce,
        key: wrapping,
        additionalData: aad,
      ),
    );
    return base64Encode(Uint8List.fromList([...nonce, ...ciphertext]));
  }

  Uint8List _aad(String subject, String vaultId, String label) =>
      Uint8List.fromList(
        utf8.encode(jsonEncode(['JIEMEI-VAULT-V1', subject, vaultId, label])),
      );
}
