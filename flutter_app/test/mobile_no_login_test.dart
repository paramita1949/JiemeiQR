import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/features/security/mobile_backup_session.dart';
import 'package:qrscan_flutter/features/security/security_runtime.dart';
import 'package:qrscan_flutter/features/transfer/backup_service.dart';
import 'package:qrscan_flutter/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NativeCrypto crypto;
  late Directory root;
  final sessions = <MobileBackupSession>[];
  setUpAll(() async {
    final library = Platform.environment['JIEMEI_TEST_SODIUM_DLL'];
    crypto = library == null
        ? await initializeSecurityCrypto()
        : await NativeCrypto.open(libraryPath: library);
  });
  setUp(() async {
    VaultSession.active = null;
    root = await Directory.systemTemp.createTemp('mobile-no-login-');
  });
  tearDown(() async {
    for (final session in sessions) {
      await session.dispose();
    }
    sessions.clear();
    VaultSession.active = null;
    await root.delete(recursive: true);
  });

  Future<MobileBackupSession> phone(String name, int stock) async {
    final directory = Directory('${root.path}/$name');
    await directory.create();
    final path = '${directory.path}/jiemei.sqlite';
    final database = AppDatabase.forTesting(NativeDatabase(File(path)));
    final id = await database.into(database.products).insert(
        ProductsCompanion.insert(
            code: 'P1', name: '手机库存', boxesPerBoard: 40, piecesPerBox: 12));
    await database.into(database.batches).insert(BatchesCompanion.insert(
        productId: id,
        actualBatch: 'AB',
        dateBatch: 'D',
        initialBoxes: stock,
        boxesPerBoard: 40));
    await database.close();
    final session = MobileBackupSession(
        crypto: crypto, root: directory, databasePath: path);
    sessions.add(session);
    await session.load();
    VaultSession.active = session;
    return session;
  }

  BackupService backup(MobileBackupSession session) => BackupService(
      databaseFileName: session.databasePath,
      documentsDirectoryProvider: () async => session.root,
      databaseDirectoryProvider: () async => session.root);

  test(
      'phone starts and restarts without account, password or local encryption',
      () async {
    final session = await phone('sender', 10);
    final code = session.backupCode;
    expect(session.isUnlocked, isTrue);
    expect(await session.metadataFile.exists(), isFalse);
    expect(
        PortableBackup.isPlainSqlite(
            await File(session.databasePath).readAsBytes()),
        isTrue);
    await session.lock();
    expect(session.isUnlocked, isTrue);
    await session.load();
    expect(session.backupCode, code);
  });

  test('phone encrypted export and import preserve data without login',
      () async {
    final sender = await phone('sender', 10);
    final code = sender.backupCode;
    final exported = await backup(sender).createLocalBackup();
    expect(
        PortableBackup.isEnvelope(await File(exported.filePath).readAsBytes()),
        isTrue);
    final receiver = await phone('receiver', 2);
    final receiverCode = receiver.backupCode;
    final result = await backup(receiver)
        .importDatabaseFromPath(exported.filePath, recoveryCode: code);
    expect(result.importedFromPath, exported.filePath);
    final db = receiver.openDatabase(receiver.databasePath);
    try {
      expect(
          db
              .select('SELECT initial_boxes FROM batches')
              .single['initial_boxes'],
          10);
    } finally {
      db.close();
    }
    expect(receiver.backupCode, receiverCode);
    expect(
        PortableBackup.isPlainSqlite(
            await File(receiver.databasePath).readAsBytes()),
        isTrue);
  });

  test('wrong backup recovery code does not overwrite phone data', () async {
    final sender = await phone('sender', 10);
    final exported = await backup(sender).createLocalBackup();
    final receiver = await phone('receiver', 2);
    await expectLater(
        backup(receiver).importDatabaseFromPath(exported.filePath,
            recoveryCode: '00000000000000000000000000000000'),
        throwsA(anything));
    final db = receiver.openDatabase(receiver.databasePath);
    try {
      expect(
          db
              .select('SELECT initial_boxes FROM batches')
              .single['initial_boxes'],
          2);
    } finally {
      db.close();
    }
  });

  test('previous password vault is preserved rather than replaced', () async {
    final session = MobileBackupSession(
        crypto: crypto, root: root, databasePath: '${root.path}/jiemei.sqlite');
    sessions.add(session);
    await session.metadataFile.parent.create(recursive: true);
    await session.metadataFile.writeAsString('previous-encrypted-vault');
    await expectLater(session.load(), throwsStateError);
    expect(
        await session.metadataFile.readAsString(), 'previous-encrypted-vault');
    expect(await File(session.databasePath).exists(), isFalse);
  });

  testWidgets('phone home survives background/resume without login fields',
      (tester) async {
    final session = (await tester.runAsync(() => phone('phone', 10)))!;
    final db = AppDatabase();
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => root.path);
    await tester.pumpWidget(QrScanApp(database: db));
    await tester.pumpAndSettle();
    expect(find.text('数据备份'), findsOneWidget);
    expect(find.text('登录'), findsNothing);
    expect(find.text('设置密码'), findsNothing);
    expect(find.text('锁定资料'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(session.isUnlocked, isTrue);
    expect(find.text('数据备份'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(db.close);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
}
