import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:qrscan_windows/features/security/license_controller.dart';

void main() {
  test(
      'real production heartbeat, SQLCipher, local password recovery and locked native fixture',
      () async {
    final root = Directory(Platform.environment['JIEMEI_NATIVE_FIXTURE_DIR']!);
    expect(root.path.contains('security-implementation-20261224'), isTrue);
    await root.create(recursive: true);
    final crypto = await NativeCrypto.open(
        libraryPath: Platform.environment['JIEMEI_TEST_SODIUM_DLL']);
    final license = LicenseController(root: root, crypto: crypto);
    final session = VaultSession(
        crypto: crypto,
        root: root,
        databasePath: '${root.path}/jiemei.sqlite',
        beforeUnlock: (s) => license.requireValid(s),
        validateAccess: license.requireCachedValid);
    try {
      await session.load();
      if (!session.configured) {
        await session.setup(
            subject: 'jm10', password: 'Native-fixture-password-01');
      } else {
        await session.unlock('Native-fixture-password-01');
      }
      final recovery = session.recoveryCodeOnSetup!;
      var db = session.openDatabase(session.databasePath);
      final cipher =
          db.select('PRAGMA cipher_version').single.values.single.toString();
      expect(cipher, isNotEmpty);
      db.execute(
          'CREATE TABLE IF NOT EXISTS native_acceptance(value TEXT NOT NULL)');
      db.execute("INSERT INTO native_acceptance VALUES ('isolated-fixture')");
      await session.lock();
      expect(session.isUnlocked, isFalse);
      await session.recover(recovery, 'Native-fixture-password-02');
      db = session.openDatabase(session.databasePath);
      expect(db.select('SELECT value FROM native_acceptance').first['value'],
          'isolated-fixture');
      await session.lock();
      var rejected = false;
      try {
        await session.unlock('Native-fixture-password-01');
      } catch (_) {
        rejected = true;
      }
      expect(rejected, isTrue);
      await session.unlock('Native-fixture-password-02');
      expect(
          session
              .openDatabase(session.databasePath)
              .select('SELECT value FROM native_acceptance')
              .first['value'],
          'isolated-fixture');
      await session.lock();
      final bytes = await File(session.databasePath).readAsBytes();
      expect(utf8.decode(bytes.take(16).toList(), allowMalformed: true),
          isNot(startsWith('SQLite format 3')));
      stdout.writeln(jsonEncode({
        'cipherVersion': cipher,
        'locked': !session.isUnlocked,
        'recoveryRetainedData': true,
        'oldPasswordRejected': rejected,
        'encryptedHeader': true,
        'databaseSha256': sha256.convert(bytes).toString(),
        'root': root.absolute.path
      }));
    } finally {
      await session.dispose();
      license.dispose();
      VaultSession.active = null;
    }
  });
}
