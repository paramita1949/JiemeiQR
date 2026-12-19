import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';

void main() {
  testWidgets(
      'related batch shows explicit scope without erasing source date range',
      (t) async {
    t.view.physicalSize = const Size(1440, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'P1', name: '测试产品', boxesPerBoard: 10, piecesPerBox: 10));
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'B1',
        dateBatch: '261219',
        initialBoxes: 100,
        boxesPerBoard: 10));
    final o = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'ORDER',
        merchantName: '测试商家',
        orderDate: DateTime(2026, 6, 25),
        createdAt: Value(DateTime(2026, 6, 25))));
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: o,
        productId: p,
        batchId: b,
        boxes: 1,
        boxesPerBoard: 10,
        piecesPerBox: 10));
    final sourceRange =
        DateTimeRange(start: DateTime(2020, 1, 1), end: DateTime(2020, 1, 2));
    final task = DesktopTaskContext()
      ..linkedBatchId = b
      ..dateRange = sourceRange;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOrderWorkbench(
                database: db,
                taskContext: task,
                onNewOrder: () {},
                onOpenOrderList: () {}))));
    for (var i = 0; i < 20; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    expect(find.byKey(const ValueKey('desktop-order-scope')), findsOneWidget);
    expect(find.byKey(ValueKey('desktop-order-$o')), findsOneWidget);
    expect(task.dateRange, same(sourceRange));
    await t.tap(find.byTooltip('取消关联筛选'));
    await t.pumpAndSettle();
    expect(task.linkedBatchId, isNull);
    expect(find.byKey(const ValueKey('desktop-order-scope')), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await db.close();
  });
}
