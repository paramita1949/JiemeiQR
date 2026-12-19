import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart' show DateTimeRange;
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';

void main() {
  late AppDatabase db;
  late DesktopData data;
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    data = DesktopData(db);
  });
  tearDown(() => db.close());
  Future<void> order(String no, DateTime created, OrderStatus status) =>
      db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: no,
          merchantName: '洁美门店',
          orderDate: DateTime(2026, 6, 1),
          createdAt: Value(created),
          status: Value(status)));
  test('overview counts creation dates and status without waybill-date leakage',
      () async {
    await order('pending', DateTime(2026, 12, 19), OrderStatus.pending);
    await order(
        'picked', DateTime(2026, 12, 19, 23, 59, 59), OrderStatus.picked);
    await order('done', DateTime(2026, 12, 19, 8), OrderStatus.done);
    await order('next', DateTime(2026, 12, 20), OrderStatus.pending);
    final range = DateTimeRange(
        start: DateTime(2026, 12, 19), end: DateTime(2026, 12, 19));
    final o =
        await data.overview(now: DateTime(2026, 12, 19, 12), range: range);
    expect(o.periodOrders, 3);
    expect(o.pendingOrders, 1);
    expect(o.pickedOrders, 1);
    expect(o.doneOrders, 1);
    final chart = await data.chart(range: range, createdDate: true);
    expect(chart.single.orders, 3);
    expect((await data.chart(range: range)).single.orders, 0);
  });
  test('long ranges preserve all days with bounded gap-free chart buckets',
      () async {
    final start = DateTime(2026, 10, 1), end = DateTime(2026, 11, 30);
    await order('first', start, OrderStatus.pending);
    await order('last', DateTime(2026, 11, 30, 23, 59), OrderStatus.done);
    final points = await data.chart(
        range: DateTimeRange(start: start, end: end), createdDate: true);
    expect(points.length, 36);
    expect(points.first.start, start);
    expect(points.last.end, DateTime(2026, 12, 1));
    expect(points.fold<int>(0, (n, p) => n + p.orders), 2);
    for (var i = 1; i < points.length; i++) {
      expect(points[i].start, points[i - 1].end);
    }
  });
  test('inventory change uses pristine physical snapshots, not available stock',
      () async {
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'LS-095', name: '六神花露水', piecesPerBox: 40, boxesPerBoard: 40));
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'FDVCZEZ',
        dateBatch: '2029.10.21',
        initialBoxes: 100,
        frozenBoxes: const Value(5),
        boxesPerBoard: 40,
        createdAt: Value(DateTime(2026, 12, 1))));
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: b,
        movementDate: DateTime(2026, 12, 19, 9),
        type: StockMovementType.orderOut,
        boxes: 3));
    final o = await data.overview(
        now: DateTime(2026, 12, 19, 12),
        range: DateTimeRange(
            start: DateTime(2026, 12, 19), end: DateTime(2026, 12, 19)));
    expect(o.inventoryPieces, 3880);
    expect(o.inventoryChange, -120);
    expect(o.frozenBoxes, 5);
  });
}
