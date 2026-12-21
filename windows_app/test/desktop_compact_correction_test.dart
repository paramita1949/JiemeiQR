// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_new_order.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'package:qrscan_windows/features/desktop/desktop_daily_report.dart';

void main() {
  testWidgets('new order is compact at 1920 rather than stretched', (t) async {
    t.view.physicalSize = const Size(1920, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopNewOrderWorkspace(
                database: db, task: DesktopTaskContext(), onCreated: (_) {}))));
    await t.pumpAndSettle();
    final size = t.getSize(find.byKey(const ValueKey('desktop-new-order')));
    print('ORDER_FORM_WIDTH=${size.width}');
    expect(size.width, lessThanOrEqualTo(640));
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await db.close();
  });
  testWidgets('entire daily row selects exact batch including quantity',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'P', name: '品名', boxesPerBoard: 40, piecesPerBox: 12));
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'ABC',
        dateBatch: '2029.9.25',
        initialBoxes: 20,
        boxesPerBoard: 40));
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: b,
        type: StockMovementType.orderOut,
        boxes: 5,
        movementDate: DateTime(2026, 6, 4)));
    var calls = 0;
    bool? batchOnly;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 336,
                height: 600,
                child: DesktopDailyReport(
                    database: db,
                    date: DateTime(2026, 6, 4),
                    onDateChanged: (_) {},
                    onSelect: (r, v) {
                      calls++;
                      batchOnly = v;
                    })))));
    await t.pumpAndSettle();
    await t.tap(find.text('5'));
    await t.pumpAndSettle();
    print('ROW_QUANTITY_CLICK=$calls');
    expect(calls, 1);
    expect(batchOnly, true);
    await t.tap(find.text('P'));
    await t.pumpAndSettle();
    expect(calls, 2);
    expect(batchOnly, true);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await db.close();
  });
}
