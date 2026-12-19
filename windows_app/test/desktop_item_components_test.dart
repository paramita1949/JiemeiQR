import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_item_editor.dart';
import 'package:qrscan_windows/features/desktop/desktop_item_components.dart';
import 'package:qrscan_windows/features/desktop/desktop_operation_components.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';

void main() {
  late AppDatabase db;
  late int product, batch, order;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'LS01', name: '六神测试产品', piecesPerBox: 12, boxesPerBoard: 40));
    batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'BATCH01',
        dateBatch: '261218',
        initialBoxes: 100,
        boxesPerBoard: 40,
        frozenBoxes: const Value(5)));
    order = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'DENSITY01',
        merchantName: '商家',
        orderDate: DateTime(2026, 12, 18)));
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: order,
        productId: product,
        batchId: batch,
        boxes: 10,
        boxesPerBoard: 40,
        piecesPerBox: 12));
  });
  tearDown(() async => db.close());
  for (final size in [
    const Size(600, 900),
    const Size(1024, 900),
    const Size(1280, 900),
    const Size(1920, 1080)
  ]) {
    testWidgets('components width-aware form $size', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final detail = await OrderDao(db).orderDetail(order);
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: DesktopItemEditor(
                  database: db,
                  detail: detail,
                  line: detail.lines.single,
                  onSaved: () {},
                  onCancel: () {}))));
      await t.pumpAndSettle();
      expect(t.getSize(find.byKey(const ValueKey('desktop-item-pieces'))).width,
          lessThanOrEqualTo(480));
      expect(find.byType(DesktopItemStockComponent), findsOneWidget);
      expect(find.byType(DesktopItemOrderComponent), findsOneWidget);
      expect(find.byType(DesktopItemChangeComponent), findsOneWidget);
      final horizontal = t
          .stateList<ScrollableState>(find.byType(Scrollable))
          .where((s) =>
              s.position.axis == Axis.horizontal &&
              s.position.maxScrollExtent > 0)
          .toList();
      expect(horizontal, isEmpty);
      expect(t.takeException(), null);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    });
  }
  testWidgets(
      'real stock reservations and draft totals change without data writes',
      (t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final detail = await OrderDao(db).orderDetail(order);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopItemEditor(
                database: db,
                detail: detail,
                line: detail.lines.single,
                onSaved: () {},
                onCancel: () {}))));
    await t.pumpAndSettle();
    final stock = t.widget<DesktopItemStockComponent>(
        find.byType(DesktopItemStockComponent));
    expect(stock.row.reservedBoxes, 10);
    expect(stock.row.currentBoxes, 100);
    expect(stock.row.availableBoxes, 85);
    await t.enterText(find.byKey(const ValueKey('desktop-item-pieces')), '240');
    await t.pump();
    expect(find.text('差额 +10 箱 · 240 件'), findsOneWidget);
    expect(find.textContaining('预估保存后可用 75 箱'), findsOneWidget);
    expect(
        t
            .widget<DesktopItemOrderComponent>(
                find.byType(DesktopItemOrderComponent))
            .pieces,
        '240');
    expect((await db.select(db.orderItems).get()).single.boxes, 10);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    await t.enterText(find.byKey(const ValueKey('desktop-item-pieces')), '13');
    await t.pump();
    expect(find.text('待填写'), findsOneWidget);
    expect(t.takeException(), null);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
  testWidgets('operational components actual data counts and inventory ranking',
      (t) async {
    expect(desktopWidgetTitles['order-status'], '运单状态分布');
    expect(desktopWidgetTitles['stock-ranking'], '产品库存排名');
    var opened = 0;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Column(children: [
      DesktopOperationalComponent(
          database: db,
          type: 'order-status',
          onOpenOrders: () => opened++,
          onOpenInventory: () {}),
      DesktopOperationalComponent(
          database: db,
          type: 'stock-ranking',
          onOpenOrders: () {},
          onOpenInventory: () => opened++),
    ]))));
    await t.pumpAndSettle();
    expect(find.text('1 单'), findsOneWidget);
    expect(find.text('1200 件'), findsOneWidget);
    expect(find.text('0 单'), findsNWidgets(2));
    await t.tap(find.text('打开关联工作区').first);
    await t.tap(find.text('打开关联工作区').last);
    expect(opened, 2);
    expect(t.takeException(), null);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
}
