// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_base_editor.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'package:qrscan_windows/features/transfer/backup_service.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

void main() {
  Future<void> requirePhotos(AppDatabase db) async {
    final columns = await db.customSelect('PRAGMA table_info(batches)').get();
    final has = columns.any((r) => r.data['name'] == 'location_images');
    print('LOCATION_SCHEMA=${db.schemaVersion};HAS_IMAGES=$has');
    expect(has, true);
    expect(db.schemaVersion, 29);
  }

  Future<int> seed(AppDatabase db) async {
    final dao = ProductDao(db);
    final p = await dao.createProduct(
        code: 'LOCATION', name: '测试成品', boxesPerBoard: 40, piecesPerBox: 12);
    return dao.createBatch(
        productId: p,
        actualBatch: 'B1',
        dateBatch: 'D1',
        initialBoxes: 10,
        location: '4楼 A01');
  }

  const photos = ['aW1hZ2Ux', 'aW1hZ2Uy'];
  test('multiple images survive reopen and ordinary batch editing', () async {
    final dir = Directory.systemTemp.createTempSync('location-contract-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/data.sqlite');
    var db = AppDatabase.forTesting(NativeDatabase(file));
    try {
      await requirePhotos(db);
      final id = await seed(db);
      await db.customStatement(
          'UPDATE batches SET location_images=? WHERE id=?',
          [jsonEncode(photos), id]);
      await db.close();
      db = AppDatabase.forTesting(NativeDatabase(file));
      await ProductDao(db).updateBaseInfoEntry(
          batchId: id,
          code: 'LOCATION',
          name: '测试成品',
          actualBatch: 'B1',
          dateBatch: 'D1',
          currentBoxes: 10,
          boxesPerBoard: 40,
          piecesPerBox: 12,
          tsRequired: false,
          location: '4楼 A02');
      final row = await db
          .customSelect('SELECT location_images, location FROM batches')
          .getSingle();
      expect(jsonDecode(row.data['location_images'] as String), photos);
      expect(row.data['location'], '4楼 A02');
      print('LOCATION_REOPEN=2;ORDINARY_EDIT=2;STOCK=10');
    } finally {
      await db.close();
    }
  });
  test('schema26 upgrades without changing stock or location', () async {
    final dir = Directory.systemTemp.createTempSync('location-migration-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/data.sqlite');
    var db = AppDatabase.forTesting(NativeDatabase(file));
    try {
      await requirePhotos(db);
      await seed(db);
    } finally {
      await db.close();
    }
    final raw = sqlite.sqlite3.open(file.path);
    raw.execute('ALTER TABLE batches DROP COLUMN location_images');
    raw.execute('PRAGMA user_version=26');
    raw.close();
    db = AppDatabase.forTesting(NativeDatabase(file));
    try {
      await requirePhotos(db);
      final row = await db
          .customSelect(
              'SELECT location_images, initial_boxes, location FROM batches')
          .getSingle();
      expect(row.data['location_images'], '[]');
      expect(row.data['initial_boxes'], 10);
      expect(row.data['location'], '4楼 A01');
      print('LOCATION_MIGRATION=26->27;IMAGES=[];STOCK=10');
    } finally {
      await db.close();
    }
  });
  test('backup carries images and old backup defaults to no images', () async {
    final dir = Directory.systemTemp.createTempSync('location-backup-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final incoming = File('${dir.path}/incoming.sqlite'),
        target = File('${dir.path}/target.sqlite');
    var db = AppDatabase.forTesting(NativeDatabase(incoming));
    try {
      await requirePhotos(db);
      await seed(db);
      await db.customStatement(
          'UPDATE batches SET location_images=?', [jsonEncode(photos)]);
    } finally {
      await db.close();
    }
    db = AppDatabase.forTesting(NativeDatabase(target));
    await db.customSelect('SELECT 1').get();
    await db.close();
    final oldTarget = sqlite.sqlite3.open(target.path);
    oldTarget.execute('ALTER TABLE batches DROP COLUMN location_images');
    oldTarget.execute('PRAGMA user_version=26');
    oldTarget.close();
    final service = BackupService(
        // 导入之前接收端尚未打开升级，验证26版目标库也能接收多图。
        databaseFileName: target.path,
        documentsDirectoryProvider: () async => dir,
        databaseDirectoryProvider: () async => dir);
    expect(BackupService.currentSqliteSchemaVersion, 29);
    await service.importDatabaseFromPath(incoming.path);
    db = AppDatabase.forTesting(NativeDatabase(target));
    try {
      final row = await db
          .customSelect('SELECT location_images FROM batches')
          .getSingle();
      expect(jsonDecode(row.data['location_images'] as String), photos);
    } finally {
      await db.close();
    }
    final raw = sqlite.sqlite3.open(incoming.path);
    raw.execute('ALTER TABLE batches DROP COLUMN location_images');
    raw.execute('PRAGMA user_version=26');
    raw.close();
    await service.importDatabaseFromPath(incoming.path);
    db = AppDatabase.forTesting(NativeDatabase(target));
    try {
      final row = await db
          .customSelect('SELECT location_images FROM batches')
          .getSingle();
      expect(row.data['location_images'], '[]');
      print('LOCATION_BACKUP=2;OLD_BACKUP=[]');
    } finally {
      await db.close();
    }
  });
  testWidgets('base editor offers location photo adding', (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopBaseEditor(
                database: db,
                task: DesktopTaskContext(),
                onSaved: (_, __) {},
                onCancel: () {}))));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('location-photos-add')), findsOneWidget);

    print('LOCATION_EDITOR=files-multi');
    await t.pumpWidget(const SizedBox.shrink());
  });
}
