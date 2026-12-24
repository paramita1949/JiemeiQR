import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:jiemei_secure_backup/src/license.dart';
import 'package:jiemei_secure_backup/src/native_crypto.dart';
import 'package:sodium/sodium.dart';
import 'package:test/test.dart';

void main() {
  late NativeCrypto crypto;
  late KeyPair issuer;
  late LicenseVerifier verifier;
  final now = DateTime.utc(2026, 12, 24);
  final device = List.filled(64, 'a').join();
  Map<String, Object?> payload() => {
    'format_version': 1,
    'key_id': 'test-issuer',
    'product': 'jiemei-windows',
    'license_id': 'license-a',
    'subject_id': 'subject-a',
    'device_key_hash': device,
    'issued_at': '2026-12-23T00:00:00Z',
    'not_before': '2026-12-24T00:00:00Z',
    'expires_at': '2027-03-24T00:00:00Z',
    'revision': 2,
    'features': ['inventory'],
  };
  Uint8List signText(
    String text, {
    String domain = 'JIEMEI-LICENSE-V1',
    bool separator = true,
    KeyPair? key,
  }) {
    final body = utf8.encode(text);
    final signature = crypto.sodium.crypto.sign.detached(
      message: Uint8List.fromList([
        ...utf8.encode(domain),
        if (separator) 0,
        ...body,
      ]),
      secretKey: (key ?? issuer).secretKey,
    );
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'payload_b64': base64Encode(body),
          'signature_b64': base64Encode(signature),
        }),
      ),
    );
  }

  Uint8List sign(Map<String, Object?> body) => signText(jsonEncode(body));
  SignedLicense verify(Uint8List bytes, {DateTime? at, int minimum = 0}) =>
      verifier.verify(
        bytes,
        subjectId: 'subject-a',
        deviceKeyHash: device,
        now: at ?? now,
        minimumRevision: minimum,
      );
  Matcher error(String code) =>
      throwsA(isA<LicenseException>().having((e) => e.code, 'code', code));

  setUpAll(() async {
    crypto = await NativeCrypto.open(
      libraryPath: Platform.environment['JIEMEI_TEST_SODIUM_DLL'],
    );
    issuer = crypto.sodium.crypto.sign.keyPair();
    verifier = LicenseVerifier(crypto, {'test-issuer': issuer.publicKey});
  });
  tearDownAll(() => issuer.dispose());

  group('signed offline license', () {
    test('returns all fields with UTC dates and immutable features', () {
      final license = verify(sign(payload()));
      expect(license.formatVersion, 1);
      expect(license.keyId, 'test-issuer');
      expect(license.product, 'jiemei-windows');
      expect(license.licenseId, 'license-a');
      expect(license.subjectId, 'subject-a');
      expect(license.scope, 'device');
      expect(license.deviceKeyHash, device);
      expect(license.issuedAt, DateTime.utc(2026, 12, 23));
      expect(license.notBefore, now);
      expect(license.expiresAt, DateTime.utc(2027, 3, 24));
      expect(license.expiresAt.isUtc, isTrue);
      expect(license.revision, 2);
      expect(license.features, ['inventory']);
      expect(() => license.features.add('other'), throwsUnsupportedError);
    });
    test('verifies original UTF8, not canonicalized JSON', () {
      final text = const JsonEncoder.withIndent('  ').convert(payload());
      expect(verify(signText(text)).revision, 2);
      final envelope = jsonDecode(utf8.decode(signText(text))) as Map;
      envelope['payload_b64'] = base64Encode(
        utf8.encode(jsonEncode(payload())),
      );
      expect(
        () => verify(Uint8List.fromList(utf8.encode(jsonEncode(envelope)))),
        error('invalid_signature'),
      );
    });
    test('requires exact domain and NUL separator', () {
      expect(
        () => verify(signText(jsonEncode(payload()), domain: 'OTHER')),
        error('invalid_signature'),
      );
      expect(
        () => verify(signText(jsonEncode(payload()), separator: false)),
        error('invalid_signature'),
      );
    });
    test('untrusted generated signer cannot authorize an account', () {
      final attacker = crypto.sodium.crypto.sign.keyPair();
      try {
        expect(
          () => verify(signText(jsonEncode(payload()), key: attacker)),
          error('invalid_signature'),
        );
      } finally {
        attacker.dispose();
      }
    });
    test(
      'missing/invalid issuer config fails closed; trust roots are copied',
      () {
        expect(() => LicenseVerifier(crypto, {}), error('trust_config'));
        expect(
          () => LicenseVerifier(crypto, {'issuer': Uint8List(31)}),
          error('trust_config'),
        );
        final key = Uint8List.fromList(issuer.publicKey);
        final keys = {'test-issuer': key};
        final fixed = LicenseVerifier(crypto, keys);
        key.fillRange(0, key.length, 0);
        keys.clear();
        expect(
          fixed
              .verify(
                sign(payload()),
                subjectId: 'subject-a',
                deviceKeyHash: device,
                now: now,
              )
              .revision,
          2,
        );
      },
    );
    test('key_id must name the fixed key that actually signed', () {
      expect(
        () => verify(sign(payload()..['key_id'] = 'new-key')),
        error('untrusted_key'),
      );
      final other = crypto.sodium.crypto.sign.keyPair();
      try {
        final fixed = LicenseVerifier(crypto, {
          'test-issuer': issuer.publicKey,
          'other': other.publicKey,
        });
        expect(
          () => fixed.verify(
            sign(payload()..['key_id'] = 'other'),
            subjectId: 'subject-a',
            deviceKeyHash: device,
            now: now,
          ),
          error('invalid_signature'),
        );
      } finally {
        other.dispose();
      }
    });
    for (final field in payload().keys) {
      test('requires $field', () {
        expect(
          () => verify(sign(payload()..remove(field))),
          error('invalid_schema'),
        );
      });
    }
    test('rejects unknown fields, nested objects and wrong types', () {
      for (final change in <Map<String, Object?>>[
        {'public_key': base64Encode(issuer.publicKey)},
        {'algorithm': 'Ed25519'},
        {'revision': '2'},
        {'revision': 2.0},
        {'format_version': true},
        {'features': 'inventory'},
        {
          'features': [1],
        },
        {
          'features': [
            {'name': 'inventory'},
          ],
        },
        {'subject_id': null},
        {'license_id': ''},
        {'device_key_hash': 'not-a-sha256'},
        {
          'features': ['inventory', 'inventory'],
        },
      ]) {
        expect(
          () => verify(sign(payload()..addAll(change))),
          error('invalid_schema'),
        );
      }
    });
    test('rejects product, subject and device mismatch', () {
      expect(
        () => verify(sign(payload()..['product'] = 'jiemei-android')),
        error('invalid_product'),
      );
      expect(
        () => verify(sign(payload()..['subject_id'] = 'self-created')),
        error('subject_mismatch'),
      );
      expect(
        () => verify(
          sign(payload()..['device_key_hash'] = List.filled(64, 'b').join()),
        ),
        error('device_mismatch'),
      );
    });
    test('rejects unsupported versions and nonpositive/stale revision', () {
      expect(
        () => verify(sign(payload()..['format_version'] = 3)),
        error('unsupported_format'),
      );
      for (final revision in [0, -1]) {
        expect(
          () => verify(sign(payload()..['revision'] = revision)),
          error('invalid_revision'),
        );
      }
      expect(
        () => verify(sign(payload()), minimum: 3),
        error('stale_revision'),
      );
      expect(verify(sign(payload()), minimum: 2).revision, 2);
    });
    test('rejects duplicate outer and escaped payload field names', () {
      final good = utf8.decode(sign(payload()));
      expect(
        () => verify(
          Uint8List.fromList(
            utf8.encode('{"payload_b64":"x",${good.substring(1)}'),
          ),
        ),
        error('duplicate_field'),
      );
      final duplicate = jsonEncode(
        payload(),
      ).replaceFirst('"revision":2', r'"revision":1,"revi\u0073ion":2');
      expect(() => verify(signText(duplicate)), error('duplicate_field'));
    });
    test('exact outer schema, canonical base64 and 64 byte signature', () {
      final outer =
          jsonDecode(utf8.decode(sign(payload()))) as Map<String, dynamic>;
      for (final change in <Map<String, Object?>>[
        {'extra': 1},
        {'payload_b64': 1},
        {'signature_b64': null},
      ]) {
        expect(
          () => verify(
            Uint8List.fromList(utf8.encode(jsonEncode({...outer, ...change}))),
          ),
          error('invalid_schema'),
        );
      }
      for (final value in ['%%%=', "${outer['payload_b64']}\n"]) {
        expect(
          () => verify(
            Uint8List.fromList(
              utf8.encode(jsonEncode({...outer, 'payload_b64': value})),
            ),
          ),
          error('invalid_base64'),
        );
      }
      expect(
        () => verify(
          Uint8List.fromList(
            utf8.encode(
              jsonEncode({
                ...outer,
                'signature_b64': base64Encode(Uint8List(63)),
              }),
            ),
          ),
        ),
        error('invalid_signature'),
      );
    });
    test('invalid UTF8/JSON/depth and >64KiB are typed errors', () {
      expect(() => verify(Uint8List.fromList([0xff])), error('invalid_json'));
      expect(
        () => verify(Uint8List.fromList(utf8.encode('{'))),
        error('invalid_json'),
      );
      expect(
        () => verify(signText('${'[' * 20}0${']' * 20}')),
        error('invalid_json'),
      );
      expect(() => verify(Uint8List(64 * 1024 + 1)), error('too_large'));
    });
    test('dates must be real UTC instants, not normalized/offset dates', () {
      for (final value in [
        '2026-12-24',
        '2026-12-24T00:00:00',
        '2026-12-24T00:00:00+00:00',
        '2026-02-30T00:00:00Z',
        '2026-12-24T24:00:00Z',
        '2026-12-24T00:00:60Z',
      ]) {
        expect(
          () => verify(sign(payload()..['not_before'] = value)),
          error('invalid_date'),
        );
      }
    });
    test(
      'issued <= not_before < expires, no future issue or >3 calendar months',
      () {
        for (final change in [
          {'issued_at': '2026-12-25T00:00:00Z'},
          {'expires_at': '2026-12-24T00:00:00Z'},
          {'expires_at': '2027-03-24T00:00:01Z'},
        ]) {
          expect(
            () => verify(sign(payload()..addAll(change))),
            error('invalid_date'),
          );
        }
        expect(
          () => verify(sign(payload()), at: DateTime.utc(2026, 12, 22)),
          error('invalid_date'),
        );
      },
    );
    test(
      'not_before inclusive; expires exclusive; local now uses same instant',
      () {
        expect(
          () => verify(
            sign(payload()),
            at: now.subtract(const Duration(seconds: 1)),
          ),
          error('not_yet_valid'),
        );
        expect(verify(sign(payload()), at: now.toLocal()).revision, 2);
        expect(
          () => verify(sign(payload()), at: DateTime.utc(2027, 3, 24)),
          error('expired'),
        );
      },
    );
    test('calendar-month cap clamps month ends rather than using 90 days', () {
      final body = payload()
        ..['issued_at'] = '2026-11-30T00:00:00Z'
        ..['not_before'] = '2026-11-30T00:00:00Z'
        ..['expires_at'] = '2027-02-28T00:00:00Z';
      expect(verify(sign(body)).revision, 2);
      body['expires_at'] = '2027-03-01T00:00:00Z';
      expect(() => verify(sign(body)), error('invalid_date'));
    });
  });

  group('explicit signed account scope v2', () {
    const approved = [
      'jm',
      'jm01',
      'jm02',
      'jm03',
      'jm04',
      'jm05',
      'jm06',
      'jm07',
      'jm08',
      'jm09',
      'jm10',
    ];
    Map<String, Object?> accountPayload([String subject = 'jm']) => {
      ...payload(),
      'format_version': 2,
      'scope': 'account',
      'subject_id': subject,
      'device_key_hash': null,
      'issued_at': '2026-12-24T00:00:00Z',
    };
    LicenseVerifier accountVerifier([Iterable<String> subjects = approved]) =>
        LicenseVerifier(crypto, {
          'test-issuer': issuer.publicKey,
        }, accountScopedSubjects: subjects);
    SignedLicense accountVerify(
      Uint8List bytes, {
      String subject = 'jm',
      String? deviceHash,
      DateTime? at,
      int minimum = 0,
    }) => accountVerifier().verify(
      bytes,
      subjectId: subject,
      deviceKeyHash: deviceHash ?? device,
      now: at ?? now,
      minimumRevision: minimum,
    );

    test(
      'real account signature works on different devices for all eleven subjects',
      () {
        for (final subject in approved) {
          final bytes = sign(accountPayload(subject));
          for (final hash in [device, List.filled(64, 'b').join()]) {
            final license = accountVerify(
              bytes,
              subject: subject,
              deviceHash: hash,
            );
            expect(license.formatVersion, 2);
            expect(license.scope, 'account');
            expect(license.deviceKeyHash, isNull);
            expect(license.expiresAt, DateTime.utc(2027, 3, 24));
          }
        }
      },
    );
    test(
      'empty opt-in rejects v2; immutable fixed policy rejects wildcard and other subjects',
      () {
        expect(
          () => verifier.verify(
            sign(accountPayload()),
            subjectId: 'jm',
            deviceKeyHash: device,
            now: now,
          ),
          error('subject_not_approved'),
        );
        for (final subject in [
          '*',
          'A',
          'account-a',
          'jm00',
          'jm11',
          'jm1',
          'JM',
        ]) {
          expect(
            () => accountVerifier([subject]),
            error('account_scope_config'),
          );
          expect(
            () =>
                accountVerify(sign(accountPayload(subject)), subject: subject),
            error(subject == '*' ? 'invalid_schema' : 'subject_not_approved'),
          );
        }
        final subjects = <String>['jm'];
        final fixed = accountVerifier(subjects);
        subjects.clear();
        expect(
          fixed
              .verify(
                sign(accountPayload()),
                subjectId: 'jm',
                deviceKeyHash: device,
                now: now,
              )
              .scope,
          'account',
        );
      },
    );
    test(
      'explicit version/schema/account/null binding required even when correctly signed',
      () {
        final wrongScope = accountPayload()..['scope'] = 'device';
        final bound = accountPayload()..['device_key_hash'] = device;
        expect(() => accountVerify(sign(wrongScope)), error('invalid_scope'));
        expect(() => accountVerify(sign(bound)), error('invalid_scope'));
        expect(
          () => accountVerify(sign(accountPayload()..remove('scope'))),
          error('invalid_schema'),
        );
        expect(
          () => accountVerify(sign(accountPayload()..['format_version'] = 3)),
          error('unsupported_format'),
        );
        expect(
          () => accountVerify(sign(accountPayload()..['format_version'] = 1)),
          error('invalid_schema'),
        );
        expect(
          () => accountVerify(sign(accountPayload('jm01'))),
          error('subject_mismatch'),
        );
      },
    );
    test(
      'changing scope/version/device/date without resigning fails authentication',
      () {
        final envelope = jsonDecode(utf8.decode(sign(accountPayload()))) as Map;
        for (final change in <String, Object?>{
          'scope': 'device',
          'format_version': 1,
          'device_key_hash': device,
          'subject_id': 'A',
          'issued_at': '2026-12-25T00:00:00Z',
          'not_before': '2026-12-25T00:00:00Z',
          'expires_at': '2028-03-24T00:00:00Z',
        }.entries) {
          final changed = accountPayload()..[change.key] = change.value;
          final altered = {
            ...envelope,
            'payload_b64': base64Encode(utf8.encode(jsonEncode(changed))),
          };
          expect(
            () => accountVerify(
              Uint8List.fromList(utf8.encode(jsonEncode(altered))),
            ),
            error('invalid_signature'),
          );
        }
      },
    );
    test(
      'exact three-calendar-month term is from issuance, not delayed activation',
      () {
        final delayed = accountPayload()
          ..['not_before'] = '2027-01-01T00:00:00Z';
        expect(
          accountVerify(sign(delayed), at: DateTime.utc(2027, 1, 1)).expiresAt,
          DateTime.utc(2027, 3, 24),
        );
        for (final end in [
          '2027-01-24T00:00:00Z',
          '2027-03-24T00:00:01Z',
          '2027-04-01T00:00:00Z',
        ]) {
          expect(
            () => accountVerify(sign(accountPayload()..['expires_at'] = end)),
            error('invalid_date'),
          );
        }
        final clamped = accountPayload()
          ..['issued_at'] = '2026-01-31T12:34:56Z'
          ..['not_before'] = '2026-01-31T12:34:56Z'
          ..['expires_at'] = '2026-04-30T12:34:56Z';
        expect(
          accountVerify(sign(clamped), at: DateTime.utc(2026, 2, 1)).expiresAt,
          DateTime.utc(2026, 4, 30, 12, 34, 56),
        );
      },
    );
    test('UTC expiry/revision/product/features checks remain mandatory', () {
      expect(
        () => accountVerify(
          sign(accountPayload()),
          at: DateTime.utc(2027, 3, 24),
        ),
        error('expired'),
      );
      expect(
        () => accountVerify(sign(accountPayload()), minimum: 3),
        error('stale_revision'),
      );
      expect(
        () => accountVerify(sign(accountPayload()..['product'] = 'other')),
        error('invalid_product'),
      );
      expect(
        () => accountVerify(sign(accountPayload()..['features'] = ['Bad'])),
        error('invalid_schema'),
      );
      expect(
        () => accountVerify(
          sign(accountPayload()..['expires_at'] = '2027-02-30T00:00:00Z'),
        ),
        error('invalid_date'),
      );
      expect(
        () => accountVerify(
          sign(accountPayload()..['not_before'] = '2026-12-25T00:00:00Z'),
        ),
        error('not_yet_valid'),
      );
    });
    test(
      'v1 device scope still rejects a wrong device with account opt-in enabled',
      () {
        final fixed = accountVerifier();
        expect(
          () => fixed.verify(
            sign(payload()),
            subjectId: 'subject-a',
            deviceKeyHash: List.filled(64, 'b').join(),
            now: now,
          ),
          error('device_mismatch'),
        );
        expect(
          fixed
              .verify(
                sign(payload()),
                subjectId: 'subject-a',
                deviceKeyHash: device,
                now: now,
              )
              .scope,
          'device',
        );
      },
    );
    test(
      'GitHub cache/refresh verifies account scope on every device and preserves floor',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'jiemei-account-test-',
        );
        try {
          final repository = GithubLicenseRepository(
            verifier: accountVerifier(),
            cacheFile: File('${directory.path}/license.json'),
            downloadUris: [
              Uri.parse(
                'https://raw.githubusercontent.com/fixture/licenses/main/licenses/jm.json',
              ),
            ],
            download: (_, __) async => sign(accountPayload()),
          );
          await repository.refresh(
            subjectId: 'jm',
            deviceKeyHash: device,
            now: now,
          );
          expect(
            (await repository.loadOffline(
              subjectId: 'jm',
              deviceKeyHash: List.filled(64, 'b').join(),
              now: now,
            )).scope,
            'account',
          );
          await expectLater(
            repository.loadOffline(
              subjectId: 'jm',
              deviceKeyHash: device,
              now: now,
              minimumRevision: 3,
            ),
            error('stale_revision'),
          );
        } finally {
          await directory.delete(recursive: true);
        }
      },
    );
  });

  group('ordinary rollback clock', () {
    test('high water advances; significant rollback is sticky', () {
      final ticks = _Ticks();
      final clock = LicenseClock(highWaterUtc: now, monotonic: ticks);
      expect(clock.observe(now), now);
      ticks.elapsed = const Duration(minutes: 10);
      expect(clock.observe(now.add(ticks.elapsed)), now.add(ticks.elapsed));
      expect(clock.highWaterUtc, now.add(ticks.elapsed));
      expect(() => clock.observe(now), error('clock_rollback'));
      expect(
        () => clock.observe(now.add(const Duration(hours: 1))),
        error('clock_rollback'),
      );
    });
    test('small jitter cannot extend expiry; monotonic elapsed drives UTC', () {
      final ticks = _Ticks();
      final clock = LicenseClock(highWaterUtc: now, monotonic: ticks);
      clock.observe(now);
      ticks.elapsed = const Duration(minutes: 2);
      expect(clock.observe(now), now.add(const Duration(minutes: 2)));
      expect(clock.observe(now.toLocal()), now.add(const Duration(minutes: 2)));
    });
    test('missing protected state and backward ticks fail closed', () {
      expect(
        () =>
            LicenseClock(highWaterUtc: null, monotonic: _Ticks()).observe(now),
        error('clock_state_missing'),
      );
      final ticks = _Ticks()..elapsed = const Duration(seconds: 10);
      final clock = LicenseClock(highWaterUtc: now, monotonic: ticks);
      ticks.elapsed = Duration.zero;
      expect(() => clock.observe(now), error('clock_rollback'));
    });
  });

  group('bounded GitHub download/cache', () {
    late Directory directory;
    late File cache;
    final uri = Uri.parse(
      'https://raw.githubusercontent.com/issuer/licenses/main/licenses/license-a.json',
    );
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('jiemei-license-test-');
      cache = File('${directory.path}/license.json');
    });
    tearDown(() async => directory.delete(recursive: true));
    GithubLicenseRepository repository({
      required LicenseDownload download,
      Duration timeout = const Duration(seconds: 1),
    }) => GithubLicenseRepository(
      verifier: verifier,
      cacheFile: cache,
      downloadUris: [uri],
      timeout: timeout,
      download: download,
    );
    test(
      'missing config/cache fails closed; explicit HTTPS routes only',
      () async {
        expect(
          () => GithubLicenseRepository(
            verifier: verifier,
            cacheFile: cache,
            downloadUris: [],
          ),
          error('download_config'),
        );
        for (final bad in [
          'http://raw.githubusercontent.com/a/b/main/licenses/a.json',
          'https://user:secret@raw.githubusercontent.com/a/b/main/licenses/a.json',
          'https://evil.example/licenses/a.json',
        ]) {
          expect(
            () => GithubLicenseRepository(
              verifier: verifier,
              cacheFile: cache,
              downloadUris: [Uri.parse(bad)],
            ),
            error('download_config'),
          );
        }
        final repo = repository(
          download: (u, t) async =>
              throw const LicenseException('download_failed'),
        );
        await expectLater(
          repo.loadOffline(
            subjectId: 'subject-a',
            deviceKeyHash: device,
            now: now,
          ),
          error('cache_missing'),
        );
      },
    );
    test(
      'verified download cached; daily offline use does not call network',
      () async {
        var calls = 0;
        final bytes = sign(payload());
        final repo = repository(
          download: (u, t) async {
            calls++;
            return bytes;
          },
        );
        expect(
          (await repo.refresh(
            subjectId: 'subject-a',
            deviceKeyHash: device,
            now: now,
          )).revision,
          2,
        );
        expect(await cache.readAsBytes(), bytes);
        expect(
          (await repo.loadOffline(
            subjectId: 'subject-a',
            deviceKeyHash: device,
            now: now.add(const Duration(days: 1)),
          )).revision,
          2,
        );
        expect(calls, 1);
      },
    );
    test(
      'bad/oversize/stale downloads never overwrite good cached bytes',
      () async {
        final good = sign(payload());
        await cache.writeAsBytes(good);
        for (final bytes in [
          Uint8List.fromList([0xff]),
          Uint8List(65537),
          sign(payload()..['revision'] = 1),
        ]) {
          final repo = repository(download: (u, t) async => bytes);
          await expectLater(
            repo.refresh(
              subjectId: 'subject-a',
              deviceKeyHash: device,
              now: now,
            ),
            throwsA(isA<LicenseException>()),
          );
          expect(await cache.readAsBytes(), good);
        }
        expect(await directory.list().length, 1);
      },
    );
    test(
      'unusable cached JSON/signature/identity permits verified online repair',
      () async {
        final good = sign(payload()..['revision'] = 3);
        for (final corrupted in [
          Uint8List.fromList(utf8.encode('{')),
          Uint8List.fromList([0xff]),
          signText(jsonEncode(payload()..['revision'] = 99), domain: 'OTHER'),
          sign(
            payload()
              ..['subject_id'] = 'other-subject'
              ..['revision'] = 99,
          ),
          sign(
            payload()
              ..['device_key_hash'] = List.filled(64, 'b').join()
              ..['revision'] = 99,
          ),
        ]) {
          await cache.writeAsBytes(corrupted);
          var calls = 0;
          final repo = repository(
            download: (u, t) async {
              calls++;
              return good;
            },
          );
          expect(
            (await repo.refresh(
              subjectId: 'subject-a',
              deviceKeyHash: device,
              now: now,
              minimumRevision: 3,
            )).revision,
            3,
          );
          expect(calls, 1);
          expect(await cache.readAsBytes(), good);
          expect(
            (await repo.loadOffline(
              subjectId: 'subject-a',
              deviceKeyHash: device,
              now: now,
              minimumRevision: 3,
            )).revision,
            3,
          );
        }
      },
    );
    test(
      'corrupt cache cannot reset protected revision floor or permit replay',
      () async {
        final corrupted = Uint8List.fromList(utf8.encode('{'));
        await cache.writeAsBytes(corrupted);
        var calls = 0;
        final repo = repository(
          download: (u, t) async {
            calls++;
            return sign(payload());
          },
        );
        await expectLater(
          repo.refresh(
            subjectId: 'subject-a',
            deviceKeyHash: device,
            now: now,
            minimumRevision: 3,
          ),
          error('stale_revision'),
        );
        expect(calls, 1);
        expect(await cache.readAsBytes(), corrupted);
        await expectLater(
          repo.loadOffline(
            subjectId: 'subject-a',
            deviceKeyHash: device,
            now: now,
            minimumRevision: 3,
          ),
          error('invalid_json'),
        );
      },
    );
    test(
      'genuine cache filesystem failure propagates without downloading',
      () async {
        final good = sign(payload());
        await cache.writeAsBytes(good);
        var calls = 0;
        final repo = GithubLicenseRepository(
          verifier: verifier,
          cacheFile: _FailingReadFile(cache.path),
          downloadUris: [uri],
          download: (u, t) async {
            calls++;
            return good;
          },
        );
        await expectLater(
          repo.refresh(
            subjectId: 'subject-a',
            deviceKeyHash: device,
            now: now,
            minimumRevision: 2,
          ),
          error('cache_io'),
        );
        expect(calls, 0);
        expect(await cache.readAsBytes(), good);
      },
    );
    test('expired cache retains revision floor for renewal', () async {
      final good = sign(payload());
      await cache.writeAsBytes(good);
      final at = DateTime.utc(2027, 3, 24);
      final renewed = payload()
        ..['issued_at'] = '2027-03-24T00:00:00Z'
        ..['not_before'] = '2027-03-24T00:00:00Z'
        ..['expires_at'] = '2027-06-24T00:00:00Z'
        ..['revision'] = 1;
      final repo = repository(download: (u, t) async => sign(renewed));
      await expectLater(
        repo.loadOffline(
          subjectId: 'subject-a',
          deviceKeyHash: device,
          now: at,
        ),
        error('expired'),
      );
      await expectLater(
        repo.refresh(subjectId: 'subject-a', deviceKeyHash: device, now: at),
        error('stale_revision'),
      );
      expect(await cache.readAsBytes(), good);
      renewed['revision'] = 3;
      expect(
        (await repo.refresh(
          subjectId: 'subject-a',
          deviceKeyHash: device,
          now: at,
        )).revision,
        3,
      );
    });
    test(
      'official then configured accelerator; attempt timeout bounded',
      () async {
        final accelerator = Uri.parse(
          'https://approved.example/licenses/license-a.json',
        );
        final attempted = <Uri>[];
        final repo = GithubLicenseRepository(
          verifier: verifier,
          cacheFile: cache,
          downloadUris: [uri, accelerator],
          timeout: const Duration(milliseconds: 10),
          download: (u, t) async {
            attempted.add(u);
            if (u == uri) return Completer<Uint8List>().future;
            return sign(payload());
          },
        );
        expect(
          (await repo.refresh(
            subjectId: 'subject-a',
            deviceKeyHash: device,
            now: now,
          )).revision,
          2,
        );
        expect(attempted, [uri, accelerator]);
      },
    );
    test('timeout preserves valid offline cache', () async {
      final good = sign(payload());
      await cache.writeAsBytes(good);
      final repo = repository(
        timeout: const Duration(milliseconds: 10),
        download: (u, t) => Completer<Uint8List>().future,
      );
      await expectLater(
        repo.refresh(subjectId: 'subject-a', deviceKeyHash: device, now: now),
        error('download_timeout'),
      );
      expect(await cache.readAsBytes(), good);
      expect(
        (await repo.loadOffline(
          subjectId: 'subject-a',
          deviceKeyHash: device,
          now: now,
        )).revision,
        2,
      );
    });
  });
}

class _Ticks implements LicenseMonotonicClock {
  @override
  Duration elapsed = Duration.zero;
}

/// Inject a real FileSystemException without OS-specific permission setup.
class _FailingReadFile implements File {
  _FailingReadFile(this.path);
  @override
  final String path;
  @override
  Future<int> length() async =>
      throw FileSystemException('test read failure', path);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
