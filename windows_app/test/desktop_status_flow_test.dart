import 'package:drift/native.dart';
import 'package:drift/drift.dart' hide Column, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';

void main() {
  late AppDatabase db;
  late int order, batch;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'ST01', name: '状态测试品', piecesPerBox: 12, boxesPerBoard: 40));
    batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'JM261218',
        dateBatch: '261218',
        initialBoxes: 100,
        boxesPerBoard: 40));
    order = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'STATE-01',
        merchantName: '测试门店',
        orderDate: DateTime(2026, 12, 18)));
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: order,
        productId: product,
        batchId: batch,
        boxes: 20,
        piecesPerBox: 12,
        boxesPerBoard: 40,
        isPicked: const Value(true)));
  });
  tearDown(() => db.close());
  Future<void> mount(WidgetTester t) async {
    await t.binding.setSurfaceSize(const Size(1440, 1000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOrderDetail(
                database: db, orderId: order, onFinished: (_) {}))));
    await t.pumpAndSettle();
  }

  Future<void> stop(WidgetTester t) => t.pumpWidget(const SizedBox());
  testWidgets('pending picked done and undo reflect original stock transaction',
      (t) async {
    await mount(t);
    expect(find.text('拣货完成 · 拣货 1 / 1 项'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('desktop-picking-progress')),
            matching: find.byIcon(Icons.check_rounded)),
        findsOneWidget);
    await t.tap(find.byKey(const ValueKey('desktop-confirm-picked')));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '确认拣货'));
    await t.pumpAndSettle();
    expect(
        (await db.select(db.orders).get()).single.status, OrderStatus.picked);
    expect(await StockDao(db).currentBoxesForBatch(batch), 100);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    expect(find.text('拣货已确认 · 下一步核对库存并完成出库'), findsOneWidget);
    await t.tap(find.widgetWithText(OutlinedButton, '完成'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '确认完成'));
    await t.pumpAndSettle();
    expect((await db.select(db.orders).get()).single.status, OrderStatus.done);
    expect(await StockDao(db).currentBoxesForBatch(batch), 80);
    expect(await db.select(db.stockMovements).get(), hasLength(1));
    expect(find.text('已出库'), findsWidgets);
    await t.tap(find.byKey(const ValueKey('desktop-revert-outbound')));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '撤销出库'));
    await t.pumpAndSettle();
    expect(
        (await db.select(db.orders).get()).single.status, OrderStatus.pending);
    expect(await StockDao(db).currentBoxesForBatch(batch), 100);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    expect((await db.select(db.orderItems).get()).single.isPicked, false);
    expect(find.text('出库已撤销 · 对应库存已恢复，运单回到待拣货'), findsOneWidget);
    await stop(t);
  });
  testWidgets('cancel status confirmation retains flags and physical stock',
      (t) async {
    await mount(t);
    await t.tap(find.byKey(const ValueKey('desktop-confirm-picked')));
    await t.pumpAndSettle();
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(
        (await db.select(db.orders).get()).single.status, OrderStatus.pending);
    expect(await StockDao(db).currentBoxesForBatch(batch), 100);
    expect((await db.select(db.orderItems).get()).single.isPicked, true);
    await stop(t);
  });
  testWidgets(
      'incomplete lines disable confirm-picked instead of fabricating stage',
      (t) async {
    await db
        .update(db.orderItems)
        .write(const OrderItemsCompanion(isPicked: Value(false)));
    await mount(t);
    final button = t.widget<TextButton>(
        find.byKey(const ValueKey('desktop-confirm-picked')));
    expect(button.onPressed, isNull);
    expect(find.text('待拣货 · 拣货 0 / 1 项'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('desktop-picking-progress')),
            matching: find.byIcon(Icons.check_rounded)),
        findsNothing);
    expect(find.text('待揽收'), findsNothing);
    await stop(t);
  });
}
