import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/delivery_plan_dao.dart';
import 'package:qrscan_windows/data/daos/qr_preview_history_dao.dart';
import 'package:qrscan_windows/data/daos/broken_box_code_dao.dart';
import 'package:qrscan_windows/features/delivery_plan/delivery_plan_ocr_models.dart';
import 'package:qrscan_windows/features/transfer/backup_service.dart';

void main() {
  test('SQL restore includes plan and exact QR history without replacing file',
      () async {
    final temp = Directory.systemTemp.createTempSync('desktop-final-backup-');
    final target = File('${temp.path}/target.sqlite'),
        incoming = File('${temp.path}/incoming.sqlite');
    final old = AppDatabase.forTesting(NativeDatabase(target));
    await old.into(old.products).insert(ProductsCompanion.insert(
        code: 'OLD', name: '旧数据', boxesPerBoard: 40, piecesPerBox: 12));
    await old.close();
    final source = AppDatabase.forTesting(NativeDatabase(incoming));
    final p = await source.into(source.products).insert(
        ProductsCompanion.insert(
            code: 'NEW', name: '新数据', boxesPerBoard: 40, piecesPerBox: 12));
    await source.into(source.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'BATCH01',
        dateBatch: '261218',
        initialBoxes: 20,
        boxesPerBoard: 40));
    await DeliveryPlanDao(source)
        .createRecordFromDraft(DeliveryPlanOcrDraft(rows: const [
      DeliveryPlanOcrRow(
          productCode: 'NEW',
          productName: '新数据',
          actualBatch: 'BATCH01',
          dateBatch: '261218',
          stockTotalBoxes: 20,
          deliveryPlanAvailableBoxes: 3)
    ]));
    await QrPreviewHistoryDao(source).insert(QrPreviewHistoryEntry(
        source: '电脑随机生成',
        actualBatch: 'BATCH01',
        startSerial: '0000000001',
        endSerial: '0000000008',
        generatedCount: 2,
        rawContent: '00P0000000001BATCH01ZZ',
        prefix: '00P',
        suffix: 'ZZ',
        createdAt: DateTime(2026, 12, 18),
        generatedCodes: const [
          '00P0000000001BATCH01ZZ',
          '00P0000000008BATCH01ZZ'
        ]));
    await BrokenBoxCodeDao(source).insert(
        day: '2026-12-18',
        productCode: 'NEW',
        actualBatch: 'BATCH01',
        fullCode: '00P0000000001BATCH01ZZ');
    await source.close();
    final service = BackupService(
        databaseFileName: 'target.sqlite',
        documentsDirectoryProvider: () async => temp,
        databaseDirectoryProvider: () async => temp);
    final result = await service.importDatabaseFromPath(incoming.path);
    expect(File(result.backupFilePath).existsSync(), true);
    expect(target.existsSync(), true);
    expect(incoming.existsSync(), true);
    final restored = AppDatabase.forTesting(NativeDatabase(target));
    expect((await restored.select(restored.products).get()).single.code, 'NEW');
    expect((await restored.select(restored.batches).get()).single.initialBoxes,
        20);
    expect(await DeliveryPlanDao(restored).recordSummaries(), hasLength(1));
    expect((await QrPreviewHistoryDao(restored).latest()).single.generatedCodes,
        hasLength(2));
    expect(await BrokenBoxCodeDao(restored).latest(), hasLength(1));
    expect(await restored.select(restored.stockMovements).get(), isEmpty);
    await restored.close();
    temp.deleteSync(recursive: true);
  });
}
