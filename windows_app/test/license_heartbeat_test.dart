import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:qrscan_windows/features/security/license_heartbeat.dart';
import 'package:sodium_libs/sodium_libs_sumo.dart';

void main() {
  late NativeCrypto crypto;
  late KeyPair issuer;
  late KeyPair attacker;
  final starts = DateTime.utc(2026, 12, 24);
  final expires = DateTime.utc(2027, 3, 24);
  final device = List.filled(64, 'a').join();
  final nonce = List.filled(32, 'b').join();
  final hosts = [
    Uri.parse('https://primary.example'),
    Uri.parse('https://secondary.example'),
    Uri.parse('https://tertiary.example'),
  ];
  Matcher failure(String code) => throwsA(
      isA<LicenseException>().having((e) => e.code, 'safe error code', code));

  setUpAll(() async {
    crypto = await NativeCrypto.open(
        libraryPath: Platform.environment['JIEMEI_TEST_SODIUM_DLL']);
    // Deterministic TEST-ONLY seeds. Verification uses real native Ed25519.
    KeyPair pair(int byte) {
      final seed =
          crypto.sodium.secureCopy(Uint8List.fromList(List.filled(32, byte)));
      try {
        return crypto.sodium.crypto.sign.seedKeyPair(seed);
      } finally {
        seed.dispose();
      }
    }

    issuer = pair(0);
    attacker = pair(1);
  });
  tearDownAll(() {
    issuer.dispose();
    attacker.dispose();
  });

  Map<String, Object?> envelope(String domain, List<int> payload,
      {KeyPair? signer}) {
    final signature = crypto.sodium.crypto.sign.detached(
      message: Uint8List.fromList([...utf8.encode(domain), 0, ...payload]),
      secretKey: (signer ?? issuer).secretKey,
    );
    return {
      'payload_b64': base64Encode(payload),
      'signature_b64': base64Encode(signature),
    };
  }

  Map<String, Object?> lease({
    String subject = 'account-a',
    String? boundDevice,
    DateTime? end,
    KeyPair? signer,
    Map<String, Object?> extra = const {},
  }) =>
      envelope(
          'JIEMEI-LICENSE-V1',
          utf8.encode(jsonEncode({
            'format_version': 1,
            'key_id': 'jiemei-issuer-v1',
            'product': 'jiemei-windows',
            'license_id': 'test-heartbeat-lease',
            'subject_id': subject,
            'device_key_hash': boundDevice ?? device,
            'issued_at': starts.toIso8601String(),
            'not_before': starts.toIso8601String(),
            'expires_at': (end ?? expires).toIso8601String(),
            'revision': 2,
            'features': ['inventory'],
            ...extra,
          })),
          signer: signer);

  Uint8List signed({
    String status = 'enabled',
    String? responseNonce,
    DateTime? time,
    Map<String, Object?>? license,
    KeyPair? signer,
    String domain = 'JIEMEI-HEARTBEAT-V1',
    Map<String, Object?> extra = const {},
  }) =>
      Uint8List.fromList(utf8.encode(jsonEncode(envelope(
          domain,
          utf8.encode(jsonEncode({
            'format_version': 1,
            'key_id': 'jiemei-issuer-v1',
            'product': 'jiemei-windows',
            'subject_id': 'account-a',
            'device_key_hash': device,
            'nonce': responseNonce ?? nonce,
            'server_time': (time ?? starts).toIso8601String(),
            'revision': 7,
            'status': status,
            'license': status == 'enabled' ? (license ?? lease()) : license,
            ...extra,
          })),
          signer: signer))));

  LicenseHeartbeat create({LicenseDownload? download, List<Uri>? endpoints}) =>
      LicenseHeartbeat.forTesting(
        crypto: crypto,
        publicKey: base64Encode(issuer.publicKey),
        hosts: endpoints ?? hosts,
        download:
            download ?? (_, __) async => throw StateError('No real network'),
      );
  LicenseHeartbeatReceipt verify(Uint8List bytes) => create()
      .verify(bytes, subject: 'account-a', deviceHash: device, nonce: nonce);

  test(
      'three hosts fail over transport failure and forged signature to signed enable',
      () async {
    final calls = <Uri>[];
    final heartbeat = create(download: (uri, timeout) async {
      calls.add(uri);
      expect(timeout, const Duration(seconds: 10));
      if (uri.host == hosts[0].host) {
        throw const SocketException('fixture offline');
      }
      if (uri.host == hosts[1].host) return signed(signer: attacker);
      return signed();
    });
    final receipt = await heartbeat.request(
        subject: 'account-a', deviceHash: device, nonce: nonce);
    expect(calls.map((u) => u.host), hosts.map((u) => u.host));
    for (final uri in calls) {
      expect(uri.scheme, 'https');
      expect(uri.path, '/api/heartbeat/account-a');
      expect(uri.queryParameters, {'nonce': nonce, 'device': device});
    }
    expect(receipt.isEnabled, isTrue);
    expect(receipt.revision, 7);
    expect(receipt.serverTime, starts);
  });

  test('three failed transports are unavailable, never a signed denial',
      () async {
    final calls = <Uri>[];
    final heartbeat = create(download: (uri, _) async {
      calls.add(uri);
      throw const HttpException('fixture 403/503');
    });
    await expectLater(
        heartbeat.request(
            subject: 'account-a', deviceHash: device, nonce: nonce),
        failure('heartbeat_unavailable'));
    expect(calls.length, 3);
  });

  test('forgery followed by transport failures retains signature error',
      () async {
    final heartbeat = create(download: (uri, _) async {
      if (uri.host == hosts.first.host) return signed(signer: attacker);
      throw const SocketException('offline');
    });
    await expectLater(
        heartbeat.request(
            subject: 'account-a', deviceHash: device, nonce: nonce),
        failure('heartbeat_invalid_signature'));
  });

  test('wrong nonce fails over to a matching nonce on the next host', () async {
    final calls = <Uri>[];
    final heartbeat = create(download: (uri, _) async {
      calls.add(uri);
      return signed(
          responseNonce:
              calls.length == 1 ? List.filled(32, 'c').join() : nonce);
    });
    expect(
        (await heartbeat.request(
                subject: 'account-a', deviceHash: device, nonce: nonce))
            .nonce,
        nonce);
    expect(calls.length, 2);
  });

  test(
      'native verification rejects an attacker key and a wrong signature domain',
      () {
    expect(() => verify(signed(signer: attacker)),
        failure('heartbeat_invalid_signature'));
    expect(() => verify(signed(domain: 'JIEMEI-LICENSE-V1')),
        failure('heartbeat_invalid_signature'));
    final forged = jsonDecode(utf8.decode(signed())) as Map<String, dynamic>;
    forged['signature_b64'] = base64Encode(Uint8List(64));
    expect(() => verify(Uint8List.fromList(utf8.encode(jsonEncode(forged)))),
        failure('heartbeat_invalid_signature'));
  });

  test('signed receipt still requires a trusted, device-bound inner license',
      () {
    expect(() => verify(signed(license: lease(signer: attacker))),
        failure('invalid_signature'));
    expect(() => verify(signed(license: lease(subject: 'account-b'))),
        failure('subject_mismatch'));
    expect(
        () => verify(
            signed(license: lease(boundDevice: List.filled(64, 'c').join()))),
        failure('device_mismatch'));
    expect(() => verify(signed(extra: {'license': null})),
        failure('heartbeat_invalid_license'));
  });

  test('exact UTC expiry and not-before are checked against signed server time',
      () {
    expect(() => verify(signed(time: expires)), failure('expired'));
    expect(
        () => verify(signed(
                license: lease(extra: {
              'not_before':
                  starts.add(const Duration(days: 1)).toIso8601String(),
            }))),
        failure('not_yet_valid'));
    expect(
        verify(signed(time: expires.subtract(const Duration(microseconds: 1))))
            .isEnabled,
        isTrue);
  });

  for (final sample in [
    ({'subject_id': 'account-b'}, 'subject_mismatch'),
    ({'device_key_hash': List.filled(64, 'c').join()}, 'device_mismatch'),
    ({'nonce': List.filled(32, 'c').join()}, 'heartbeat_nonce'),
    ({'revision': -1}, 'heartbeat_invalid_revision'),
    ({'revision': 0x20000000000000}, 'heartbeat_invalid_revision'),
    ({'revision': 1.5}, 'heartbeat_invalid_revision'),
    ({'server_time': '2026-02-30T00:00:00Z'}, 'heartbeat_invalid_date'),
    ({'server_time': '2026-12-24T00:00:00+00:00'}, 'heartbeat_invalid_date'),
    ({'status': 'offline'}, 'heartbeat_invalid_status'),
    ({'key_id': 'attacker'}, 'heartbeat_invalid_schema'),
    ({'product': 'other-product'}, 'heartbeat_invalid_schema'),
    ({'public_key': 'attacker'}, 'heartbeat_invalid_schema'),
  ]) {
    test('authenticated payload rejects ${sample.$1.keys.single}', () {
      expect(() => verify(signed(extra: sample.$1)), failure(sample.$2));
    });
  }

  for (final status in ['disabled', 'expired', 'unapproved']) {
    test('signed $status is a denial without a license', () {
      final receipt = verify(signed(status: status));
      expect(receipt.outcome, LicenseHeartbeatOutcome.values.byName(status));
      expect(receipt.deniedCode, 'license_$status');
      expect(receipt.licenseBytes, isNull);
      expect(() => verify(signed(status: status, license: lease())),
          failure('heartbeat_invalid_license'));
    });
  }

  test(
      'stored verification authenticates history but cannot replay a fresh nonce',
      () {
    final bytes = signed();
    expect(
        create()
            .verifyStored(bytes, subject: 'account-a', deviceHash: device)
            .nonce,
        nonce);
    expect(
        () => create().verify(bytes,
            subject: 'account-a',
            deviceHash: device,
            nonce: List.filled(32, 'c').join()),
        failure('heartbeat_nonce'));
    expect(
        () => create().verifyStored(signed(signer: attacker),
            subject: 'account-a', deviceHash: device),
        failure('heartbeat_invalid_signature'));
    final receipt = verify(bytes);
    receipt.bytes.fillRange(0, receipt.bytes.length, 0);
    receipt.licenseBytes!.fillRange(0, receipt.licenseBytes!.length, 0);
    expect(verify(receipt.bytes).isEnabled, isTrue);
    expect(receipt.licenseBytes!.first, 123);
  });

  test('bounded hosts and invalid requests fail before transport', () async {
    for (final endpoints in [
      <Uri>[],
      List.filled(4, hosts.first),
      [Uri.parse('http://primary.example')],
      [Uri.parse('https://user@primary.example')],
      [Uri.parse('https://primary.example:444')],
      [Uri.parse('https://primary.example/path')],
      [Uri.parse('https://primary.example?q=1')],
      [Uri.parse('https://primary.example/#fragment')],
    ]) {
      expect(() => create(endpoints: endpoints), failure('license_config'));
    }
    var calls = 0;
    final heartbeat = create(download: (_, __) async {
      calls++;
      return signed();
    });
    for (final subject in [
      '',
      '../account',
      'account-a${String.fromCharCode(10)}'
    ]) {
      await expectLater(
          heartbeat.request(subject: subject, deviceHash: device, nonce: nonce),
          failure('heartbeat_request'));
    }
    await expectLater(
        heartbeat.request(
            subject: 'account-a', deviceHash: 'bad', nonce: nonce),
        failure('heartbeat_request'));
    await expectLater(
        heartbeat.request(
            subject: 'account-a', deviceHash: device, nonce: 'bad'),
        failure('heartbeat_request'));
    expect(calls, 0);
  });

  test('oversized envelope is rejected before parsing', () {
    expect(() => verify(Uint8List(LicenseHeartbeat.maximumBytes + 1)),
        failure('heartbeat_too_large'));
  });
}
