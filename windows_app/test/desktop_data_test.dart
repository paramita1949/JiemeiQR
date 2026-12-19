import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';

void main() {
  late AppDatabase database;
  late DesktopData data;
  final now = DateTime(2026, 12, 18, 12);
  setUp(() {
    database = AppDatabase.forTesting(NativeDatabase.memory());
    data = DesktopData(database);
  });
  tearDown(() async {
    await database.close();
  });

  Future<int> order(String number, DateTime date, OrderStatus status) =>
      database.into(database.orders).insert(OrdersCompanion.insert(
          waybillNo: number,
          merchantName: '测试商家',
          orderDate: date,
          status: Value(status)));

  test('empty SQL charts zero-fill local days and year-crossing months',
      () async {
    final points = await data.chart(now: DateTime(2027, 1, 2), count: 3);
    expect(points.map((x) => x.label), ['12/31', '1/1', '1/2']);
    expect(
        points.every((x) => x.orders == 0 && x.inbound == 0 && x.outbound == 0),
        isTrue);
    final months =
        await data.chart(now: DateTime(2027, 1, 2), count: 3, monthly: true);
    expect(months.map((x) => x.label), ['2026-11', '2026-12', '2027-01']);
    await expectLater(data.chart(count: 0), throwsRangeError);
  });
  test(
      'overview statuses and native charts use current SQL schema, not financial data',
      () async {
    final product = await database.into(database.products).insert(
        ProductsCompanion.insert(
            code: 'P1', name: '测试品种', boxesPerBoard: 10, piecesPerBox: 20));
    final batch = await database.into(database.batches).insert(
        BatchesCompanion.insert(
            productId: product,
            actualBatch: 'B1',
            dateBatch: '261218',
            initialBoxes: 100,
            frozenBoxes: const Value(7),
            boxesPerBoard: 10,
            createdAt: Value(DateTime(2026, 12, 1))));
    final pending =
        await order('PENDING', DateTime(2026, 12, 18), OrderStatus.pending);
    await order('PICKED', DateTime(2026, 12, 18), OrderStatus.picked);
    await order('DONE', DateTime(2026, 12, 18), OrderStatus.done);
    await order('NEXT', DateTime(2026, 12, 19), OrderStatus.done);
    // Multiple order lines must not multiply counts in chart joins.
    for (var i = 0; i < 2; i++) {
      await database.into(database.orderItems).insert(
          OrderItemsCompanion.insert(
              orderId: pending,
              productId: product,
              batchId: batch,
              boxes: 2,
              boxesPerBoard: 10,
              piecesPerBox: 20));
    }
    Future<void> movement(
        StockMovementType type, int boxes, DateTime date) async {
      await database.into(database.stockMovements).insert(
          StockMovementsCompanion.insert(
              batchId: batch, movementDate: date, type: type, boxes: boxes));
    }

    await movement(StockMovementType.initial, 10, DateTime(2026, 12, 18));
    await movement(StockMovementType.inAdjust, 5, DateTime(2026, 12, 18, 8));
    await movement(StockMovementType.orderOut, 2, DateTime(2026, 12, 18, 9));
    await movement(
        StockMovementType.transferOut, 1, DateTime(2026, 12, 18, 10));
    await movement(StockMovementType.lossOut, 1, DateTime(2026, 12, 18, 11));
    await movement(StockMovementType.inAdjust, 99, DateTime(2026, 12, 19));
    final overview = await data.overview(now: now);
    expect(overview.todayOrders, 3);
    expect(overview.unfinishedOrders, 2);
    expect(overview.inventoryPieces, 111 * 20);
    expect(overview.frozenBoxes, 7);
    final chart = await data.chart(now: now);
    expect(chart.last.orders, 3);
    expect(chart.last.inbound, 15);
    expect(chart.last.outbound, 4);
    expect(chart.take(6).every((x) => x.orders == 0), isTrue);
    final months = await data.chart(now: now, monthly: true, count: 2);
    expect(months.first.orders, 0);
    expect(months.last.orders, 4);
    expect(months.last.inbound, 114);
    expect(months.last.outbound, 4);
    final list = await data.watchOrders(search: 'PENDING').first;
    expect(list.single.id, pending);
    expect(list.single.lines, 2);
    expect(list.single.boxes, 4);
    expect(list.single.status, OrderStatus.pending);
  });
  test('literal substring search, pagination, status filter and watched edits',
      () async {
    final id = await order('literal_%', now, OrderStatus.pending);
    await order('ordinary', now, OrderStatus.done);
    final stream = data.watchOrders(search: '_%', status: OrderStatus.pending);
    expect((await stream.first).single.id, id);
    final changed = stream.firstWhere((rows) => rows.isEmpty);
    await (database.update(database.orders)..where((x) => x.id.equals(id)))
        .write(const OrdersCompanion(status: Value(OrderStatus.done)));
    expect(await changed, isEmpty);
    final page = await data.watchOrders(offset: 1, limit: 1).first;
    expect(page.length, 1);
  });
}
