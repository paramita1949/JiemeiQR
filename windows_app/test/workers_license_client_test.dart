import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart'
    show NativeCrypto;
import 'package:qrscan_windows/features/license/workers_license_client.dart';
import 'package:qrscan_windows/features/license/windows_credentials.dart';

class MemoryCredentials implements LicenseCredentialStore {
  String? value;
  @override
  String? read() => value;
  @override
  void write(String value) => this.value = value;
  @override
  void delete() => value = null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late NativeCrypto crypto;
  late DateTime now;
  late dynamic signingKey;
  late String publicKeySpki;
  const productId = '5d486b7c-5dc2-447c-a483-f0569d8d789f';
  const deviceId = 'windows-test-install-12345678';

  setUpAll(() async {
    crypto = await NativeCrypto.open(
      libraryPath: Platform.environment['JIEMEI_TEST_SODIUM_DLL'],
    );
    final keyPair = crypto.sodium.crypto.sign.keyPair();
    signingKey = keyPair.secretKey;
    publicKeySpki = base64Encode([
      0x30,
      0x2a,
      0x30,
      0x05,
      0x06,
      0x03,
      0x2b,
      0x65,
      0x70,
      0x03,
      0x21,
      0x00,
      ...keyPair.publicKey,
    ]);
  });

  setUp(() {
    now = DateTime.utc(2026, 12, 25);
  });

  Future<String> token({String? boundDevice, String? expiresAt}) async {
    String encode(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    final header = encode({'alg': 'EdDSA', 'typ': 'JWT', 'kid': 'default'});
    final payload = encode({
      'version': 1,
      'iss': 'workers-license-server-production',
      'aud': 'licensed-app',
      'licenseId': '00000000-0000-4000-8000-000000000001',
      'productId': productId,
      'planId': '00000000-0000-4000-8000-000000000002',
      'activationId': '00000000-0000-4000-8000-000000000003',
      'activationVersion': 1,
      'deviceId': boundDevice ?? deviceId,
      'issuedAt': now.toIso8601String(),
      'expiresAt':
          expiresAt ?? now.add(const Duration(days: 90)).toIso8601String(),
      'offlineValidUntil': now.add(const Duration(days: 90)).toIso8601String(),
      'entitlements': ['qrscan_windows'],
    });
    final signed = '$header.$payload';
    final signature = crypto.sodium.crypto.sign.detached(
      message: Uint8List.fromList(ascii.encode(signed)),
      secretKey: signingKey,
    );
    return '$signed.${base64Url.encode(signature).replaceAll('=', '')}';
  }

  WorkersLicenseClient client(
    MemoryCredentials credentials,
    LicensePost post,
  ) =>
      WorkersLicenseClient(
        crypto: crypto,
        publicKeySpki: publicKeySpki,
        productId: productId,
        credentials: credentials,
        post: post,
        clock: () => now,
      );

  test('activates, verifies Ed25519 and stores the token in the user vault',
      () async {
    final credentials = MemoryCredentials();
    late Uri requestUri;
    late Map<String, Object?> requestBody;
    final signedToken = await token();
    final api = client(credentials, (uri, body) async {
      requestUri = uri;
      requestBody = body;
      return LicenseHttpResponse(
          200,
          jsonEncode({
            'activationId': 'activation-id',
            'status': 'active',
            'expiresAt': now.add(const Duration(days: 90)).toIso8601String(),
            'entitlements': ['qrscan_windows'],
            'token': signedToken,
            'revalidateAfterDays': 89,
          }));
    });

    final license = await api.activate('TEST-KEY', deviceId: deviceId);

    expect(requestUri.host, 'jm2.019890311.xyz');
    expect(requestUri.path, '/api/v1/licenses/activate');
    expect(requestBody['product'], 'jiemei-qrscan-compare');
    expect(requestBody['deviceId'], deviceId);
    expect(license.revalidateAfterDays, 89);
    expect(license.entitlements, ['qrscan_windows']);
    expect(credentials.value, contains(signedToken));
    expect(credentials.value, isNot(contains('TEST-KEY')));
  });

  test('uses the 1-day grace after day-89 revalidation and then fails closed',
      () async {
    final credentials = MemoryCredentials();
    final signedToken = await token();
    var requests = 0;
    final api = client(credentials, (uri, body) async {
      requests += 1;
      if (uri.path == '/api/v1/licenses/activate') {
        return LicenseHttpResponse(
            200,
            jsonEncode({
              'activationId': 'activation-id',
              'status': 'active',
              'expiresAt': now.add(const Duration(days: 90)).toIso8601String(),
              'entitlements': ['qrscan_windows'],
              'token': signedToken,
              'revalidateAfterDays': 89,
            }));
      }
      throw const WorkersLicenseException('network');
    });

    await api.activate('TEST-KEY', deviceId: deviceId);
    now = now.add(const Duration(days: 88));
    expect((await api.loadAndRefresh()).licenseId, isNotEmpty);
    expect(requests, 1);

    now = DateTime.utc(2027, 3, 24, 12);
    expect((await api.loadAndRefresh()).licenseId, isNotEmpty);
    expect(requests, 3);

    now = DateTime.utc(2027, 3, 25);
    await expectLater(
      api.loadAndRefresh(),
      throwsA(isA<WorkersLicenseException>()),
    );
  });

  for (final failure in ['tls', 'unavailable', 'missing route']) {
    test('tries the backup domain after primary $failure', () async {
      final signedToken = await token();
      final hosts = <String>[];
      final api = client(MemoryCredentials(), (uri, body) async {
        hosts.add(uri.host);
        if (hosts.length == 1) {
          if (failure == 'tls') throw const HandshakeException('TLS failed');
          if (failure == 'missing route') {
            return const LicenseHttpResponse(
              404,
              '{"error":{"code":"NOT_FOUND"}}',
            );
          }
          return const LicenseHttpResponse(503, '<html>Unavailable</html>');
        }
        expect(body['deviceId'], deviceId);
        return LicenseHttpResponse(
            200,
            jsonEncode({
              'token': signedToken,
              'revalidateAfterDays': 89,
            }));
      });

      await api.activate('TEST-KEY', deviceId: deviceId);
      expect(hosts, ['jm2.019890311.xyz', 'jm2.yongmu.com.cn']);
    });
  }

  test('an explicit revocation during revalidation stops offline access',
      () async {
    final signedToken = await token();
    final hosts = <String>[];
    final api = client(MemoryCredentials(), (uri, body) async {
      hosts.add(uri.host);
      if (uri.path.endsWith('/activate')) {
        return LicenseHttpResponse(
            200,
            jsonEncode({
              'token': signedToken,
              'revalidateAfterDays': 89,
            }));
      }
      return const LicenseHttpResponse(
          403, '{"error":{"code":"LICENSE_REVOKED"}}');
    });
    await api.activate('TEST-KEY', deviceId: deviceId);
    now = now.add(const Duration(days: 89));

    await expectLater(
        api.loadAndRefresh(),
        throwsA(
          isA<WorkersLicenseException>()
              .having((e) => e.code, 'code', 'license_revoked'),
        ));
    expect(hosts, ['jm2.019890311.xyz', 'jm2.019890311.xyz']);
  });

  test('rejects a signed token for a different device before it grants access',
      () async {
    final credentials = MemoryCredentials();
    final signedToken =
        await token(boundDevice: 'windows-other-install-87654321');
    final api = client(
      credentials,
      (uri, body) async => LicenseHttpResponse(
          200,
          jsonEncode({
            'token': signedToken,
            'revalidateAfterDays': 89,
          })),
    );

    await expectLater(
      api.activate('TEST-KEY', deviceId: deviceId),
      throwsA(isA<WorkersLicenseException>()),
    );
    expect(credentials.value, isNull);
  });
}
