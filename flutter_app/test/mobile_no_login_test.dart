import 'dart:io';
import 'dart:convert';

import 'package:archive/archive.dart';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/features/security/mobile_backup_session.dart';
import 'package:qrscan_flutter/features/security/security_runtime.dart';
import 'package:qrscan_flutter/features/transfer/backup_service.dart';
import 'package:qrscan_flutter/features/transfer/cloud_backup_service.dart';
import 'package:qrscan_flutter/main.dart';

class _LegacyCloudApi implements CloudBackupApi {
  _LegacyCloudApi(this.payload);
  final List<int> payload;
  @override
  String get sessionScope => 'mobile-legacy-cloud-test';
  @override
  Future<List<int>> downloadPackage(
          {required CloudBackupSession session, String? objectPath}) async =>
      payload;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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
    final encrypted = session.openDatabase(path);
    encrypted.close();
    VaultSession.active = session;
    return session;
  }

  Future<Uint8List> oldPlainDatabase(int stock) async {
    final file = File('${root.path}/old-plain-$stock.sqlite');
    final database = AppDatabase.forTesting(NativeDatabase(file));
    final id = await database.into(database.products).insert(
          ProductsCompanion.insert(
            code: 'P1',
            name: '旧版云端库存',
            boxesPerBoard: 40,
            piecesPerBox: 12,
          ),
        );
    await database.into(database.batches).insert(
          BatchesCompanion.insert(
            productId: id,
            actualBatch: 'AB',
            dateBatch: 'D',
            initialBoxes: stock,
            boxesPerBoard: 40,
          ),
        );
    await database.close();
    return file.readAsBytes();
  }

  BackupService backup(MobileBackupSession session) => BackupService(
      databaseFileName: session.databasePath,
      documentsDirectoryProvider: () async => session.root,
      databaseDirectoryProvider: () async => session.root,
      nowProvider: () => DateTime(2026, 12, 24, 16, 4, 5));

  test('phone starts without login and stores SQLCipher database bytes',
      () async {
    final session = await phone('sender', 10);
    expect(session.isUnlocked, isTrue);
    expect(await session.metadataFile.exists(), isFalse);
    expect(
        PortableBackup.isPlainSqlite(
            await File(session.databasePath).readAsBytes()),
        isFalse);
    await session.lock();
    expect(session.isUnlocked, isTrue);
    await session.load();
  });

  test(
      'notification connection opens the same encrypted database independently',
      () async {
    final foreground = await phone('notification', 27);
    final background = MobileBackupSession(
      crypto: crypto,
      root: foreground.root,
      databasePath: foreground.databasePath,
    );
    sessions.add(background);
    VaultSession.active = null;
    await background.load();
    final db = AppDatabase.forNotificationAction(session: background);
    try {
      final batches = await db.select(db.batches).get();
      expect(batches.single.initialBoxes, 27);
      expect(VaultSession.active, isNull);
    } finally {
      await db.close();
    }
  });

  test('phone encrypted export and import preserve data without login',
      () async {
    final sender = await phone('sender', 10);
    final exported = await backup(sender).createLocalBackup();
    expect(
        PortableBackup.isBuiltInEnvelope(
          await File(exported.filePath).readAsBytes(),
        ),
        isTrue);
    final receiver = await phone('receiver', 2);
    final result =
        await backup(receiver).importSharedBackupPackage(exported.filePath);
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
    expect(
        PortableBackup.isPlainSqlite(
            await File(receiver.databasePath).readAsBytes()),
        isFalse);
  });

  test('corrupt encrypted backup does not overwrite phone data', () async {
    final sender = await phone('sender', 10);
    final exported = await backup(sender).createLocalBackup();
    final damaged = File('${root.path}/damaged.jiemei');
    final bytes = await File(exported.filePath).readAsBytes();
    bytes[bytes.length - 1] ^= 0x01;
    await damaged.writeAsBytes(bytes);
    final receiver = await phone('receiver', 2);
    await expectLater(backup(receiver).importSharedBackupPackage(damaged.path),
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

  test('old cloud ZIP database restores on phone without local login',
      () async {
    final database = await oldPlainDatabase(10);
    final manifest = utf8.encode(jsonEncode({
      'type': 'jiemei-backup-share',
      'version': 1,
      'appVersion': '4.7.30',
      'sqliteSchemaVersion': BackupService.currentSqliteSchemaVersion,
    }));
    final package = ZipEncoder().encode(Archive()
      ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
      ..addFile(ArchiveFile('jiemei.sqlite', database.length, database)));
    final receiver = await phone('legacy-receiver', 2);
    final cloud = CloudBackupService(
      api: _LegacyCloudApi(package),
      documentsDirectoryProvider: () async => receiver.root,
      nowProvider: () => DateTime(2026, 12, 24, 16, 4),
    );
    const login = CloudBackupSession(
      email: 'admin@jiemei.com',
      role: CloudBackupRole.admin,
      accessToken: 'test-token',
    );
    final downloaded = await cloud.downloadPackage(session: login);
    final result = await backup(receiver).importEncryptedBackupPackage(
      downloaded.path,
      expectedGeneration: receiver.generation,
    );
    expect(result.importedFromPath, downloaded.path);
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
  });

  test('old raw cloud SQLite database restores on phone without login',
      () async {
    final rawDatabase = await oldPlainDatabase(10);
    final receiver = await phone('raw-cloud-receiver', 2);
    final cloud = CloudBackupService(
      api: _LegacyCloudApi(rawDatabase),
      documentsDirectoryProvider: () async => receiver.root,
    );
    const login = CloudBackupSession(
      email: 'admin@jiemei.com',
      role: CloudBackupRole.admin,
      accessToken: 'test-token',
    );
    final downloaded = await cloud.downloadPackage(session: login);
    final result = await backup(receiver).importEncryptedBackupPackage(
      downloaded.path,
      expectedGeneration: receiver.generation,
    );
    expect(result.importedFromPath, downloaded.path);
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
  });

  test('old cloud ZIP restore survives a stale same-second extraction file',
      () async {
    final database = await oldPlainDatabase(10);
    final manifest = utf8.encode(jsonEncode({
      'type': 'jiemei-backup-share',
      'version': 1,
      'appVersion': '4.7.30',
      'sqliteSchemaVersion': BackupService.currentSqliteSchemaVersion,
    }));
    final package = ZipEncoder().encode(Archive()
      ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
      ..addFile(ArchiveFile('jiemei.sqlite', database.length, database)));
    final receiver = await phone('stale-cloud-receiver', 2);
    final stale = Directory('${receiver.root.path}/imports/20261224-160405');
    await stale.create(recursive: true);
    await File('${stale.path}/jiemei.sqlite')
        .writeAsBytes([1, 2, 3], flush: true);
    final cloud = CloudBackupService(
      api: _LegacyCloudApi(package),
      documentsDirectoryProvider: () async => receiver.root,
      nowProvider: () => DateTime(2026, 12, 24, 16, 4, 5),
    );
    const login = CloudBackupSession(
      email: 'admin@jiemei.com',
      role: CloudBackupRole.admin,
      accessToken: 'test-token',
    );
    final downloaded = await cloud.downloadPackage(session: login);
    await backup(receiver).importEncryptedBackupPackage(
      downloaded.path,
      expectedGeneration: receiver.generation,
    );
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
    expect(await File('${stale.path}/jiemei.sqlite').readAsBytes(), [1, 2, 3]);
    final leftovers = await Directory('${receiver.root.path}/imports')
        .list()
        .where((entity) => entity.path.contains('cloud-restore-'))
        .toList();
    expect(leftovers, isEmpty);
  });

  test('cloud JMBK3 restore replaces mobile database without restore code',
      () async {
    final sender = await phone('encrypted-cloud-sender', 10);
    final package = await backup(sender).createSharePackage();
    final bytes = await File(package.filePath).readAsBytes();
    final receiver = await phone('encrypted-cloud-receiver', 2);
    final cloud = CloudBackupService(
      api: _LegacyCloudApi(bytes),
      documentsDirectoryProvider: () async => receiver.root,
    );
    const login = CloudBackupSession(
      email: 'admin@jiemei.com',
      role: CloudBackupRole.admin,
      accessToken: 'test-token',
    );
    final downloaded = await cloud.downloadPackage(session: login);
    await backup(receiver).importSharedBackupPackage(downloaded.path);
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
