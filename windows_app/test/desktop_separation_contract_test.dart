// ignore_for_file: avoid_print
import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() async => db.close());
  Future<void> seed() async {
    for (final r in [
      (
        'P-OLDER',
        OrderStatus.pending,
        DateTime(2026, 6, 24, 10),
        DateTime(2026, 6, 30),
        false
      ),
      (
        'DONE-NEW',
        OrderStatus.done,
        DateTime(2026, 6, 27, 10),
        DateTime(2026, 7, 1),
        true
      ),
      (
        'P-NEWER',
        OrderStatus.picked,
        DateTime(2026, 6, 25, 10),
        DateTime(2026, 6, 18),
        false
      ),
    ]) {
      await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: r.$1,
          merchantName: r.$1,
          orderDate: r.$4,
          createdAt: Value(r.$3),
          status: Value(r.$2),
          isUrgent: Value(r.$5)));
    }
  }

  test(
      'unfinished first, newest creation within each group, not urgency or waybill date',
      () async {
    await seed();
    final rows = await DesktopData(db).watchOrders().first;
    print('ORDER=${rows.map((o) => o.waybill).join(',')}');
    expect(rows.map((o) => o.waybill), ['P-NEWER', 'P-OLDER', 'DONE-NEW']);
  });
  testWidgets(
      'compact query strip and list-local sort precede actual order rows',
      (t) async {
    t.view.physicalSize = const Size(1440, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await seed();
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOrderWorkbench(
                database: db, onNewOrder: () {}, onOpenOrderList: () {}))));
    for (var i = 0; i < 20; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    expect(find.byKey(const ValueKey('desktop-order-query-strip')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-list-sort')), findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-order-status-segments')),
        findsOneWidget);
    final sort = t.getRect(find.byKey(const ValueKey('desktop-list-sort')));
    final row = t.getRect(find.byKey(const ValueKey('desktop-order-3')));
    print(
        'QUERY_HEIGHT=${t.getSize(find.byKey(const ValueKey('desktop-order-query-strip'))).height};SORT_TOP=${sort.top};ROW_TOP=${row.top}');
    expect(sort.bottom, lessThanOrEqualTo(row.top));
    expect(sort.right, lessThanOrEqualTo(row.right + 2));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
}
