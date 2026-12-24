import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:test/test.dart';

void main() {
  test(
    'real Python v2 account signature works across different devices',
    () async {
      final fixture =
          jsonDecode(
                await File(
                  'test/fixtures/issuer_account_license.json',
                ).readAsString(),
              )
              as Map<String, dynamic>;
      final crypto = await NativeCrypto.open(
        libraryPath: Platform.environment['JIEMEI_TEST_SODIUM_DLL'],
      );
      final keys = {
        'fixture-account-issuer': base64Decode(
          fixture['public_key_b64'] as String,
        ),
      };
      final verifier = LicenseVerifier(
        crypto,
        keys,
        accountScopedSubjects: const ['jm'],
      );
      final bytes = Uint8List.fromList(
        utf8.encode(jsonEncode(fixture['license'])),
      );
      for (final hash in [
        List.filled(64, 'a').join(),
        List.filled(64, 'b').join(),
      ]) {
        final license = verifier.verify(
          bytes,
          subjectId: 'jm',
          deviceKeyHash: hash,
          now: DateTime.utc(2026, 12, 24),
        );
        expect(license.scope, 'account');
        expect(license.deviceKeyHash, isNull);
        expect(license.expiresAt, DateTime.utc(2027, 3, 24));
      }
      expect(
        () => LicenseVerifier(crypto, keys).verify(
          bytes,
          subjectId: 'jm',
          deviceKeyHash: List.filled(64, 'a').join(),
          now: DateTime.utc(2026, 12, 24),
        ),
        throwsA(
          isA<LicenseException>().having(
            (e) => e.code,
            'code',
            'subject_not_approved',
          ),
        ),
      );
    },
  );

  test(
    'real Python issuer payload and signature verify with Dart/libsodium',
    () async {
      final fixture =
          jsonDecode(
                await File('test/fixtures/issuer_license.json').readAsString(),
              )
              as Map<String, dynamic>;
      final crypto = await NativeCrypto.open(
        libraryPath: Platform.environment['JIEMEI_TEST_SODIUM_DLL'],
      );
      final verifier = LicenseVerifier(crypto, {
        'fixture-issuer': base64Decode(fixture['public_key_b64'] as String),
      });
      final bytes = Uint8List.fromList(
        utf8.encode(jsonEncode(fixture['license'])),
      );
      final license = verifier.verify(
        bytes,
        subjectId: 'fixture-account',
        deviceKeyHash: List.filled(64, 'a').join(),
        now: DateTime.utc(2026, 12, 24),
      );
      expect(license.expiresAt, DateTime.utc(2027, 3, 24));
      expect(license.features, ['inventory']);
      expect(
        () => verifier.verify(
          bytes,
          subjectId: 'unauthorized-account',
          deviceKeyHash: List.filled(64, 'a').join(),
          now: DateTime.utc(2026, 12, 24),
        ),
        throwsA(isA<LicenseException>()),
      );
    },
  );
}
