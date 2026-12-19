import 'package:drift/drift.dart';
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
  tearDown(() async => db.close());
  Future<int> add(String id, DateTime created, OrderStatus status,
          {DateTime? orderDate, DateTime? updated}) =>
      db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: id,
          merchantName: '华凯日用',
          orderDate: orderDate ?? created,
          createdAt: Value(created),
          updatedAt: Value(updated),
          status: Value(status)));
  test(
      'explicit newest and oldest override completion priority only when selected',
      () async {
    await add('pending', DateTime(2026, 6, 25), OrderStatus.pending);
    await add('done', DateTime(2026, 6, 26), OrderStatus.done);
    expect(
        (await data.watchOrders(sort: DesktopOrderSort.newest).first)
            .map((o) => o.waybill),
        ['done', 'pending']);
    expect(
        (await data.watchOrders(sort: DesktopOrderSort.oldest).first)
            .map((o) => o.waybill),
        ['pending', 'done']);
  });
  test('default ties use deterministic descending local ID', () async {
    await add('first', DateTime(2026, 6, 25), OrderStatus.pending);
    await add('second', DateTime(2026, 6, 25), OrderStatus.picked);
    expect((await data.watchOrders().first).map((o) => o.waybill),
        ['second', 'first']);
  });
  test('creation and waybill date are independent civil-day queries', () async {
    await add(
        'different-dates', DateTime(2026, 6, 25, 23, 59), OrderStatus.pending,
        orderDate: DateTime(2026, 6, 18));
    await add('next-day', DateTime(2026, 6, 26), OrderStatus.pending);
    final range =
        DateTimeRange(start: DateTime(2026, 6, 25), end: DateTime(2026, 6, 25));
    expect(
        (await data.watchOrders(range: range, createdDate: true).first)
            .single
            .waybill,
        'different-dates');
    expect(await data.watchOrders(range: range, createdDate: false).first,
        isEmpty);
  });
  test('modified sort falls back to creation for never edited orders',
      () async {
    await add('edited', DateTime(2026, 6, 20), OrderStatus.pending,
        updated: DateTime(2026, 6, 27));
    await add('new', DateTime(2026, 6, 26), OrderStatus.pending);
    expect(
        (await data.watchOrders(sort: DesktopOrderSort.modified).first)
            .map((o) => o.waybill),
        ['edited', 'new']);
  });
  test('completion grouping occurs before pagination', () async {
    await add('done-newest', DateTime(2026, 6, 30), OrderStatus.done);
    await add('pending-older', DateTime(2026, 6, 20), OrderStatus.pending);
    await add('picked-newer', DateTime(2026, 6, 25), OrderStatus.picked);
    expect((await data.watchOrders(limit: 1).first).single.waybill,
        'picked-newer');
    expect((await data.watchOrders(limit: 1, offset: 1).first).single.waybill,
        'pending-older');
    expect((await data.watchOrders(limit: 1, offset: 2).first).single.waybill,
        'done-newest');
  });
  test('empty orders never masquerade as fully picked', () async {
    await add('empty', DateTime(2026, 6, 25), OrderStatus.pending);
    expect(await data.watchOrders(rule: DesktopOrderRule.ready).first, isEmpty);
    expect(
        await data.watchOrders(rule: DesktopOrderRule.partial).first, isEmpty);
    expect(
        (await data.watchOrders(rule: DesktopOrderRule.empty).first)
            .single
            .waybill,
        'empty');
  });
  test(
      'real picked flags drive partial and ready rules plus product and batch query',
      () async {
    final id = await add('picking', DateTime(2026, 6, 25), OrderStatus.pending);
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'LS-095', name: '六神花露水', boxesPerBoard: 40, piecesPerBox: 40));
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'FDVCZEZ',
        dateBatch: '2029.10.21',
        initialBoxes: 100,
        boxesPerBoard: 40));
    final item = await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: id,
        productId: p,
        batchId: b,
        boxes: 1,
        boxesPerBoard: 40,
        piecesPerBox: 40));
    expect(
        (await data.watchOrders(rule: DesktopOrderRule.partial).first)
            .single
            .id,
        id);
    await (db.update(db.orderItems)..where((r) => r.id.equals(item)))
        .write(const OrderItemsCompanion(isPicked: Value(true)));
    expect(
        await data.watchOrders(rule: DesktopOrderRule.partial).first, isEmpty);
    expect(
        (await data.watchOrders(rule: DesktopOrderRule.ready).first).single.id,
        id);
    expect((await data.watchOrders(search: 'LS-095').first).single.id, id);
    expect((await data.watchOrders(search: 'FDVCZEZ').first).single.id, id);
  });
}
