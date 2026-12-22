// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/transfer/backup_service.dart';

void main() {
  test('local snapshot and portable share archive both carry image bytes',
      () async {
    final dir = Directory.systemTemp.createTempSync('image-export-');
    final source = File('${dir.path}/source/jiemei.sqlite');
    await source.parent.create();
    final target = File('${dir.path}/target/jiemei.sqlite');
    await target.parent.create();
    final db = AppDatabase.forTesting(NativeDatabase(source));
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'P', name: '品', boxesPerBoard: 40, piecesPerBox: 12));
    await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'AB',
        dateBatch: 'D',
        initialBoxes: 10,
        receivedAt: Value(DateTime(2026, 2, 3)),
        boxesPerBoard: 40));
    const images = ['aW1hZ2UtYQ==', 'aW1hZ2UtYg=='];
    await db.customStatement(
        'UPDATE batches SET location_images=?', [jsonEncode(images)]);
    await db.close();
    final service = BackupService(
        databaseFileName: 'jiemei.sqlite',
        documentsDirectoryProvider: () async => source.parent,
        databaseDirectoryProvider: () async => source.parent);
    final snapshot = await service.createLocalBackup();
    final package =
        await service.createSharePackage(snapshotPath: snapshot.filePath);
    final archive = ZipDecoder()
        .decodeBytes(await File(package.filePath).readAsBytes(), verify: true);
    expect(archive.files.any((f) => f.name.endsWith('.sqlite')), true);
    var receiver = AppDatabase.forTesting(NativeDatabase(target));
    await receiver.customSelect('SELECT 1').get();
    await receiver.close();
    final restore = BackupService(
        databaseFileName: 'jiemei.sqlite',
        documentsDirectoryProvider: () async => target.parent,
        databaseDirectoryProvider: () async => target.parent);
    await restore.importSharedBackupPackage(package.filePath);
    receiver = AppDatabase.forTesting(NativeDatabase(target));
    final row = await receiver
        .customSelect(
            'SELECT location_images,initial_boxes,received_at FROM batches')
        .getSingle();
    expect(jsonDecode(row.read<String>('location_images')), images);
    expect(row.read<int>('initial_boxes'), 10);
    expect(row.read<int>('received_at'),
        DateTime(2026, 2, 3).millisecondsSinceEpoch ~/ 1000);
    await receiver.close();
    final legacySource = sqlite.sqlite3.open(source.path);
    legacySource.execute('ALTER TABLE batches DROP COLUMN received_at');
    legacySource.execute('PRAGMA user_version=27');
    legacySource.close();
    final legacyTarget = sqlite.sqlite3.open(target.path);
    legacyTarget.execute('ALTER TABLE batches DROP COLUMN received_at');
    legacyTarget.execute('PRAGMA user_version=27');
    legacyTarget.close();
    await restore.importDatabaseFromPath(source.path);
    receiver = AppDatabase.forTesting(NativeDatabase(target));
    final legacy = (await receiver.select(receiver.batches).get()).single;
    expect(legacy.receivedAt, isNull);
    expect(legacy.initialBoxes, 10);
    await receiver.close();
    print(
        'IMAGES_BACKUP localSnapshot=true portableZip=true restoredContents=2 stock10=true inboundDatePreserved=true legacy27InboundUnknown=true');
    dir.deleteSync(recursive: true);
  });
}
