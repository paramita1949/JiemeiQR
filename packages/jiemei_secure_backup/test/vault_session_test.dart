import 'dart:io';
import 'dart:typed_data';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late NativeCrypto crypto;
  late VaultSession session;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('jiemei-live-vault-');
    crypto = await NativeCrypto.open(
      libraryPath: Platform.environment['JIEMEI_TEST_SODIUM_DLL'],
    );
    session = VaultSession(
      crypto: crypto,
      root: root,
      databasePath: '${root.path}/jiemei.sqlite',
    );
    VaultSession.active = session;
  });
  tearDown(() async {
    await session.dispose();
    await root.delete(recursive: true);
  });
  test(
    'metadata recovery resumes interrupted password-envelope publish',
    () async {
      await session.setup(subject: 'A', password: 'local-password-2026');
      final backup = session.backupCode;
      final db = session.openDatabase(session.databasePath);
      db.execute('CREATE TABLE saved(qty INTEGER)');
      db.execute('INSERT INTO saved VALUES(42)');
      await session.lock();
      await session.metadataFile.rename('${session.metadataFile.path}.bak');
      await session.dispose();
      session = VaultSession(
        crypto: crypto,
        root: root,
        databasePath: '${root.path}/jiemei.sqlite',
      );
      VaultSession.active = session;
      await session.load();
      expect(session.configured, isTrue);
      await session.unlock('local-password-2026');
      expect(session.backupCode, backup);
      expect(
        session
            .openDatabase(session.databasePath)
            .select('SELECT qty FROM saved')
            .first['qty'],
        42,
      );
    },
  );
  test(
    'metadata recovery resumes initial flushed envelope before publish',
    () async {
      await session.setup(subject: 'A', password: 'local-password-2026');
      await session.lock();
      await session.metadataFile.rename('${session.metadataFile.path}.writing');
      await session.dispose();
      session = VaultSession(
        crypto: crypto,
        root: root,
        databasePath: '${root.path}/jiemei.sqlite',
      );
      VaultSession.active = session;
      await session.load();
      expect(session.configured, isTrue);
      await session.unlock('local-password-2026');
      expect(session.isUnlocked, isTrue);
    },
  );
  test(
    'completed database publish removes plaintext residue after restart',
    () async {
      final db = sqlite3.open(session.databasePath);
      db.execute('CREATE TABLE saved(qty INTEGER)');
      db.execute('INSERT INTO saved VALUES(42)');
      db.close();
      final original = await File(session.databasePath).readAsBytes();
      await session.setup(subject: 'A', password: 'local-password-2026');
      final residue = File('${session.databasePath}.plaintext-migration');
      await residue.writeAsBytes(original);
      await session.lock();
      await session.unlock('local-password-2026');
      expect(await residue.exists(), isFalse);
      expect(
        session
            .openDatabase(session.databasePath)
            .select('SELECT qty FROM saved')
            .first['qty'],
        42,
      );
    },
  );
  test(
    'managed old backups and support secrets are encrypted without double wrapping JMBK2',
    () async {
      final support = await Directory.systemTemp.createTemp('jiemei-support-');
      try {
        await session.dispose();
        session = VaultSession(
          crypto: crypto,
          root: root,
          databasePath: '${root.path}/jiemei.sqlite',
          additionalRoots: [support],
        );
        VaultSession.active = session;
        final old = File('${root.path}/old.sqlite');
        final secret = File('${support.path}/state.json');
        final portable = File('${root.path}/new.jiemei');
        await old.writeAsBytes([1, 2, 3]);
        await secret.writeAsString('fixture-sensitive-token');
        await portable.writeAsBytes([74, 77, 66, 75, 50, 99]);
        await session.setup(subject: 'A', password: '本地密码2026');
        expect(VaultSession.isEncryptedFile(await old.readAsBytes()), isTrue);
        expect(
          VaultSession.isEncryptedFile(await secret.readAsBytes()),
          isTrue,
        );
        expect(await session.readBytes(old), [1, 2, 3]);
        expect(await session.readText(secret), 'fixture-sensitive-token');
        expect(await portable.readAsBytes(), [74, 77, 66, 75, 50, 99]);
      } finally {
        await support.delete(recursive: true);
      }
    },
  );
  test(
    'interrupted file publish restores old bytes before encrypting',
    () async {
      final old = File('${root.path}/draft.json.secure-old');
      final original = File('${root.path}/draft.json');
      await old.writeAsString('saved-draft');
      await session.setup(subject: 'A', password: '本地密码2026');
      expect(await old.exists(), isFalse);
      expect(await session.readText(original), 'saved-draft');
      expect(
        VaultSession.isEncryptedFile(await original.readAsBytes()),
        isTrue,
      );
    },
  );
  test('locking during online authorization cancels setup', () async {
    await session.dispose();
    session = VaultSession(
      crypto: crypto,
      root: root,
      databasePath: '${root.path}/jiemei.sqlite',
      beforeUnlock: (_) async => session.lock(),
    );
    VaultSession.active = session;
    await expectLater(
      session.setup(subject: 'A', password: '本地密码2026'),
      throwsA(isA<StateError>()),
    );
    expect(session.isUnlocked, isFalse);
    expect(await session.metadataFile.exists(), isFalse);
  });
  test(
    'setup migrates plaintext database and settings; lock closes data access',
    () async {
      final old = sqlite3.open(session.databasePath);
      old.execute('PRAGMA user_version=28');
      old.execute('CREATE TABLE stock(name TEXT, qty INTEGER)');
      old.execute('INSERT INTO stock VALUES (?,580)', ['洁美真实资料']);
      old.close();
      final settings = File('${root.path}/settings.json');
      await settings.writeAsString('{"api_key":"fixture-secret"}');
      await session.setup(subject: 'A', password: '本地密码2026');
      expect(session.isUnlocked, isTrue);
      expect(
        VaultSession.isEncryptedFile(await settings.readAsBytes()),
        isTrue,
      );
      expect(await session.readText(settings), contains('fixture-secret'));
      final db = session.openDatabase(session.databasePath);
      expect(db.select('SELECT qty FROM stock').first['qty'], 580);
      final raw = sqlite3.open(session.databasePath);
      try {
        expect(() => raw.select('SELECT * FROM stock'), throwsA(anything));
      } finally {
        raw.close();
      }
      await session.lock();
      expect(session.isUnlocked, isFalse);
      expect(
        () => session.openDatabase(session.databasePath),
        throwsA(isA<StateError>()),
      );
      await expectLater(session.readText(settings), throwsA(isA<StateError>()));
      expect(() => db.select('SELECT * FROM stock'), throwsA(anything));
      await session.unlock('本地密码2026');
      expect(
        session
            .openDatabase(session.databasePath)
            .select('SELECT qty FROM stock')
            .first['qty'],
        580,
      );
    },
  );
  test(
    'restart unlock and password recovery retain existing data and backup code',
    () async {
      await session.setup(subject: 'A', password: '本地密码2026');
      final local = session.recoveryCodeOnSetup!;
      final backup = session.backupCode;
      final db = session.openDatabase(session.databasePath);
      db.execute('CREATE TABLE stock(qty INTEGER)');
      db.execute('INSERT INTO stock VALUES(29)');
      await session.dispose();
      session = VaultSession(
        crypto: crypto,
        root: root,
        databasePath: '${root.path}/jiemei.sqlite',
      );
      VaultSession.active = session;
      await session.load();
      expect(session.configured, isTrue);
      expect(session.isUnlocked, isFalse);
      await expectLater(
        session.unlock('错误密码2026'),
        throwsA(isA<VaultAuthenticationException>()),
      );
      await session.recover(local, '新密码2026');
      expect(session.backupCode, backup);
      expect(
        session
            .openDatabase(session.databasePath)
            .select('SELECT qty FROM stock')
            .first['qty'],
        29,
      );
      await session.lock();
      await expectLater(
        session.unlock('本地密码2026'),
        throwsA(isA<VaultAuthenticationException>()),
      );
      await session.unlock('新密码2026');
      expect(session.isUnlocked, isTrue);
    },
  );
  test('a persisted authenticated master key restores the encrypted database without password KDF', () async {
    var loginAuthorizations = 0;
    session = VaultSession(
      crypto: crypto,
      root: root,
      databasePath: '${root.path}/jiemei.sqlite',
      beforeUnlock: (_) async => loginAuthorizations++,
    );
    VaultSession.active = session;
    await session.setup(subject: 'A', password: '本地密码2026');
    expect(loginAuthorizations, 1);
    final persistedKey = session.withKey((key) =>
        key.runUnlockedSync((bytes) => Uint8List.fromList(bytes)));
    final db = session.openDatabase(session.databasePath);
    db.execute('CREATE TABLE startup_key_fixture(value INTEGER)');
    db.execute('INSERT INTO startup_key_fixture VALUES (314)');
    await session.lock();

    await session.unlockWithMasterKey(persistedKey);

    expect(loginAuthorizations, 1,
        reason: 'cold key-file unlock must not recheck login authorization');
    expect(session.openDatabase(session.databasePath)
        .select('SELECT value FROM startup_key_fixture').single['value'], 314);
    expect(persistedKey, everyElement(0),
        reason: 'unlockWithMasterKey clears the supplied plaintext key');
  });
  test(
    'encrypted file without active session cannot fall back to plaintext',
    () async {
      await session.setup(subject: 'A', password: '本地密码2026');
      final file = File('${root.path}/settings.json');
      await SecurityFiles.writeText(file, 'secret');
      VaultSession.active = null;
      await expectLater(
        SecurityFiles.readText(file),
        throwsA(isA<StateError>()),
      );
      VaultSession.active = session;
    },
  );
  test('existing corrupt metadata cannot initialize over old vault', () async {
    await session.metadataFile.parent.create(recursive: true);
    await session.metadataFile.writeAsString('broken');
    await session.load();
    expect(session.error, isNotNull);
    await expectLater(
      session.setup(subject: 'A', password: '本地密码2026'),
      throwsA(isA<StateError>()),
    );
    expect(await session.metadataFile.readAsString(), 'broken');
  });
  test(
    'authorization callback is mandatory before credentials unwrap',
    () async {
      await session.dispose();
      session = VaultSession(
        crypto: crypto,
        root: root,
        databasePath: '${root.path}/jiemei.sqlite',
        beforeUnlock: (subject) async =>
            throw const LicenseException('license_config'),
      );
      VaultSession.active = session;
      await expectLater(
        session.setup(subject: 'A', password: '本地密码2026'),
        throwsA(isA<LicenseException>()),
      );
      expect(await session.metadataFile.exists(), isFalse);
      expect(session.isUnlocked, isFalse);
    },
  );
}
