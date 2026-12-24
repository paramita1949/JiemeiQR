import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:sodium_libs/sodium_libs_sumo.dart';

import 'package:qrscan_windows/features/security/license_controller.dart';
import 'package:qrscan_windows/features/security/license_heartbeat.dart';
import 'package:qrscan_windows/features/security/license_public_config.dart'
    as public_config;

void main() {
  late NativeCrypto crypto;
  late KeyPair issuer;
  late Directory root;
  late _Store store;
  late _Ticks ticks;
  late DateTime now;
  late List<LicenseController> controllers;
  late List<Uri> requests;
  late Future<Uint8List> Function(Uri) reply;
  final starts = DateTime.utc(2026, 12, 24);
  final expires = DateTime.utc(2027, 3, 24);
  Matcher failure(String code) => throwsA(
      isA<LicenseException>().having((e) => e.code, 'safe error code', code));

  setUpAll(() async {
    crypto = await NativeCrypto.open(
        libraryPath: Platform.environment['JIEMEI_TEST_SODIUM_DLL']);
    // Deterministic TEST-ONLY signing seed, not a real/private issuer credential.
    final seed = crypto.sodium.secureCopy(Uint8List(32));
    try {
      issuer = crypto.sodium.crypto.sign.seedKeyPair(seed);
    } finally {
      seed.dispose();
    }
  });
  tearDownAll(() => issuer.dispose());
  setUp(() async {
    root = await Directory.systemTemp
        .createTemp('jiemei-license-controller-test-');
    store = _Store();
    ticks = _Ticks();
    now = starts;
    controllers = [];
    requests = [];
    reply = (_) async => throw const LicenseException('download_failed');
  });
  tearDown(() async {
    for (final controller in controllers) {
      controller.dispose();
    }
    await root.delete(recursive: true);
  });

  LicenseController create({
    String repository = 'fixture-owner/licenses',
    String? publicKey,
    List<Uri> accelerators = const [],
    bool dpapi = false,
    bool withHeartbeat = false,
    Iterable<String> accountScopedSubjects = const [],
  }) {
    final controller = LicenseController.forTesting(
      root: root,
      crypto: crypto,
      repository: repository,
      publicKey: publicKey ?? base64Encode(issuer.publicKey),
      protectedStore: dpapi ? null : store,
      now: () => now,
      monotonic: ticks,
      accelerators: accelerators,
      accountScopedSubjects: accountScopedSubjects,
      heartbeat: withHeartbeat
          ? LicenseHeartbeat.forTesting(
              crypto: crypto,
              publicKey: publicKey ?? base64Encode(issuer.publicKey),
              hosts: [
                Uri.parse('https://primary.example'),
                Uri.parse('https://secondary.example'),
                Uri.parse('https://tertiary.example'),
              ],
              accountScopedSubjects: accountScopedSubjects,
              download: (uri, _) async {
                requests.add(uri);
                return reply(uri);
              },
            )
          : null,
      download: (uri, _) async {
        if (withHeartbeat) throw StateError('Heartbeat must not use GitHub');
        requests.add(uri);
        return reply(uri);
      },
    );
    controllers.add(controller);
    return controller;
  }

  Uint8List signed(
    String device, {
    String subject = 'account-a',
    int revision = 2,
    DateTime? start,
    DateTime? end,
    String keyId = 'jiemei-issuer-v1',
    Map<String, Object?> extra = const {},
  }) {
    final beginning = start ?? starts;
    final payload = utf8.encode(jsonEncode({
      'format_version': 1,
      'key_id': keyId,
      'product': 'jiemei-windows',
      'license_id': 'fixture-license',
      'subject_id': subject,
      'device_key_hash': device,
      'issued_at':
          beginning.subtract(const Duration(days: 1)).toIso8601String(),
      'not_before': beginning.toIso8601String(),
      'expires_at': (end ?? expires).toIso8601String(),
      'revision': revision,
      'features': ['inventory'],
      ...extra,
    }));
    final signature = crypto.sodium.crypto.sign.detached(
      message: Uint8List.fromList(
          [...utf8.encode('JIEMEI-LICENSE-V1'), 0, ...payload]),
      secretKey: issuer.secretKey,
    );
    return Uint8List.fromList(utf8.encode(jsonEncode({
      'payload_b64': base64Encode(payload),
      'signature_b64': base64Encode(signature),
    })));
  }

  Future<LicenseController> activate() async {
    final controller = create();
    reply = (_) async => signed(controller.deviceHash);
    await controller.authorize('account-a');
    return controller;
  }

  Uint8List signedHeartbeat(
    Uri uri, {
    String status = 'enabled',
    int revision = 7,
    int leaseRevision = 2,
    DateTime? serverTime,
    DateTime? leaseStart,
    DateTime? leaseEnd,
    String? nonce,
    String? subject,
    Map<String, Object?> leaseExtra = const {},
    bool forged = false,
  }) {
    final account = subject ?? uri.pathSegments.last;
    final payload = utf8.encode(jsonEncode({
      'format_version': 1,
      'key_id': 'jiemei-issuer-v1',
      'product': 'jiemei-windows',
      'subject_id': account,
      'device_key_hash': uri.queryParameters['device'],
      'nonce': nonce ?? uri.queryParameters['nonce'],
      'server_time': (serverTime ?? starts).toIso8601String(),
      'revision': revision,
      'status': status,
      'license': status == 'enabled'
          ? jsonDecode(utf8.decode(signed(uri.queryParameters['device']!,
              subject: account,
              revision: leaseRevision,
              start: leaseStart,
              end: leaseEnd,
              extra: leaseExtra)))
          : null,
    }));
    final signature = crypto.sodium.crypto.sign.detached(
      message: Uint8List.fromList([
        ...utf8.encode('JIEMEI-HEARTBEAT-V1'),
        0,
        ...payload,
      ]),
      secretKey: issuer.secretKey,
    );
    if (forged) signature[0] ^= 1;
    return Uint8List.fromList(utf8.encode(jsonEncode({
      'payload_b64': base64Encode(payload),
      'signature_b64': base64Encode(signature),
    })));
  }

  Future<LicenseController> activateHeartbeat({bool dpapi = false}) async {
    final controller = create(withHeartbeat: true, dpapi: dpapi);
    reply = (uri) async => signedHeartbeat(uri);
    await controller.authorize('account-a');
    return controller;
  }

  test('bundled production config contains only the Booyong public trust root',
      () {
    expect(public_config.licenseRepository, 'Booyong/JIEMEI-LICENSES');
    final separator = public_config.licensePublicKey.lastIndexOf(':');
    expect(separator, greaterThan(0));
    final encoded = public_config.licensePublicKey.substring(separator + 1);
    expect(base64Decode(encoded).length, 32);
    expect(base64Encode(base64Decode(encoded)), encoded);
    expect(public_config.licensePublicKeySha256,
        matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(sha256.convert(base64Decode(encoded)).toString(),
        public_config.licensePublicKeySha256);
    expect(public_config.licenseAccelerators.length, lessThanOrEqualTo(3));
  });

  test('production uses bundled defaults or explicit compile-time overrides',
      () {
    const repository = String.fromEnvironment('JIEMEI_LICENSE_REPOSITORY',
        defaultValue: public_config.licenseRepository);
    const publicKey = String.fromEnvironment('JIEMEI_LICENSE_PUBLIC_KEY',
        defaultValue: public_config.licensePublicKey);
    if (repository.isEmpty || publicKey.isEmpty) {
      expect(LicenseController.productionReady, isFalse);
      expect(() => LicenseController(root: root, crypto: crypto),
          failure('license_config'));
      expect(Directory('${root.path}/.license').existsSync(), isFalse);
      return;
    }
    expect(LicenseController.productionReady, isTrue);
    final config =
        LicenseController.productionConfigurationForTesting('account-a');
    var slug = repository.contains('://')
        ? Uri.parse(repository).pathSegments.join('/')
        : repository;
    if (slug.endsWith('.git')) slug = slug.substring(0, slug.length - 4);
    expect(config.repository, slug);
    expect(config.publicKey,
        publicKey.contains(':') ? publicKey : 'jiemei-issuer-v1:$publicKey');
    final name = sha256.convert(utf8.encode('account-a')).toString();
    expect(config.downloadUris.first.toString(),
        'https://raw.githubusercontent.com/$slug/main/licenses/$name.json');
    expect(() => config.downloadUris.clear(), throwsUnsupportedError);
    const override = String.fromEnvironment('JIEMEI_LICENSE_ACCELERATORS');
    final approved = const bool.hasEnvironment('JIEMEI_LICENSE_ACCELERATORS')
        ? (override.isEmpty ? <String>[] : override.split(';'))
        : public_config.licenseAccelerators;
    expect(config.downloadUris.length, approved.length + 1);
    for (var i = 0; i < approved.length; i++) {
      final prefix = approved[i].toString().replaceFirst(RegExp(r'/+$'), '');
      expect(config.downloadUris[i + 1].toString(),
          '$prefix/${config.downloadUris.first}');
    }
  });

  test(
      'production constructor establishes protected device but no offline trial',
      () {
    if (!LicenseController.productionReady) {
      expect(() => LicenseController(root: root, crypto: crypto),
          failure('license_config'));
      return;
    }
    final controller = LicenseController(root: root, crypto: crypto);
    controllers.add(controller);
    expect(controller.deviceHash, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(() => controller.requireCachedValid('jm'),
        failure('license_online_required'));
    expect(File('${root.path}/.license/state.dpapi').existsSync(), isTrue);
  }, skip: !Platform.isWindows);

  test('a runtime license cannot advertise a replacement production public key',
      () async {
    if (!LicenseController.productionReady) {
      expect(
          () =>
              LicenseController.productionConfigurationForTesting('account-a'),
          failure('license_config'));
      return;
    }
    final config =
        LicenseController.productionConfigurationForTesting('account-a');
    final controller = LicenseController.forTesting(
      root: root,
      crypto: crypto,
      repository: config.repository,
      publicKey: config.publicKey,
      protectedStore: store,
      now: () => now,
      monotonic: ticks,
      download: (_, __) async => signed(List.filled(64, 'a').join(),
          extra: {'public_key': base64Encode(issuer.publicKey)}),
    );
    controllers.add(controller);
    await expectLater(
        controller.authorize('account-a'), failure('invalid_signature'));
    expect(store.body['license'], isNull);
    expect(
        LicenseController.productionConfigurationForTesting('account-a')
            .publicKey,
        config.publicKey);
  });

  test('repository, fixed public key and accelerators are validated', () {
    for (final repository in [
      '',
      'owner',
      'owner/..',
      'owner/repo/extra',
      'owner/repo\n',
      'http://github.com/owner/repo',
      'https://evil.example/owner/repo',
      'https://user@github.com/owner/repo',
      'https://github.com/owner/repo?token=x',
      'https://github.com/owner/%2e%2e',
    ]) {
      expect(() => create(repository: repository), failure('license_config'));
    }
    for (final key in ['', 'bad', base64Encode(Uint8List(31))]) {
      expect(() => create(publicKey: key), failure('license_config'));
    }
    for (final accelerator in [
      'http://accel.example',
      'https://u@accel.example',
      'https://accel.example/?q=x',
      'https://accel.example:444',
    ]) {
      expect(() => create(accelerators: [Uri.parse(accelerator)]),
          failure('license_config'));
    }
    expect(
        () => create(
            accelerators: List.filled(4, Uri.parse('https://accel.example'))),
        failure('license_config'));
  });

  test(
      'compiled account policy is exactly eleven subjects, never A or wildcard',
      () {
    expect(public_config.approvedLicenseAccounts, [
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
    ]);
    expect(public_config.approvedLicenseAccounts, isNot(contains('A')));
    expect(public_config.approvedLicenseAccounts, isNot(contains('*')));
  });

  test('server approval for other subjects uses only a local heartbeat seam',
      () async {
    final controller = create(
        withHeartbeat: true,
        accountScopedSubjects: public_config.approvedLicenseAccounts);
    reply = (uri) async => signedHeartbeat(uri, status: 'unapproved');
    await expectLater(
        controller.authorize('account-a'), failure('license_unapproved'));
    expect(() => controller.requireCachedValid('account-a'),
        failure('license_unapproved'));
    expect(store.body['denial_floor'], 7);
    reply = (uri) async => signedHeartbeat(uri, revision: 8);
    await controller.authorize('account-a');
    controller.requireCachedValid('account-a');
    expect(store.body['denial_code'], isNull);
    expect(store.body['denial_floor'], 7);
    expect(requests.length, 2);
    expect(requests.every((uri) => uri.host == 'primary.example'), isTrue);
    expect(File('${root.path}/.license/signed.json').existsSync(), isFalse);
  });

  test('monitoring a reopened valid heartbeat cache makes no login request',
      () async {
    final initial = await activateHeartbeat();
    initial.dispose();
    requests.clear();
    reply = (_) async => throw StateError('Local login must not use transport');
    final reopened = create(withHeartbeat: true);
    reopened.startMonitoring('account-a');
    reopened.requireCachedValid('account-a');
    expect(requests, isEmpty);
  });

  test('saved password uses user DPAPI and can be cleared', () async {
    final passwords = WindowsSavedPasswordStore(root);
    expect(await passwords.read(), isNull);
    await passwords.write('fixture-local-password');
    expect(await passwords.read(), 'fixture-local-password');
    await passwords.write('fixture-replacement-password');
    expect(await passwords.read(), 'fixture-replacement-password');
    final bytes =
        await File('${root.path}/security/saved-login.bin').readAsBytes();
    expect(utf8.decode(bytes, allowMalformed: true),
        isNot(contains('fixture-replacement-password')));
    await passwords.write(null);
    expect(await passwords.read(), isNull);
  }, skip: !Platform.isWindows);

  test('vault master key is stored in a separate current-user DPAPI file',
      () async {
    final keys = WindowsVaultKeyStore(root);
    expect(await keys.read(), isNull);
    final original = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final persisted = Uint8List.fromList(original);
    await keys.write(persisted);
    expect(persisted, everyElement(0));
    final reopened = await WindowsVaultKeyStore(root).read();
    expect(reopened, original);
    final encrypted =
        await File('${root.path}/security/vault-key.dpapi').readAsBytes();
    expect(utf8.decode(encrypted, allowMalformed: true),
        isNot(contains(base64Encode(original))));
    await keys.write(null);
    expect(await keys.read(), isNull);
    reopened!.fillRange(0, reopened.length, 0);
    original.fillRange(0, original.length, 0);
  }, skip: !Platform.isWindows);

  test('account scope authorizes different devices using the same signed bytes',
      () async {
    final first =
        create(accountScopedSubjects: public_config.approvedLicenseAccounts);
    final bytes = signed(first.deviceHash, subject: 'jm', extra: {
      'format_version': 2,
      'scope': 'account',
      'device_key_hash': null,
      'issued_at': starts.toIso8601String(),
    });
    reply = (_) async => bytes;
    await first.authorize('jm');
    first.requireCachedValid('jm');
    final otherRoot =
        await Directory.systemTemp.createTemp('jiemei-account-second-test-');
    LicenseController? other;
    try {
      other = LicenseController.forTesting(
        root: otherRoot,
        crypto: crypto,
        repository: 'fixture-owner/licenses',
        publicKey: base64Encode(issuer.publicKey),
        protectedStore: _Store(),
        now: () => now,
        monotonic: _Ticks(),
        accountScopedSubjects: public_config.approvedLicenseAccounts,
        download: (_, __) async => bytes,
      );
      expect(other.deviceHash, isNot(first.deviceHash));
      await other.authorize('jm');
      other.requireCachedValid('jm');
      expect(requests.length, 1);
    } finally {
      other?.dispose();
      await otherRoot.delete(recursive: true);
    }
  });

  test('account opt-in cannot authorize A and v1 still binds the device',
      () async {
    final controller =
        create(accountScopedSubjects: public_config.approvedLicenseAccounts);
    reply = (_) async => signed(controller.deviceHash, subject: 'A', extra: {
          'format_version': 2,
          'scope': 'account',
          'device_key_hash': null,
          'issued_at': starts.toIso8601String(),
        });
    await expectLater(
        controller.authorize('A'), failure('subject_not_approved'));
    reply = (_) async => signed(List.filled(64, 'a').join(), subject: 'jm');
    await expectLater(controller.authorize('jm'), failure('device_mismatch'));
    expect(store.body['license'], isNull);
  });

  test(
      'first activation uses opaque SHA256 subject path, then approved acceleration',
      () async {
    final controller = create(
        repository: 'https://github.com/fixture-owner/licenses.git',
        accelerators: [Uri.parse('https://approved.example/')]);
    reply = (uri) async {
      if (uri.host == 'raw.githubusercontent.com') {
        throw const LicenseException('download_failed');
      }
      return signed(controller.deviceHash);
    };
    await controller.requireValid('account-a');
    final name = sha256.convert(utf8.encode('account-a')).toString();
    final raw =
        'https://raw.githubusercontent.com/fixture-owner/licenses/main/licenses/$name.json';
    expect(requests.map((u) => u.toString()).toList(),
        [raw, 'https://approved.example/$raw']);
    expect(store.body['subject'], 'account-a');
    expect(store.body['floor'], 2);
    expect(store.body['license'], isNotNull);
    expect(
        controller.deviceHash,
        sha256
            .convert(base64Decode(store.body['secret'] as String))
            .toString());
  });

  test(
      'cached account/device/license survives restart and needs no daily network',
      () async {
    final first = await activate();
    final device = first.deviceHash;
    first.dispose();
    reply = (_) async => throw StateError('Offline checks must not download');
    final reopened = create();
    expect(reopened.deviceHash, device);
    await reopened.requireValid('account-a');
    reopened.requireCachedValid('account-a');
    expect(requests.length, 1);
    expect(() => reopened.requireCachedValid('account-b'),
        failure('subject_mismatch'));
  });

  test('first activation outage cannot create a local trial', () async {
    final controller = create();
    await expectLater(
        controller.authorize('account-a'), failure('download_failed'));
    expect(() => controller.requireCachedValid('account-a'),
        failure('license_online_required'));
    expect(store.body['floor'], 0);
    expect(store.body['license'], isNull);
  });

  test(
      'forged signature, wrong account/device and license-provided key rejected',
      () async {
    final controller = create();
    for (final sample in [
      (signed(controller.deviceHash, subject: 'account-b'), 'subject_mismatch'),
      (signed(List.filled(64, 'a').join()), 'device_mismatch'),
      (
        signed(controller.deviceHash,
            extra: {'public_key': base64Encode(issuer.publicKey)}),
        'invalid_schema'
      ),
      (signed(controller.deviceHash, keyId: 'untrusted'), 'untrusted_key'),
    ]) {
      reply = (_) async => sample.$1;
      await expectLater(controller.authorize('account-a'), failure(sample.$2));
    }
    final forged =
        jsonDecode(utf8.decode(signed(controller.deviceHash))) as Map;
    forged['signature_b64'] = base64Encode(Uint8List(64));
    reply = (_) async => Uint8List.fromList(utf8.encode(jsonEncode(forged)));
    await expectLater(
        controller.authorize('account-a'), failure('invalid_signature'));
    expect(store.body['license'], isNull);
  });

  test(
      'exact UTC expiry blocks sync operations; renewal must fetch signed GitHub bytes',
      () async {
    final controller = await activate();
    now = expires;
    expect(
        () => controller.requireCachedValid('account-a'), failure('expired'));
    expect(requests.length, 1);
    await expectLater(controller.requireValid('account-a'), failure('expired'));
    reply = (_) async => signed(controller.deviceHash,
        revision: 3, start: expires, end: DateTime.utc(2027, 6, 24));
    await controller.requireValid('account-a');
    controller.requireCachedValid('account-a');
    expect(store.body['floor'], 3);
    expect(requests.length, 3);
  });

  test('forced online refresh failure preserves still-valid protected license',
      () async {
    final controller = await activate();
    reply = (_) async => throw const LicenseException('download_failed');
    await expectLater(controller.authorize('account-a', online: true),
        failure('download_failed'));
    controller.requireCachedValid('account-a');
    expect(store.body['floor'], 2);
  });

  test(
      'protected revision floor survives cache deletion, restart and business import',
      () async {
    final controller = await activate();
    reply = (_) async => signed(controller.deviceHash, revision: 5);
    await controller.authorize('account-a', online: true);
    controller.dispose();
    File('${root.path}/.license/signed.json').deleteSync();
    File('${root.path}/jiemei.sqlite')
        .writeAsStringSync('imported business fixture');
    final reopened = create();
    reply = (_) async => signed(reopened.deviceHash, revision: 4);
    await expectLater(reopened.authorize('account-a', online: true),
        failure('stale_revision'));
    expect(store.body['floor'], 5);
    reopened.requireCachedValid('account-a');
  });

  test(
      'state deletion with existing data requires online reauthorization, not old cache',
      () async {
    final controller = await activate();
    final business = File('${root.path}/jiemei.sqlite')
      ..writeAsStringSync('existing data');
    final digest = sha256.convert(business.readAsBytesSync());
    store.bytes = null;
    expect(() => controller.requireCachedValid('account-a'),
        failure('license_state_missing'));
    controller.dispose();
    final reopened = create();
    expect(reopened.deviceHash, isNot(controller.deviceHash));
    expect(() => reopened.requireCachedValid('account-a'),
        failure('license_online_required'));
    reply = (_) async => throw const LicenseException('download_failed');
    await expectLater(
        reopened.requireValid('account-a'), failure('download_failed'));
    reply = (_) async => signed(reopened.deviceHash, revision: 6);
    await reopened.requireValid('account-a');
    expect(sha256.convert(business.readAsBytesSync()), digest);
  });

  test(
      'significant clock rollback is sticky and high-water persists across restart',
      () async {
    final controller = await activate();
    now = starts.add(const Duration(hours: 1));
    controller.requireCachedValid('account-a');
    now = starts;
    expect(() => controller.requireCachedValid('account-a'),
        failure('clock_rollback'));
    now = starts.add(const Duration(hours: 2));
    expect(() => controller.requireCachedValid('account-a'),
        failure('clock_rollback'));
    controller.dispose();
    now = starts;
    final reopened = create();
    expect(() => reopened.requireCachedValid('account-a'),
        failure('clock_rollback'));
  });

  test('a newer protected cross-process high-water makes rollback sticky',
      () async {
    final controller = await activate();
    final newer = store.body;
    newer['high_water'] =
        starts.add(const Duration(hours: 1)).toIso8601String();
    store.bytes = Uint8List.fromList(utf8.encode(jsonEncode(newer)));
    expect(() => controller.requireCachedValid('account-a'),
        failure('clock_rollback'));
    now = starts.add(const Duration(hours: 2));
    expect(() => controller.requireCachedValid('account-a'),
        failure('clock_rollback'));
  });

  test('monotonic time and small wall-clock jitter never extend expiry',
      () async {
    now = expires.subtract(const Duration(minutes: 1));
    final controller = await activate();
    ticks.elapsed = const Duration(minutes: 1);
    expect(
        () => controller.requireCachedValid('account-a'), failure('expired'));
    expect(store.body['high_water'], expires.toIso8601String());
  });

  test(
      'UTC local representation accepted; future/not-before and oversized revisions rejected',
      () async {
    now = starts.toLocal();
    final controller = await activate();
    controller.requireCachedValid('account-a');
    for (final sample in [
      (
        signed(controller.deviceHash,
            start: starts.add(const Duration(days: 1))),
        'not_yet_valid'
      ),
      (
        signed(controller.deviceHash, revision: 0x20000000000000),
        'invalid_revision'
      ),
    ]) {
      reply = (_) async => sample.$1;
      await expectLater(
          controller.authorize('account-a', online: true), failure(sample.$2));
    }
  });

  test('a download crossing expiry is rechecked before protected commit',
      () async {
    now = expires.subtract(const Duration(minutes: 1));
    final controller = create();
    final response = Completer<Uint8List>();
    reply = (_) => response.future;
    final pending = controller.authorize('account-a');
    await Future<void>.delayed(Duration.zero);
    ticks.elapsed = const Duration(minutes: 2);
    now = expires.add(const Duration(minutes: 1));
    response.complete(signed(controller.deviceHash));
    await expectLater(pending, failure('expired'));
    expect(store.body['license'], isNull);
  });

  test('protected-state replay and malformed state fail closed', () async {
    final controller = await activate();
    final old = Uint8List.fromList(store.bytes!);
    now = starts.add(const Duration(minutes: 1));
    controller.requireCachedValid('account-a');
    store.bytes = old;
    expect(() => controller.requireCachedValid('account-a'),
        failure('license_state_rollback'));
    store.bytes = Uint8List.fromList(utf8.encode('{"version":"invalid"}'));
    expect(() => create(), failure('license_state_invalid'));
  });

  test('protected write failure cannot grant authorization', () async {
    final controller = create();
    reply = (_) async {
      store.failWrite = true;
      return signed(controller.deviceHash);
    };
    await expectLater(
        controller.authorize('account-a'), failure('license_state_io'));
    store.failWrite = false;
    expect(store.body['license'], isNull);
    expect(() => controller.requireCachedValid('account-a'),
        failure('license_online_required'));
  });

  test('concurrent requests and disposal cannot accept an in-flight license',
      () async {
    final controller = create();
    final response = Completer<Uint8List>();
    reply = (_) => response.future;
    final pending = controller.authorize('account-a');
    await expectLater(
        controller.authorize('account-a'), failure('license_busy'));
    await Future<void>.delayed(Duration.zero);
    controller.dispose();
    response.complete(signed(controller.deviceHash));
    await expectLater(pending, failure('license_disposed'));
    expect(() => controller.requireCachedValid('account-a'),
        failure('license_disposed'));
    expect(store.body['license'], isNull);
  });

  test(
      'another controller advancing revision during download cannot be overwritten',
      () async {
    final first = await activate();
    final second = create();
    final delayed = Completer<Uint8List>();
    final downloadEntered = Completer<void>();
    reply = (_) {
      downloadEntered.complete();
      return delayed.future;
    };
    final pending = first.authorize('account-a', online: true);
    await downloadEntered.future;
    reply = (_) async => signed(second.deviceHash, revision: 4);
    await second.authorize('account-a', online: true);
    delayed.complete(signed(first.deviceHash, revision: 3));
    await expectLater(pending, failure('stale_revision'));
    expect(store.body['floor'], 4);
    second.requireCachedValid('account-a');
  });

  testWidgets('active timer records expiry without an uncaught async exception',
      (tester) async {
    // Repository file IO runs outside FakeAsync. Reopen offline inside the
    // widget zone so its periodic timer is controlled by tester.pump.
    final first = (await tester.runAsync(activate))!;
    first.dispose();
    final controller = create();
    await controller.authorize('account-a');
    now = expires;
    await tester.pump(const Duration(minutes: 1));
    expect(tester.takeException(), isNull);
    expect(
        () => controller.requireCachedValid('account-a'), failure('expired'));
    reply = (_) async => signed(controller.deviceHash,
        revision: 3, start: expires, end: DateTime.utc(2027, 6, 24));
    await tester.runAsync(() => controller.authorize('account-a'));
    controller.requireCachedValid('account-a');
    controller.dispose();
  });

  test(
      'real Windows DPAPI state is opaque, atomic, reopenable and tamper rejecting',
      () async {
    final controller = create(dpapi: true);
    reply = (_) async => signed(controller.deviceHash);
    await controller.requireValid('account-a');
    final state = File('${root.path}/.license/state.dpapi');
    final bytes = state.readAsBytesSync();
    expect(
        utf8.decode(bytes, allowMalformed: true), isNot(contains('account-a')));
    expect(
        Directory('${root.path}/.license')
            .listSync()
            .where((f) => f.path.contains('.state-')),
        isEmpty);
    controller.dispose();
    final reopened = create(dpapi: true);
    expect(reopened.deviceHash, controller.deviceHash);
    reopened.requireCachedValid('account-a');
    state.writeAsBytesSync(Uint8List(bytes.length), flush: true);
    expect(() => reopened.requireCachedValid('account-a'),
        failure('license_state_invalid'));
  }, skip: !Platform.isWindows);

  group('signed heartbeat', () {
    for (final subject in ['A', 'jm00', 'jm11']) {
      test('server approves device v1 for $subject, not account v2', () async {
        final controller = create(
            withHeartbeat: true,
            accountScopedSubjects: public_config.approvedLicenseAccounts);
        reply = (uri) async => signedHeartbeat(uri, status: 'unapproved');
        await expectLater(
            controller.authorize(subject), failure('license_unapproved'));
        final denied = store.bytes!.toList();
        reply = (uri) async => signedHeartbeat(uri, revision: 8, leaseExtra: {
              'format_version': 2,
              'scope': 'account',
              'device_key_hash': null,
              'issued_at': starts.toIso8601String(),
            });
        await expectLater(
            controller.authorize(subject), failure('subject_not_approved'));
        expect(store.bytes!.toList(), denied);
        reply = (uri) async => signedHeartbeat(uri, revision: 8);
        await controller.authorize(subject);
        controller.requireCachedValid(subject);
        expect(requests.every((u) => u.host.endsWith('.example')), isTrue);
      });
    }

    test('three transport failures preserve valid offline cache across restart',
        () async {
      final first = await activateHeartbeat();
      final device = first.deviceHash;
      final lease = store.body['license'];
      first.dispose();
      reply = (_) async => throw const SocketException('offline fixture');
      final reopened = create(withHeartbeat: true);
      final result = await reopened.heartbeatNow('account-a');
      expect(result.isOffline, isTrue);
      expect(result.failureCode, 'heartbeat_unavailable');
      expect(result.receipt, isNull);
      expect(requests.length, 4);
      expect(requests.skip(1).map((u) => u.host),
          ['primary.example', 'secondary.example', 'tertiary.example']);
      await reopened.requireValid('account-a');
      reopened.requireCachedValid('account-a');
      expect(reopened.deviceHash, device);
      expect(store.body['license'], lease);
      expect(store.body['floor'], 2);
      expect(store.body['receipt_floor'], 7);
      expect(store.body['denial_code'], isNull);
      await expectLater(reopened.authorize('account-a', online: true),
          failure('heartbeat_unavailable'));
      reopened.requireCachedValid('account-a');
    });

    test('first activation outage cannot create an offline entitlement',
        () async {
      final controller = create(withHeartbeat: true);
      reply = (_) async => throw const SocketException('offline fixture');
      await expectLater(controller.requireValid('account-a'),
          failure('license_online_required'));
      expect(requests.length, 3);
      expect(store.body['floor'], 0);
      expect(store.body['receipt_floor'], 0);
      expect(store.body['license'], isNull);
      expect(store.body['denial_code'], isNull);
    });

    test('forgery and nonce mismatch do not commit or notify', () async {
      final controller = await activateHeartbeat();
      final notices = <String>[];
      controller.onRevoked = (code) async {
        notices.add(code);
      };
      final before = store.bytes!.toList();
      reply = (uri) async =>
          signedHeartbeat(uri, status: 'disabled', revision: 8, forged: true);
      await expectLater(controller.heartbeatNow('account-a'),
          failure('heartbeat_invalid_signature'));
      expect(store.bytes!.toList(), before);
      reply = (uri) async => signedHeartbeat(uri,
          status: 'disabled', revision: 8, nonce: List.filled(32, '0').join());
      await expectLater(
          controller.heartbeatNow('account-a'), failure('heartbeat_nonce'));
      expect(store.bytes!.toList(), before);
      expect(notices, isEmpty);
      controller.requireCachedValid('account-a');
    });

    test('old nonce replay and a newly signed equal/lower revision fail closed',
        () async {
      final controller = await activateHeartbeat();
      final before = store.bytes!.toList();
      final oldReceipt = base64Decode(store.body['receipt'] as String);
      final oldNonce = requests.single.queryParameters['nonce'];
      reply = (_) async => oldReceipt;
      await expectLater(
          controller.heartbeatNow('account-a'), failure('heartbeat_nonce'));
      expect(requests[1].queryParameters['nonce'], isNot(oldNonce));
      expect(store.bytes!.toList(), before);
      reply = (uri) async => signedHeartbeat(uri, revision: 7);
      await expectLater(controller.heartbeatNow('account-a'),
          failure('heartbeat_stale_revision'));
      reply =
          (uri) async => signedHeartbeat(uri, status: 'disabled', revision: 6);
      await expectLater(controller.heartbeatNow('account-a'),
          failure('heartbeat_stale_revision'));
      expect(store.bytes!.toList(), before);
    });

    for (final status in ['disabled', 'expired', 'unapproved']) {
      test(
          '$status persists across restart; only a newer signed enable recovers',
          () async {
        final first = await activateHeartbeat();
        final oldLease = store.body['license'];
        final notices = <String>[];
        first.onRevoked = (code) async {
          expect(store.body['denial_code'], 'license_$status');
          notices.add(code);
        };
        reply =
            (uri) async => signedHeartbeat(uri, status: status, revision: 8);
        final result = await first.heartbeatNow('account-a');
        expect(result.outcome, LicenseHeartbeatOutcome.values.byName(status));
        expect(result.isOffline, isFalse);
        expect(first.isRevoked, isTrue);
        expect(first.blockedReason, 'license_$status');
        expect(notices, ['license_$status']);
        expect(store.body['license'], oldLease);
        expect(() => first.requireCachedValid('account-a'),
            failure('license_$status'));
        final denial = store.body['denial_receipt'];
        first.dispose();
        final reopened = create(withHeartbeat: true);
        reply = (_) async => throw const SocketException('offline fixture');
        await expectLater(
            reopened.requireValid('account-a'), failure('license_$status'));
        expect(() => reopened.requireCachedValid('account-a'),
            failure('license_$status'));
        final denied = store.bytes!.toList();
        reply = (uri) async => signedHeartbeat(uri, revision: 8);
        await expectLater(reopened.heartbeatNow('account-a'),
            failure('heartbeat_stale_revision'));
        reply =
            (uri) async => signedHeartbeat(uri, revision: 9, leaseRevision: 1);
        await expectLater(
            reopened.heartbeatNow('account-a'), failure('stale_revision'));
        expect(store.bytes!.toList(), denied);
        reply =
            (uri) async => signedHeartbeat(uri, revision: 9, leaseRevision: 3);
        await reopened.authorize('account-a');
        reopened.requireCachedValid('account-a');
        expect(reopened.isRevoked, isFalse);
        expect(reopened.blockedReason, isNull);
        expect(store.body['floor'], 3);
        expect(store.body['receipt_floor'], 9);
        expect(store.body['denial_floor'], 8);
        expect(store.body['denial_receipt'], denial);
      });
    }

    test(
        'offline expiry has no grace and an expired signed enable cannot renew',
        () async {
      final controller = await activateHeartbeat();
      now = expires;
      reply = (_) async => throw const SocketException('offline fixture');
      await expectLater(
          controller.requireValid('account-a'), failure('expired'));
      expect(
          () => controller.requireCachedValid('account-a'), failure('expired'));
      expect(store.body['high_water'], expires.toIso8601String());
      reply =
          (uri) async => signedHeartbeat(uri, revision: 8, serverTime: expires);
      await expectLater(
          controller.heartbeatNow('account-a'), failure('expired'));
      expect(store.body['receipt_floor'], 7);
      reply = (uri) async => signedHeartbeat(uri,
          revision: 8,
          leaseRevision: 3,
          serverTime: expires,
          leaseStart: expires,
          leaseEnd: DateTime.utc(2027, 6, 24));
      await controller.authorize('account-a');
      controller.requireCachedValid('account-a');
      expect(store.body['floor'], 3);
    });

    test(
        'trusted nonce repairs a future clock without resetting any floors or denial history',
        () async {
      now = DateTime.utc(2030);
      final controller = await activateHeartbeat();
      expect(store.body['high_water'], starts.toIso8601String());
      expect(store.body['wall_anchor'], now.toIso8601String());
      reply =
          (uri) async => signedHeartbeat(uri, revision: 8, leaseRevision: 5);
      await controller.heartbeatNow('account-a');
      reply =
          (uri) async => signedHeartbeat(uri, status: 'disabled', revision: 9);
      await controller.heartbeatNow('account-a');
      final denial = store.body['denial_receipt'];
      reply =
          (uri) async => signedHeartbeat(uri, revision: 10, leaseRevision: 6);
      await controller.authorize('account-a');
      now = DateTime.utc(2031);
      expect(
          () => controller.requireCachedValid('account-a'), failure('expired'));
      expect(
          DateTime.parse(store.body['high_water'] as String).isAfter(expires),
          isTrue);
      now = starts;
      expect(() => controller.requireCachedValid('account-a'),
          failure('clock_rollback'));
      final poisoned = store.bytes!.toList();
      reply = (uri) async =>
          signedHeartbeat(uri, revision: 11, leaseRevision: 6, forged: true);
      await expectLater(controller.heartbeatNow('account-a'),
          failure('heartbeat_invalid_signature'));
      expect(store.bytes!.toList(), poisoned);
      reply =
          (uri) async => signedHeartbeat(uri, revision: 11, leaseRevision: 6);
      await controller.authorize('account-a');
      controller.requireCachedValid('account-a');
      expect(store.body['high_water'], starts.toIso8601String());
      expect(store.body['wall_anchor'], starts.toIso8601String());
      expect(store.body['floor'], 6);
      expect(store.body['receipt_floor'], 11);
      expect(store.body['denial_floor'], 9);
      expect(store.body['denial_receipt'], denial);
      controller.dispose();
      final reopened = create(withHeartbeat: true);
      reopened.requireCachedValid('account-a');
      reply =
          (uri) async => signedHeartbeat(uri, revision: 12, leaseRevision: 5);
      await expectLater(
          reopened.heartbeatNow('account-a'), failure('stale_revision'));
      expect(store.body['floor'], 6);
    });

    test(
        'heartbeat coalesces same-subject calls and rejects a different in-flight subject',
        () async {
      final controller = create(withHeartbeat: true);
      final entered = Completer<Uri>();
      final response = Completer<Uint8List>();
      reply = (uri) {
        entered.complete(uri);
        return response.future;
      };
      final first = controller.heartbeatNow('account-a');
      final second = controller.heartbeatNow('account-a');
      expect(identical(first, second), isTrue);
      expect(
          () => controller.heartbeatNow('account-b'), failure('license_busy'));
      final uri = await entered.future;
      response.complete(signedHeartbeat(uri));
      expect((await first).isEnabled, isTrue);
      expect((await second).isEnabled, isTrue);
      expect(requests.length, 1);
    });

    test('disposal prevents committing an in-flight signed heartbeat',
        () async {
      final controller = create(withHeartbeat: true);
      final entered = Completer<Uri>();
      final response = Completer<Uint8List>();
      reply = (uri) {
        entered.complete(uri);
        return response.future;
      };
      final before = store.bytes!.toList();
      final pending = controller.heartbeatNow('account-a');
      final uri = await entered.future;
      controller.dispose();
      response.complete(signedHeartbeat(uri));
      await expectLater(pending, failure('license_disposed'));
      expect(store.bytes!.toList(), before);
    });

    test('failed protected commit cannot grant enable or erase a signed denial',
        () async {
      final controller = await activateHeartbeat();
      reply =
          (uri) async => signedHeartbeat(uri, status: 'disabled', revision: 8);
      await controller.heartbeatNow('account-a');
      final denied = store.bytes!.toList();
      reply = (uri) async {
        store.failWrite = true;
        return signedHeartbeat(uri, revision: 9);
      };
      await expectLater(
          controller.heartbeatNow('account-a'), failure('license_state_io'));
      store.failWrite = false;
      expect(store.bytes!.toList(), denied);
      expect(() => controller.requireCachedValid('account-a'),
          failure('license_disabled'));
      reply = (uri) async => signedHeartbeat(uri, revision: 9);
      await controller.authorize('account-a');
      controller.requireCachedValid('account-a');
    });

    test(
        'other controller denial during download cannot be overwritten by an older enable',
        () async {
      final first = await activateHeartbeat();
      final second = create(withHeartbeat: true);
      final entered = Completer<Uri>();
      final response = Completer<Uint8List>();
      reply = (uri) {
        entered.complete(uri);
        return response.future;
      };
      final pending = first.heartbeatNow('account-a');
      final delayedUri = await entered.future;
      reply =
          (uri) async => signedHeartbeat(uri, status: 'disabled', revision: 9);
      await second.heartbeatNow('account-a');
      response.complete(signedHeartbeat(delayedUri, revision: 8));
      await expectLater(pending, failure('heartbeat_stale_revision'));
      expect(() => first.requireCachedValid('account-a'),
          failure('license_disabled'));
      expect(store.body['receipt_floor'], 9);
      expect(store.body['denial_floor'], 9);
      reply =
          (uri) async => signedHeartbeat(uri, revision: 10, leaseRevision: 3);
      await second.authorize('account-a');
      first.requireCachedValid('account-a');
      expect(first.isRevoked, isFalse);
      expect(store.body['floor'], 3);
      expect(store.body['denial_floor'], 9);
    });

    test(
        'another controller signed time repair is merged by the synchronous guard',
        () async {
      final first = await activateHeartbeat();
      final second = create(withHeartbeat: true);
      now = DateTime.utc(2030);
      expect(() => first.requireCachedValid('account-a'), failure('expired'));
      reply =
          (uri) async => signedHeartbeat(uri, revision: 8, leaseRevision: 3);
      await second.authorize('account-a');
      first.requireCachedValid('account-a');
      expect(store.body['high_water'], starts.toIso8601String());
      expect(store.body['receipt_floor'], 8);
      expect(store.body['floor'], 3);
    });

    test('protected sequence replay and forged stored history are rejected',
        () async {
      final controller = await activateHeartbeat();
      final old = Uint8List.fromList(store.bytes!);
      controller.requireCachedValid('account-a');
      store.bytes = old;
      expect(() => controller.requireCachedValid('account-a'),
          failure('license_state_rollback'));
      final replayed = store.body;
      final receipt =
          jsonDecode(utf8.decode(base64Decode(replayed['receipt'] as String)))
              as Map;
      receipt['signature_b64'] = base64Encode(Uint8List(64));
      replayed['receipt'] = base64Encode(utf8.encode(jsonEncode(receipt)));
      store.bytes = Uint8List.fromList(utf8.encode(jsonEncode(replayed)));
      expect(
          () => create(withHeartbeat: true), failure('license_state_invalid'));
    });

    test(
        'Windows DPAPI denial survives restart and missing main state via anchor',
        () async {
      final first = await activateHeartbeat(dpapi: true);
      reply =
          (uri) async => signedHeartbeat(uri, status: 'disabled', revision: 8);
      await first.heartbeatNow('account-a');
      first.dispose();
      final state = File('${root.path}/.license/state.dpapi');
      final anchor = File('${state.path}.anchor');
      expect(anchor.existsSync(), isTrue);
      expect(utf8.decode(state.readAsBytesSync(), allowMalformed: true),
          isNot(contains('license_disabled')));
      state.deleteSync();
      final reopened = create(withHeartbeat: true, dpapi: true);
      reply = (_) async => throw const SocketException('offline fixture');
      await expectLater(
          reopened.requireValid('account-a'), failure('license_disabled'));
      expect(() => reopened.requireCachedValid('account-a'),
          failure('license_disabled'));
      reply = (uri) async => signedHeartbeat(uri, revision: 9);
      await reopened.authorize('account-a');
      reopened.requireCachedValid('account-a');
      expect(state.existsSync(), isTrue);
    }, skip: !Platform.isWindows);

    test(
        'a real other Windows process holding guard blocks use without changing state',
        () async {
      final controller = await activateHeartbeat();
      final before = store.bytes!.toList();
      // A separate OS process locks an overlapping byte in the actual guard.
      // No Dart/Flutter test process is spawned and no network is used.
      final releaseSignal = File('${root.path}/.license/guard.release');
      // PowerShell's redirected Console reader can stall on a second line.
      // Use an explicit file signal, not interactive stdin, to release the lock.
      const script = r'''
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$path = $env:JIEMEI_TEST_GUARD_PATH
$release = $env:JIEMEI_TEST_GUARD_RELEASE
$file = [IO.File]::Open($path, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::ReadWrite)
try {
  $file.Lock(0, 1)
  [Console]::Out.WriteLine('locked')
  [Console]::Out.Flush()
  while (-not [IO.File]::Exists($release)) {
    [Threading.Thread]::Sleep(20)
  }
  $file.Unlock(0, 1)
} finally { $file.Dispose() }
[Console]::Out.WriteLine('released')
[Console]::Out.Flush()
[Environment]::Exit(0)
''';
      final utf16 = BytesBuilder();
      for (final unit in script.codeUnits) {
        utf16.add([unit & 255, unit >> 8]);
      }
      final child = await Process.start(
          'C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-EncodedCommand',
        base64Encode(utf16.takeBytes())
      ],
          environment: {
            'JIEMEI_TEST_GUARD_PATH': '${root.path}/.license/guard',
            'JIEMEI_TEST_GUARD_RELEASE': releaseSignal.path,
          });
      final stderr = child.stderr.transform(utf8.decoder).join();
      final ready = Completer<void>();
      final stdoutLines = <String>[];
      // Keep draining until EOF: .first cancels the process pipe subscription.
      final stdoutDone = child.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .forEach((line) {
        stdoutLines.add(line);
        if (line == 'locked' && !ready.isCompleted) ready.complete();
      });
      var exited = false;
      late int exitCode;
      try {
        await child.stdin.close();
        await ready.future.timeout(const Duration(seconds: 15));
        expect(() => controller.requireCachedValid('account-a'),
            failure('license_state_io'));
        expect(store.bytes!.toList(), before);
      } finally {
        releaseSignal.createSync();
        try {
          exitCode = await child.exitCode.timeout(const Duration(seconds: 15),
              onTimeout: () => throw TimeoutException(
                  'guard_exit_timeout: ${stdoutLines.join(',')}',
                  const Duration(seconds: 15)));
          exited = true;
        } finally {
          if (!exited) {
            child.kill();
            await child.exitCode;
          }
        }
      }
      await stdoutDone;
      expect(await stderr, isEmpty);
      expect(stdoutLines, ['locked', 'released']);
      expect(exitCode, 0);
      controller.requireCachedValid('account-a');
    }, skip: !Platform.isWindows);
  });

  test('errors are clear safe text; invalid subjects never reach transport',
      () async {
    final controller = create();
    for (final subject in ['', '../account', 'account-a\n']) {
      await expectLater(
          controller.authorize(subject), failure('invalid_subject'));
    }
    expect(requests, isEmpty);
    expect(
        LicenseController.userMessage(const LicenseException('license_config')),
        contains('联系发行方'));
    expect(LicenseController.userMessage(const LicenseException('expired')),
        contains('联网续期'));
  });
}

class _Ticks implements LicenseMonotonicClock {
  @override
  Duration elapsed = Duration.zero;
}

class _Store implements LicenseProtectedStore {
  Uint8List? bytes;
  bool failWrite = false;
  Map<String, dynamic> get body =>
      jsonDecode(utf8.decode(bytes!)) as Map<String, dynamic>;
  @override
  Uint8List? read() => bytes == null ? null : Uint8List.fromList(bytes!);
  @override
  void write(Uint8List value) {
    if (failWrite) throw const LicenseException('license_state_io');
    bytes = Uint8List.fromList(value);
  }
}
