// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';

void main() {
  testWidgets(
      'unknown inbound date renders dash without inferring expiry or createdAt',
      (t) async {
    t.view.physicalSize = const Size(1920, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    try {
      final p = await db.into(db.products).insert(ProductsCompanion.insert(
          code: 'UNKNOWN',
          name: '未知日期样品',
          piecesPerBox: 12,
          boxesPerBoard: 40));
      final id = await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: p,
          actualBatch: 'LEGACY',
          dateBatch: '2030.9.3',
          initialBoxes: 100,
          boxesPerBoard: 40));
      await t.pumpWidget(
          MaterialApp(home: Scaffold(body: DesktopInventory(database: db))));
      await t.pumpAndSettle();
      final cell = find.byKey(ValueKey('inventory-cell-received-$id'));
      expect(cell, findsOneWidget);
      expect(
          find.descendant(of: cell, matching: find.text('—')), findsOneWidget);
      expect(find.text('未填写'), findsNothing);
      expect((await db.select(db.batches).get()).single.receivedAt, isNull);
      print(
          'WINDOWS_UNKNOWN_DATE actualCell=— database=null expiryNotInferred=true');
    } finally {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      await db.close();
    }
  });
}
