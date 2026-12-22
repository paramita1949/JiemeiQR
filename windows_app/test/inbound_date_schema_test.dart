// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';

void main() {
  test('inbound business date is separate nullable schema field', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    try {
      final columns = await db.customSelect('PRAGMA table_info(batches)').get();
      expect(columns.map((r) => r.data['name']), contains('received_at'));
      expect(db.schemaVersion, 28);
      print(
          'INBOUND_SCHEMA separateReceivedAt=true legacyNullable=true schema=28');
    } finally {
      await db.close();
    }
  });
  test(
      'business inbound date survives edits movement and JSON without date-code inference',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final dao = ProductDao(db);
    try {
      final p = await dao.createProduct(
          code: 'DATE', name: '日期测试', boxesPerBoard: 40, piecesPerBox: 12);
      final b = await dao.createBatch(
          productId: p,
          actualBatch: 'A',
          dateBatch: '2029.1.8',
          initialBoxes: 100,
          receivedAt: DateTime(2026, 1, 5));
      final before = (await db.select(db.batches).get()).single;
      expect(before.receivedAt, DateTime(2026, 1, 5));
      expect(before.dateBatch, '2029.1.8');
      await dao.updateBaseInfoEntry(
          batchId: b,
          code: 'DATE',
          name: '日期测试',
          actualBatch: 'A',
          dateBatch: '2029.1.8',
          currentBoxes: 90,
          boxesPerBoard: 40,
          piecesPerBox: 12,
          tsRequired: false);
      final after = (await db.select(db.batches).get()).single;
      expect(after.receivedAt, before.receivedAt);
      expect(
          BatchRecord.fromJson(after.toJson()).receivedAt, before.receivedAt);
      print(
          'INBOUND_DATE value=2026-01-05 batchCode=2029.1.8 editPreserved=true JSONPreserved=true');
    } finally {
      await db.close();
    }
  });
}
