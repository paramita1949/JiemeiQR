import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:test/test.dart';

void main() {
  test(
    'native cipher rejects empty key and cannot read with a wrong key',
    () async {
      final crypto = await NativeCrypto.open(
        libraryPath: Platform.environment['JIEMEI_TEST_SODIUM_DLL'],
      );
      final probe = await CipherDatabase.probe(crypto);
      expect(probe.cipherVersion, isNotEmpty);
      expect(probe.correctKeyRead, isTrue);
      expect(probe.wrongKeyRejected, isTrue);
      expect(probe.emptyKeyRejected, isTrue);
    },
  );

  test('JMBK2 round trip rejects wrong code and modified ciphertext', () async {
    final crypto = await NativeCrypto.open(
      libraryPath: Platform.environment['JIEMEI_TEST_SODIUM_DLL'],
    );
    final codec = SecureBackupCodec(crypto);
    final code = crypto.recoveryCode();
    final body = Uint8List.fromList(utf8.encode('洁美库存/库位照片'));
    final encoded = await codec.encode(body, code);
    expect(await codec.decode(encoded, code), body);
    await expectLater(
      codec.decode(encoded, crypto.recoveryCode()),
      throwsA(isA<BackupAuthenticationException>()),
    );
    encoded[encoded.length - 1] ^= 1;
    await expectLater(
      codec.decode(encoded, code),
      throwsA(isA<BackupAuthenticationException>()),
    );
  });
}
