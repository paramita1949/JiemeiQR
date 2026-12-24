import 'dart:io';
import 'dart:typed_data';
import 'package:sodium/sodium_sumo.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:test/test.dart';

void main() {
  late NativeCrypto crypto;
  setUpAll(() async {
    crypto = await NativeCrypto.open(
      libraryPath: Platform.environment['JIEMEI_TEST_SODIUM_DLL'],
    );
  });
  test('malformed fields are bounded before password KDF', () {
    final counting = _CountingCrypto(crypto.sodium);
    final keys = VaultKeys(counting);
    final envelope = <String, dynamic>{
      'version': 1,
      'algorithm': 'argon2id-2-64m',
      'subject': 'A',
      'vault_id': 'one',
      'salt': 'A' * 24,
      'password': 'B' * 20000,
      'recovery': 'C' * 96,
    };
    expect(
      () => keys.unlock(envelope, 'password2026', subject: 'A', vaultId: 'one'),
      throwsA(isA<VaultAuthenticationException>()),
    );
    expect(counting.calls, 0);
  });
  test('password and separate recovery code open the same master key', () {
    final keys = VaultKeys(crypto);
    final master = crypto.newKey();
    final recovery = crypto.recoveryCode();
    final envelope = keys.create(
      master,
      '本地密码2026',
      recovery,
      subject: 'A',
      vaultId: 'vault-1',
    );
    final passwordKey = keys.unlock(
      envelope,
      '本地密码2026',
      subject: 'A',
      vaultId: 'vault-1',
    );
    final recovered = keys.unlock(
      envelope,
      recovery,
      subject: 'A',
      vaultId: 'vault-1',
      recovery: true,
    );
    try {
      expect(passwordKey.extractBytes(), master.extractBytes());
      expect(recovered.extractBytes(), master.extractBytes());
      expect(envelope.containsKey('master_key'), isFalse);
    } finally {
      master.dispose();
      passwordKey.dispose();
      recovered.dispose();
    }
  });
  test('wrong password recovery subject and vault never unwrap the master', () {
    final keys = VaultKeys(crypto);
    final master = crypto.newKey();
    try {
      final envelope = keys.create(
        master,
        '本地密码2026',
        crypto.recoveryCode(),
        subject: 'A',
        vaultId: 'one',
      );
      expect(
        () => keys.unlock(envelope, '错误密码2026', subject: 'A', vaultId: 'one'),
        throwsA(isA<VaultAuthenticationException>()),
      );
      expect(
        () => keys.unlock(
          envelope,
          crypto.recoveryCode(),
          subject: 'A',
          vaultId: 'one',
          recovery: true,
        ),
        throwsA(isA<VaultAuthenticationException>()),
      );
      expect(
        () => keys.unlock(envelope, '本地密码2026', subject: 'B', vaultId: 'one'),
        throwsA(isA<VaultAuthenticationException>()),
      );
      expect(
        () => keys.unlock(envelope, '本地密码2026', subject: 'A', vaultId: 'two'),
        throwsA(isA<VaultAuthenticationException>()),
      );
    } finally {
      master.dispose();
    }
  });
  test(
    'rewrapping after password reset retains master but old credential fails',
    () {
      final keys = VaultKeys(crypto);
      final master = crypto.newKey();
      final recovery = crypto.recoveryCode();
      final old = keys.create(
        master,
        '旧密码2026',
        recovery,
        subject: 'A',
        vaultId: 'one',
      );
      final recovered = keys.unlock(
        old,
        recovery,
        subject: 'A',
        vaultId: 'one',
        recovery: true,
      );
      try {
        final replacement = keys.create(
          recovered,
          '新密码2026',
          crypto.recoveryCode(),
          subject: 'A',
          vaultId: 'one',
        );
        final next = keys.unlock(
          replacement,
          '新密码2026',
          subject: 'A',
          vaultId: 'one',
        );
        try {
          expect(next.extractBytes(), master.extractBytes());
        } finally {
          next.dispose();
        }
        expect(
          () =>
              keys.unlock(replacement, '旧密码2026', subject: 'A', vaultId: 'one'),
          throwsA(isA<VaultAuthenticationException>()),
        );
      } finally {
        recovered.dispose();
        master.dispose();
      }
    },
  );
}

class _CountingCrypto extends NativeCrypto {
  _CountingCrypto(super.sodium);
  int calls = 0;
  @override
  SecureKey passwordKey(String password, Uint8List salt) {
    calls++;
    throw StateError('malformed input must not reach Argon2');
  }
}
