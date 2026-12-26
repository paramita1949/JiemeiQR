import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart' show DateTimeRange;
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';

void main() {
  late AppDatabase db;
  late DesktopData data;
  late int product, batch;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    data = DesktopData(db);
    product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'LS-095', name: '六神花露水', piecesPerBox: 10, boxesPerBoard: 40));
    batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'FDVCZEZ',
        dateBatch: '2029.10.21',
        initialBoxes: 100,
        boxesPerBoard: 40));
  });
  tearDown(() => db.close());
  Future<int> add(String no, int boxes, bool picked,
      {OrderStatus status = OrderStatus.pending, DateTime? created}) async {
    final o = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: no,
        merchantName: '华凯日用',
        orderDate: DateTime(2026, 6, 25),
        createdAt: Value(created ?? DateTime(2026, 12, 19)),
        status: Value(status)));
    return db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: o,
        productId: product,
        batchId: batch,
        boxes: boxes,
        piecesPerBox: 10,
        boxesPerBoard: 40,
        isPicked: Value(picked)));
  }

  test(
      'picked and unpicked boards are disjoint, real item based and exclude done',
      () async {
    await add('picked-pending', 3, true);
    final unpicked = await add('unpicked', 7, false);
    await add('picked-order', 5, true, status: OrderStatus.picked);
    await add('done', 99, true, status: OrderStatus.done);
    var p = (await data.watchPickingSummary(picked: true).first).single;
    expect(p.boxes, 8);
    expect(p.pieces, 80);
    expect(p.orderIds.length, 2);
    final u = (await data.watchPickingSummary(picked: false).first).single;
    expect(u.boxes, 7);
    expect(u.pieces, 70);
    final changed = data
        .watchPickingSummary(picked: true)
        .firstWhere((rows) => rows.single.boxes == 15);
    await (db.update(db.orderItems)..where((i) => i.id.equals(unpicked)))
        .write(const OrderItemsCompanion(isPicked: Value(true)));
    p = (await changed).single;
    expect(p.pieces, 150);
    expect(await data.watchPickingSummary(picked: false).first, isEmpty);
  });
  test('source conversion uses its own batch sizes and rejects mixed sizes',
      () async {
    await (db.update(db.batches)..where((b) => b.id.equals(batch)))
        .write(const BatchesCompanion(boxesPerLayer: Value(8)));
    final other = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'FDVCZEZ',
        dateBatch: '2029.10.21',
        initialBoxes: 100,
        boxesPerBoard: 50,
        boxesPerLayer: const Value(10)));
    final first = await add('original', 57, false);
    final item = await (db.select(db.orderItems)
          ..where((i) => i.id.equals(first)))
        .getSingle();
    final otherOrder = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'second',
        merchantName: '另一商家',
        orderDate: DateTime(2026, 6, 25)));
    Future<void> addVariant(int orderId) =>
        db.into(db.orderItems).insert(OrderItemsCompanion.insert(
            orderId: orderId,
            productId: product,
            batchId: other,
            boxes: 50,
            piecesPerBox: 10,
            boxesPerBoard: 50));
    await addVariant(otherOrder);
    var row = (await data.watchPickingSummary(picked: false).first).single;
    expect(row.boxes, 107);
    expect(row.sources.map((s) => (s.boxes, s.boxesPerBoard, s.boxesPerLayer)),
        [(57, 40, 8), (50, 50, 10)]);
    await addVariant(item.orderId);
    row = (await data.watchPickingSummary(picked: false).first).single;
    expect(row.sources.map((s) => (s.boxes, s.boxesPerBoard, s.boxesPerLayer)),
        [(107, null, null), (50, 50, 10)]);
  });

  test('summary includes all matching orders, not only the current 50-row page',
      () async {
    for (var i = 0; i < 60; i++) {
      await add('ORDER-$i', 1, false);
    }
    final u = (await data.watchPickingSummary(picked: false).first).single;
    expect(u.boxes, 60);
    expect(u.pieces, 600);
    expect(u.orderIds.length, 60);
    expect((await data.watchOrders().first).length, 50);
  });
  test('summary date range uses waybill dates even when list sorts by creation',
      () async {
    await add('current', 4, false);
    await add('older', 9, false, created: DateTime(2026, 12, 18));
    final range =
        DateTimeRange(start: DateTime(2026, 6, 25), end: DateTime(2026, 6, 25));
    expect(
        (await data
                .watchPickingSummary(
                    picked: false,
                    search: '华凯',
                    createdDate: true,
                    range: range)
                .first)
            .single
            .boxes,
        13);
    expect(
        (await data
                .watchPickingSummary(
                    picked: false, createdDate: false, range: range)
                .first)
            .single
            .boxes,
        13);
    final creationOnly = DateTimeRange(
        start: DateTime(2026, 12, 19), end: DateTime(2026, 12, 19));
    expect(
        await data
            .watchPickingSummary(
                picked: false, createdDate: true, range: creationOnly)
            .first,
        isEmpty);
    expect(
        await data.watchPickingSummary(picked: true, search: 'FDVCZEZ').first,
        isEmpty);
  });
}
