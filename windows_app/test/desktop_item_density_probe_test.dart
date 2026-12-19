import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_item_editor.dart';

void main() {
  testWidgets('item editing uses bounded form plus contextual components',
      (t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'P', name: '测试产品', piecesPerBox: 12, boxesPerBoard: 40));
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'BATCH01',
        dateBatch: '261218',
        initialBoxes: 100,
        boxesPerBoard: 40));
    final o = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'DENSITY',
        merchantName: '商家',
        orderDate: DateTime(2026, 12, 18)));
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: o,
        productId: p,
        batchId: b,
        boxes: 2,
        boxesPerBoard: 40,
        piecesPerBox: 12));
    final detail = await OrderDao(db).orderDetail(o);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopItemEditor(
                database: db,
                detail: detail,
                line: detail.lines.single,
                onSaved: () {},
                onCancel: () {}))));
    await t.pumpAndSettle();
    final width =
        t.getSize(find.byKey(const ValueKey('desktop-item-pieces'))).width;
    final stock = find
        .byKey(const ValueKey('desktop-item-stock-component'))
        .evaluate()
        .isNotEmpty;
    final summary = find
        .byKey(const ValueKey('desktop-item-order-component'))
        .evaluate()
        .isNotEmpty;
    final compare = find
        .byKey(const ValueKey('desktop-item-change-component'))
        .evaluate()
        .isNotEmpty;
    // ignore: avoid_print
    print(
        'DENSITY_PROBE inputWidth=$width stock=$stock orderSummary=$summary change=$compare');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await db.close();
    expect(width, lessThanOrEqualTo(480));
    expect(stock, true);
    expect(summary, true);
    expect(compare, true);
  });
}
