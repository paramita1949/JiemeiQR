// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/transfer/backup_service.dart';

const platform = 'windows';
const peer = 'mobile';
final fixtures = Directory(Platform.environment['QRSCAN_UNIFIED_FIXTURES'] ??
    '${Directory.current.parent.path}/artifacts/outbound-calendar-columns-20261222-1413/unified/update-inbound/fixtures');
final fixed = DateTime(2026, 6, 4, 12);

Future<Map<String, Object?>> contents(AppDatabase db) async => {
      for (final table in ['products', 'batches', 'stock_movements'])
        table: (await db.customSelect('SELECT * FROM $table ORDER BY id').get())
            .map((r) => r.data)
            .toList(),
    };

BackupService backup(File dbFile, {int schema = 28}) => BackupService(
    databaseFileName: 'jiemei.sqlite',
    sqliteSchemaVersion: schema,
    documentsDirectoryProvider: () async => dbFile.parent,
    databaseDirectoryProvider: () async => dbFile.parent,
    nowProvider: () => fixed);

Future<void> seed(AppDatabase db) async {
  final product = await db.into(db.products).insert(ProductsCompanion.insert(
      code: 'INBOUND',
      name: '互导日期样品',
      piecesPerBox: 12,
      boxesPerBoard: 40,
      createdAt: Value(fixed)));
  for (var i = 0; i < 3; i++) {
    final received = i == 2 ? null : DateTime(2026 + i, 6, 4);
    final id = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'ACTUAL-$i',
        dateBatch: '2030.9.${i + 1}',
        receivedAt: Value(received),
        initialBoxes: 100 + i,
        boxesPerBoard: 40,
        location: Value('库位-$i'),
        locationImages: const Value('["aW1hZ2UtYQ==","aW1hZ2UtYg=="]'),
        remark: Value('独立入库日期-$i'),
        createdAt: Value(fixed)));
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: id,
        movementDate: fixed,
        type: StockMovementType.orderOut,
        boxes: 7 + i,
        createdAt: Value(fixed)));
  }
}

void main() {
  setUpAll(() async {
    await fixtures.create(recursive: true);
    final incoming = Directory('test/fixtures/inbound_interop');
    for (final file in incoming.listSync().whereType<File>()) {
      final name = file.uri.pathSegments.last;
      await file.copy('${fixtures.path}/$name');
    }
  });
  test(
      'export actual schema28 and old27 fixtures with JSON and SQLite payloads',
      () async {
    await fixtures.create(recursive: true);
    final folder =
        await Directory.systemTemp.createTemp('unified-$platform-export-');
    final source = File('${folder.path}/jiemei.sqlite');
    final db = AppDatabase.forTesting(NativeDatabase(source));
    try {
      await seed(db);
      final rows = await db.select(db.batches).get();
      final jsonRows =
          jsonDecode(jsonEncode(rows.map((b) => b.toJson()).toList())) as List;
      for (var i = 0; i < rows.length; i++) {
        final decoded =
            BatchRecord.fromJson(Map<String, dynamic>.from(jsonRows[i] as Map));
        expect(decoded, rows[i]);
      }
      expect(rows.map((r) => r.receivedAt),
          [DateTime(2026, 6, 4), DateTime(2027, 6, 4), null]);
      expect(rows.last.dateBatch, '2030.9.3');
      final expected = await contents(db);
      await File('${fixtures.path}/$platform-batches.json')
          .writeAsString(jsonEncode(jsonRows));
      await File('${fixtures.path}/$platform-expected28.json')
          .writeAsString(jsonEncode(expected));
      await db.close();
      final snapshot = await backup(source).createLocalBackup();
      final info =
          jsonDecode(await File(snapshot.infoPath).readAsString()) as Map;
      expect(info['reason'], 'manual');
      final package = await backup(source)
          .createSharePackage(snapshotPath: snapshot.filePath);
      await File(package.filePath)
          .copy('${fixtures.path}/$platform-schema28.jiemei');
      final legacyDir = await Directory('${folder.path}/legacy').create();
      final legacy = await source.copy('${legacyDir.path}/jiemei.sqlite');
      final raw = sqlite.sqlite3.open(legacy.path);
      try {
        raw.execute('ALTER TABLE batches DROP COLUMN received_at');
        raw.execute('PRAGMA user_version=27');
      } finally {
        raw.close();
      }
      final expected27 = jsonDecode(jsonEncode(expected)) as Map;
      for (final row in expected27['batches'] as List) {
        row['received_at'] = null;
      }
      await File('${fixtures.path}/$platform-expected27.json')
          .writeAsString(jsonEncode(expected27));
      final oldPackage = await backup(legacy, schema: 27).createSharePackage();
      await File(oldPackage.filePath)
          .copy('${fixtures.path}/$platform-schema27.jiemei');
      await legacy.copy('${fixtures.path}/$platform-schema27.sqlite');
      print(
          'EXPORT platform=$platform JSONRoundTrip=3 receivedYears=2026,2027,null realPackages=28,27 products=1 batches=3 movements=3');
    } finally {
      await db.close();
      await folder.delete(recursive: true);
    }
  });

  test(
      'real migration from SQLite user_version27 to28 keeps unknown dates null',
      () async {
    final folder =
        await Directory.systemTemp.createTemp('unified-$platform-migration-');
    final file = await File('${fixtures.path}/$platform-schema27.sqlite')
        .copy('${folder.path}/jiemei.sqlite');
    final raw = sqlite.sqlite3.open(file.path);
    try {
      expect(raw.select('PRAGMA user_version').single['user_version'], 27);
      expect(raw.select('PRAGMA table_info(batches)').map((r) => r['name']),
          isNot(contains('received_at')));
    } finally {
      raw.close();
    }
    final db = AppDatabase.forTesting(NativeDatabase(file));
    try {
      final rows = await db.select(db.batches).get();
      expect(rows.map((r) => r.receivedAt), everyElement(isNull));
      expect(
          rows.map((r) => r.dateBatch), ['2030.9.1', '2030.9.2', '2030.9.3']);
      expect(
          jsonDecode(jsonEncode(await contents(db))),
          jsonDecode(await File('${fixtures.path}/$platform-expected27.json')
              .readAsString()));
      expect(
          (await db.customSelect('PRAGMA user_version').getSingle())
              .data['user_version'],
          28);
      print(
          'MIGRATION platform=$platform actualSQLite27to28=true receivedAt=null dateBatchUnchanged=true allFixtureRowsEqual=true');
    } finally {
      await db.close();
      await folder.delete(recursive: true);
    }
  });

  test(
      'import peer actual batch JSON into database and compare all batch columns',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    try {
      await db.into(db.products).insert(ProductsCompanion.insert(
          code: 'INBOUND',
          name: '互导日期样品',
          piecesPerBox: 12,
          boxesPerBoard: 40,
          createdAt: Value(fixed)));
      final values = jsonDecode(
              await File('${fixtures.path}/$peer-batches.json').readAsString())
          as List;
      for (final value in values) {
        final batch =
            BatchRecord.fromJson(Map<String, dynamic>.from(value as Map));
        await db.into(db.batches).insert(batch.toCompanion(true));
      }
      final observed = (await contents(db))['batches'];
      final expected = jsonDecode(
          await File('${fixtures.path}/$peer-expected28.json')
              .readAsString()) as Map;
      expect(jsonDecode(jsonEncode(observed)), expected['batches']);
      print(
          'JSON_IMPORT $peer->$platform decodedRows=3 actualDBInsert=true allBatchColumnsEqual=true receivedYears=2026,2027,null');
    } finally {
      await db.close();
    }
  });

  for (final version in [28, 27]) {
    test(
        'import real $peer schema$version archive and compare database content',
        () async {
      final incoming = File('${fixtures.path}/$peer-schema$version.jiemei');
      final bytes = await incoming.readAsBytes();
      final hash = sha256.convert(bytes).toString();
      final archive = ZipDecoder().decodeBytes(bytes, verify: true);
      final manifest = jsonDecode(utf8.decode(
          archive.findFile('manifest.json')!.content as List<int>)) as Map;
      expect(manifest['type'], 'jiemei-backup-share');
      expect(manifest['sqliteSchemaVersion'], version);
      expect(manifest['databaseFileName'], 'jiemei.sqlite');
      expect(archive.findFile('jiemei.sqlite'), isNotNull);
      final folder =
          await Directory.systemTemp.createTemp('unified-$peer-to-$platform-');
      final target = File('${folder.path}/jiemei.sqlite');
      var db = AppDatabase.forTesting(NativeDatabase(target));
      try {
        await db.into(db.products).insert(ProductsCompanion.insert(
            code: 'REPLACE-ME',
            name: '接收端旧数据',
            piecesPerBox: 12,
            boxesPerBoard: 40));
        await db.close();
        final result =
            await backup(target).importSharedBackupPackage(incoming.path);
        expect(await File(result.backupFilePath).exists(), true);
        db = AppDatabase.forTesting(NativeDatabase(target));
        final observed = await contents(db);
        final expected = jsonDecode(
            await File('${fixtures.path}/$peer-expected$version.json')
                .readAsString());
        expect(jsonDecode(jsonEncode(observed)), expected);
        final rows = await db.select(db.batches).get();
        expect(rows.last.receivedAt, isNull);
        expect(
            rows.first.receivedAt, version == 28 ? DateTime(2026, 6, 4) : null);
        expect(rows[1].receivedAt, version == 28 ? DateTime(2027, 6, 4) : null);
        expect(
            (await db.customSelect('PRAGMA user_version').getSingle())
                .data['user_version'],
            28);
        expect(sha256.convert(await incoming.readAsBytes()).toString(), hash);
        await File(
                '${fixtures.path}/$peer-to-$platform-schema$version-observed.json')
            .writeAsString(jsonEncode(observed));
        print(
            'CROSS_IMPORT $peer->$platform schema=$version manifestJSON=true actualSQLImport=true allColumnsEqual=true sourceUnchanged=true unknown=null initialBoxes=100,101,102 movements=7,8,9');
      } finally {
        await db.close();
        await folder.delete(recursive: true);
      }
    });
  }
}
