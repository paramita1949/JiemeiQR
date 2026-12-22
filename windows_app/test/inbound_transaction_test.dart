// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';

void main() {
  testWidgets('same input inbound schema default and years', (t) async {
    t.view.physicalSize = const Size(1920, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final columns = await db.customSelect('PRAGMA table_info(batches)').get();
    expect(columns.map((r) => r.data['name']), contains('received_at'));
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '19723', name: '日期测试', boxesPerBoard: 40, piecesPerBox: 30));
    for (var i = 0; i < 3; i++) {
      final b = await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: p,
          actualBatch: 'B$i',
          dateBatch: '2030.1.1',
          initialBoxes: i == 2 ? 0 : 100,
          boxesPerBoard: 40));
      await db.customStatement('UPDATE batches SET received_at=? WHERE id=?',
          [DateTime(2026 + i, 1, 1).millisecondsSinceEpoch ~/ 1000, b]);
    }
    await t.pumpWidget(
        MaterialApp(home: Scaffold(body: DesktopInventory(database: db))));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('desktop-inventory-3')), findsNothing);
    expect(find.byKey(const ValueKey('inventory-year-2027')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('inventory-year-2027')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('desktop-inventory-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-inventory-1')), findsNothing);
    expect(find.byKey(const ValueKey('inventory-header-received')),
        findsOneWidget);
    expect(
        find.byKey(const ValueKey('inventory-header-initial')), findsOneWidget);
    expect(find.byIcon(Icons.drag_indicator), findsNothing);
    print(
        'INBOUND_TRANSACTION schema28=true defaultInStock=true yearsDynamic=true initialColumn=true longPressNoIcon=true');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await db.close();
  });
}
