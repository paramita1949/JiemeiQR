import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:test/test.dart';

void main() {
  late NativeCrypto crypto;
  setUpAll(() async {
    crypto = await NativeCrypto.open(
      libraryPath: Platform.environment['JIEMEI_TEST_SODIUM_DLL'],
    );
  });
  test(
    'atomic no-replace publication preserves competing destination',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'jiemei-no-replace-',
      );
      try {
        final staged = File('${directory.path}/staged')
          ..writeAsStringSync('candidate');
        final destination = File('${directory.path}/destination')
          ..writeAsStringSync('other-process');
        try {
          CipherDatabase.publishExclusiveCopy(staged, destination.path);
          fail('expected existing destination to be rejected');
        } on FileSystemException catch (error) {
          expect(error.path, destination.path);
          expect(error.message, contains('目标已存在或不可写'));
        }
        expect(destination.readAsStringSync(), 'other-process');
        expect(staged.readAsStringSync(), 'candidate');
      } finally {
        await directory.delete(recursive: true);
      }
    },
  );

  test('exclusive copy publishes complete staged bytes', () async {
    final directory = await Directory.systemTemp.createTemp(
      'jiemei-exclusive-',
    );
    try {
      final staged = File('${directory.path}/staged')
        ..writeAsBytesSync(List.generate(200000, (i) => i % 251));
      final expected = staged.readAsBytesSync();
      final destination = '${directory.path}/destination';
      CipherDatabase.publishExclusiveCopy(staged, destination);
      expect(await File(destination).readAsBytes(), expected);
      expect(await staged.exists(), isFalse);
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('authenticated snapshot preserves consumer I/O failure', () async {
    final directory = await Directory.systemTemp.createTemp(
      'jiemei-consumer-error-',
    );
    final key = crypto.newKey();
    try {
      final source = CipherDatabase.open(
        '${directory.path}/source.sqlite',
        key,
      );
      source.execute('CREATE TABLE stock(value INTEGER)');
      final codec = SecureBackupCodec(crypto);
      final code = crypto.recoveryCode();
      final bytes = await codec.encodeSnapshot(source, code);
      source.close();
      const failure = FileSystemException('target storage full');
      await expectLater(
        codec.readSnapshot<int>(bytes, code, (db) => throw failure),
        throwsA(same(failure)),
      );
    } finally {
      key.dispose();
      await directory.delete(recursive: true);
    }
  });

  test(
    'built-in JMBK3 package round trips without a user credential',
    () async {
      final codec = AppBackupCodec(
        crypto,
        distributionKey: crypto.recoveryCode(),
      );
      final payload = Uint8List.fromList(List.generate(8193, (i) => i % 239));
      final encrypted = await codec.encode(payload);
      expect(PortableBackup.isBuiltInEnvelope(encrypted), isTrue);
      expect(await codec.decode(encrypted), payload);
      expect(
        () => AppBackupCodec(crypto, distributionKey: ''),
        throwsStateError,
      );
      await expectLater(
        AppBackupCodec(
          crypto,
          distributionKey: crypto.recoveryCode(),
        ).decode(encrypted),
        throwsA(isA<BackupAuthenticationException>()),
      );
    },
  );

  test(
    'only recovery code reopens JMBK2 snapshot after source key disposal',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'jiemei-package-key-',
      );
      final code = crypto.recoveryCode();
      final sourceKey = crypto.newKey();
      final destinationKey = crypto.newKey();
      final codec = SecureBackupCodec(crypto);
      try {
        final source = CipherDatabase.open(
          '${directory.path}/source.sqlite',
          sourceKey,
        );
        source.execute('PRAGMA journal_mode=WAL');
        source.execute('PRAGMA user_version=28');
        source.execute(
          'CREATE TABLE stock(id INTEGER PRIMARY KEY, name TEXT, qty INTEGER)',
        );
        source.execute('INSERT INTO stock VALUES (1, ?, 580)', ['跨设备洁美资料']);
        final package = await codec.encodeSnapshot(source, code);
        source.close();
        sourceKey.dispose();
        // 不保留任何exportKey/源主密钥，接收方仅有包和R_backup。
        final name = await codec.readSnapshot(package, code, (snapshot) {
          expect(snapshot.select('PRAGMA user_version').first.values.first, 28);
          CipherDatabase.exportSnapshot(
            snapshot,
            '${directory.path}/destination.sqlite',
            destinationKey,
          );
          return snapshot.select('SELECT name FROM stock').first['name'];
        });
        expect(name, '跨设备洁美资料');
        final destination = CipherDatabase.open(
          '${directory.path}/destination.sqlite',
          destinationKey,
        );
        expect(destination.select('SELECT qty FROM stock').first['qty'], 580);
        destination.close();
        var consumerCalled = false;
        await expectLater(
          codec.readSnapshot(package, crypto.recoveryCode(), (db) {
            consumerCalled = true;
            return 0;
          }),
          throwsA(isA<BackupAuthenticationException>()),
        );
        expect(consumerCalled, isFalse);
      } finally {
        destinationKey.dispose();
        await directory.delete(recursive: true);
      }
    },
  );

  test('fragmented one-byte source is combined into bounded frames', () async {
    final codec = SecureBackupCodec(crypto);
    final code = crypto.recoveryCode();
    final chunks = await codec
        .encodeStream(
          Stream.fromIterable(List.generate(1000, (i) => [i % 256])),
          code,
        )
        .toList();
    expect(chunks.length, 4); // 公共头、流头、内容、FINAL。
    final bytes = Uint8List.fromList(chunks.expand((e) => e).toList());
    expect(
      await codec.decode(bytes, code),
      Uint8List.fromList(List.generate(1000, (i) => i % 256)),
    );
  });
  test(
    'empty and multichunk bytes round trip without plaintext in package',
    () async {
      final codec = SecureBackupCodec(crypto);
      final code = crypto.recoveryCode();
      for (final body in [
        Uint8List(0),
        Uint8List.fromList(utf8.encode(List.filled(12000, '洁美库存图片').join())),
      ]) {
        final encoded = await codec.encode(body, code);
        expect(await codec.decode(encoded, code), body);
        expect(
          utf8.decode(encoded, allowMalformed: true).contains('洁美库存图片'),
          isFalse,
        );
      }
    },
  );
  test(
    'truncation appended data headers and wrong recovery are rejected',
    () async {
      final codec = SecureBackupCodec(crypto);
      final code = crypto.recoveryCode();
      final encoded = await codec.encode(Uint8List.fromList([1, 2, 3]), code);
      for (final invalid in [
        encoded.sublist(0, encoded.length - 1),
        [...encoded, 1],
        [0, ...encoded.sublist(1)],
        [74, 77, 66, 75, 50, 13, 10, 0, 255, 255, 255, 255],
      ]) {
        await expectLater(
          codec.decode(Uint8List.fromList(invalid), code),
          throwsA(isA<BackupAuthenticationException>()),
        );
      }
      await expectLater(
        codec.decode(encoded, crypto.recoveryCode()),
        throwsA(isA<BackupAuthenticationException>()),
      );
    },
  );
  test(
    'plaintext limits apply to convenience and streaming encoders',
    () async {
      final codec = SecureBackupCodec(crypto, maximumBytes: 4);
      await expectLater(
        codec.encode(Uint8List(5), crypto.recoveryCode()),
        throwsA(isA<BackupAuthenticationException>()),
      );
      await expectLater(
        codec
            .encodeStream(
              Stream.fromIterable([
                [1, 2, 3],
                [4, 5],
              ]),
              crypto.recoveryCode(),
            )
            .toList(),
        throwsA(isA<BackupAuthenticationException>()),
      );
    },
  );
  test(
    'independent package keys mean repeated export produces different ciphertext',
    () async {
      final codec = SecureBackupCodec(crypto);
      final code = crypto.recoveryCode();
      final data = Uint8List.fromList([1, 2, 3]);
      expect(
        await codec.encode(data, code),
        isNot(await codec.encode(data, code)),
      );
    },
  );
  test(
    'encrypted source snapshot imports under independent destination key',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'jiemei-portable-cipher-',
      );
      final localKey = crypto.newKey();
      final exportKey = crypto.newKey();
      final targetKey = crypto.newKey();
      try {
        final source = CipherDatabase.open(
          '${dir.path}/source.sqlite',
          localKey,
        );
        source.execute('PRAGMA journal_mode=WAL');
        source.execute('PRAGMA user_version=28');
        source.execute(
          'CREATE TABLE stock(id INTEGER PRIMARY KEY, name TEXT, pieces INTEGER)',
        );
        source.execute('INSERT INTO stock VALUES (1, ?, 380)', ['洁美资料']);
        CipherDatabase.exportSnapshot(
          source,
          '${dir.path}/export.sqlite',
          exportKey,
        );
        source.close();
        final snapshot = CipherDatabase.open(
          '${dir.path}/export.sqlite',
          exportKey,
        );
        expect(
          snapshot.select('SELECT pieces FROM stock').first['pieces'],
          380,
        );
        expect(snapshot.select('PRAGMA user_version').first.values.first, 28);
        CipherDatabase.exportSnapshot(
          snapshot,
          '${dir.path}/target.sqlite',
          targetKey,
        );
        snapshot.close();
        final target = CipherDatabase.open(
          '${dir.path}/target.sqlite',
          targetKey,
        );
        expect(target.select('SELECT name FROM stock').first['name'], '洁美资料');
        target.close();
        expect(
          () => CipherDatabase.open('${dir.path}/target.sqlite', localKey),
          throwsA(anything),
        );
      } finally {
        localKey.dispose();
        exportKey.dispose();
        targetKey.dispose();
        await dir.delete(recursive: true);
      }
    },
  );
}
