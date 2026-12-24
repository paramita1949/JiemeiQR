// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas_model.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

Future<(int, int)> seed(AppDatabase db, {int rows = 1}) async {
  final p = await db.into(db.products).insert(ProductsCompanion.insert(
      code: '72067',
      name: '六神花露水清爽祛痱止痒家庭装长产品名称',
      boxesPerBoard: 40,
      piecesPerBox: 24));
  final order = await db.into(db.orders).insert(OrdersCompanion.insert(
      waybillNo: 'WB-LONG-001',
      merchantName: '上海市浦东新区大型商贸有限公司仓储配送中心长商家名称',
      orderDate: DateTime(2026, 6, 1),
      status: const Value(OrderStatus.picked)));
  var first = 0;
  for (var n = 0; n < rows; n++) {
    final batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'BATCH-2026-ABC-12345678901234567890-$n',
        dateBatch: '2027.7.1',
        initialBoxes: 100,
        boxesPerBoard: 40));
    if (n == 0) first = batch;
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: order,
        productId: p,
        batchId: batch,
        boxes: 5,
        boxesPerBoard: 40,
        piecesPerBox: 12));
    for (final m in [
      (DateTime(2026, 7, 1, 8), 2),
      (DateTime(2026, 7, 1, 16), 3)
    ]) {
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: batch,
          orderId: Value(order),
          type: StockMovementType.orderOut,
          boxes: m.$2,
          movementDate: m.$1));
    }
  }
  return (first, order);
}

void main() {
  setUpAll(loadCaptureFonts);
  test('snapshot specs, same-day merge and legacy duplicate joins', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final ids = await seed(db);
    final item = await db.select(db.orderItems).getSingle();
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: ids.$2,
        productId: item.productId,
        batchId: ids.$1,
        boxes: 5,
        boxesPerBoard: 40,
        piecesPerBox: 12));
    final row =
        (await watchDesktopMonthlyReport(db, DateTime(2026, 7)).first).single;
    expect(row.total.boxes, 5);
    expect(row.total.pieces, 60);
    expect(row.sources, hasLength(1));
    expect(row.sources.single.quantity.pieces, 60);
    print('SNAPSHOT_SPEC=12;CURRENT_SPEC=24;SAME_DAY=5/60;NO_JOIN_FANOUT=true');
    await db.delete(db.orderItems).go();
    await db.delete(db.orders).go();
    final orphan =
        (await watchDesktopMonthlyReport(db, DateTime(2026, 7)).first).single;
    expect(orphan.total.boxes, 5);
    expect(orphan.total.pieces, 120);
    expect(orphan.sources.single.waybill, '订单来源已缺失');
  });
  test('month boundaries and movement types', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final ids = await seed(db);
    for (final v in [
      (DateTime(2026, 6, 30, 23, 59, 59), StockMovementType.orderOut),
      (DateTime(2026, 7, 31, 23, 59, 59), StockMovementType.orderOut),
      (DateTime(2026, 8, 1), StockMovementType.orderOut),
      (DateTime(2026, 7, 1), StockMovementType.transferOut)
    ]) {
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: ids.$1,
          orderId: Value(ids.$2),
          type: v.$2,
          boxes: 1,
          movementDate: v.$1));
    }
    final row =
        (await watchDesktopMonthlyReport(db, DateTime(2026, 7)).first).single;
    expect(row.total.boxes, 6);
    expect(row.total.pieces, 72);
    expect(row.days.keys, [1, 31]);
  });
  test(
      'same product actual/date batch merges physical records like daily report',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final ids = await seed(db);
    final original = await db.select(db.batches).getSingle();
    final duplicate = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: original.productId,
        actualBatch: original.actualBatch,
        dateBatch: original.dateBatch,
        initialBoxes: 100,
        boxesPerBoard: 40));
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: ids.$2,
        productId: original.productId,
        batchId: duplicate,
        boxes: 4,
        boxesPerBoard: 40,
        piecesPerBox: 12));
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: duplicate,
        orderId: Value(ids.$2),
        type: StockMovementType.orderOut,
        boxes: 4,
        movementDate: DateTime(2026, 7, 1, 20)));
    final rows = await watchDesktopMonthlyReport(db, DateTime(2026, 7)).first;
    expect(rows, hasLength(1));
    expect(rows.single.total.boxes, 9);
    expect(rows.single.total.pieces, 108);
    expect(rows.single.sources, hasLength(1));
    print('LOGICAL_BATCH_MERGED=true;TOTAL=9/108;SOURCE_ROWS=1');
  });
  test('add component once without resetting layout', () async {
    final workspace = await DesktopWorkspace.load(store: MemoryDesktopStore());
    addTearDown(workspace.dispose);
    final before = workspace.widgets.map((c) => c.toJson()).toList();
    workspace.beginEdit();
    expect(workspace.addAt('monthly-report'), isNotNull);
    expect(workspace.addAt('monthly-report'), isNull);
    await workspace.save();
    expect(
        workspace.widgets.map((c) => c.toJson()).take(before.length), before);
    expect(DesktopGeometry.minimum('monthly-report'), const Size(320, 360));
    print('ADD_COMPONENT=true;SAVED_LAYOUT_PRESERVED=true');
  });
  Future<(AppDatabase, int)> mount(WidgetTester t,
      {double width = 1024,
      double height = 768,
      double scale = 1,
      int rows = 1,
      DateTime? month,
      bool empty = false}) async {
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final batch = empty ? 0 : (await seed(db, rows: rows)).$1;
    addTearDown(db.close);
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: MediaQuery(
                data: MediaQueryData(
                    size: Size(width, height),
                    textScaler: TextScaler.linear(scale)),
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: DesktopMonthlyReport(
                        database: db,
                        initialMonth: month ?? DateTime(2026, 7),
                        onOpenOrder: (_) {})))))));
    await t.pumpAndSettle();
    return (db, batch);
  }

  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  }

  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets('layout $width x $height text $scale', (t) async {
          final (_, batch) =
              await mount(t, width: width, height: height, scale: scale);
          final identity = find.byKey(ValueKey('monthly-identity-$batch'));
          // Small, text-scaled cards intentionally scroll vertically. Exercise
          // the reachable row instead of tapping outside the physical viewport.
          await t.ensureVisible(identity);
          await t.pumpAndSettle();
          final before = t.getRect(identity);
          await t.tap(identity);
          await t.pumpAndSettle();
          final detail = find.byKey(ValueKey('monthly-details-$batch'));
          expect(detail, findsOneWidget);
          expect(t.getSize(detail).width, lessThanOrEqualTo(720));
          final start =
              t.getTopLeft(find.byKey(const ValueKey('monthly-day-1')));
          final next =
              t.getTopLeft(find.byKey(const ValueKey('monthly-day-2')));
          expect(start.dy, next.dy);
          expect(next.dx, greaterThan(start.dx));
          expect(t.getRect(identity).width, before.width);
          expect(t.takeException(), isNull);
          print(
              'LAYOUT=$width/$height/$scale;IDENTITY=${before.width};DETAIL<=720;OVERFLOW=false');
          if (width == 800 && height == 600 && scale == 1.5) {
            await captureDesktopUi(t, 'monthly-narrow-text150');
          }
          await unmount(t);
        });
      }
    }
  }
  for (final width in [551.0, 552.0, 553.0, 811.0, 812.0, 813.0]) {
    testWidgets('local breakpoint $width', (t) async {
      final (_, batch) = await mount(t,
          width: width, height: 600, scale: width > 700 ? 1.5 : 1);
      await t.ensureVisible(find.byKey(ValueKey('monthly-identity-$batch')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey('monthly-identity-$batch')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await unmount(t);
    });
  }
  for (final scale in [1.0, 1.25, 1.5]) {
    testWidgets('minimum saved card text $scale', (t) async {
      final (_, batch) = await mount(t, width: 352, height: 392, scale: scale);
      await t.ensureVisible(find.byKey(ValueKey('monthly-identity-$batch')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey('monthly-identity-$batch')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await unmount(t);
    });
  }
  testWidgets('product scroll stays local and daily totals move all strips',
      (t) async {
    final (_, batch) = await mount(t);
    final identity = find.byKey(ValueKey('monthly-identity-$batch'));
    final before = t.getRect(identity);
    final header = find.byKey(const ValueKey('monthly-day-1'));
    final cell = find.byKey(ValueKey('monthly-cell-$batch-1'));
    final footer = find.byKey(const ValueKey('monthly-day-total-1'));
    final hx = t.getTopLeft(header).dx,
        cx = t.getTopLeft(cell).dx,
        fx = t.getTopLeft(footer).dx;
    await t.drag(cell, const Offset(-320, 0));
    await t.pumpAndSettle();
    final delta = t.getTopLeft(header).dx - hx;
    expect(delta, 0);
    expect(t.getTopLeft(cell).dx - cx, lessThan(-100));
    expect(t.getTopLeft(footer).dx - fx, 0);
    expect(t.getTopLeft(footer).dy, lessThan(t.getTopLeft(identity).dy));
    await t.drag(find.byKey(const ValueKey('monthly-day-total-5')),
        const Offset(-320, 0));
    await t.pumpAndSettle();
    expect(t.getTopLeft(header).dx - hx, lessThan(-100));
    expect(
        t.getTopLeft(footer).dx - fx, closeTo(t.getTopLeft(header).dx - hx, 1));
    expect(t.getRect(identity), before);
    print('ROW_LOCAL=true;GLOBAL_SYNC=true;PINNED_IDENTITY=true');
    await t.tap(identity);
    await t.pumpAndSettle();
    expect(t.getTopLeft(header).dx - hx, lessThan(-100));
    await t.tap(find.byKey(const ValueKey('monthly-next')));
    await t.pumpAndSettle();
    expect(find.text('本月无出库记录'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('monthly-previous')));
    await t.pumpAndSettle();
    expect(find.byKey(ValueKey('monthly-details-$batch')), findsNothing);
    expect(t.getTopLeft(header).dx, lessThan(hx - 100));
    await unmount(t);
  });
  for (final value in [
    (2024, 2, 29),
    (2025, 2, 28),
    (2026, 4, 30),
    (2026, 12, 31)
  ]) {
    testWidgets('month length $value', (t) async {
      await mount(t, month: DateTime(value.$1, value.$2), empty: true);
      expect(find.byKey(ValueKey('monthly-day-${value.$3}')), findsOneWidget);
      expect(find.byKey(ValueKey('monthly-day-${value.$3 + 1}')), findsNothing);
      expect(find.byTooltip('0 箱 / 0 件'), findsWidgets);
      expect(find.text('本月无出库记录'), findsOneWidget);
      await unmount(t);
    });
  }
  testWidgets('live changes and long list final batch reachable', (t) async {
    final (db, batch) = await mount(t, rows: 45);
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: batch,
        type: StockMovementType.orderOut,
        boxes: 1,
        movementDate: DateTime(2026, 7, 2)));
    await t.pumpAndSettle();
    expect(find.byTooltip('226 箱 / 2724 件'), findsWidgets);
    await t.scrollUntilVisible(
        find.byKey(ValueKey('monthly-identity-${batch + 44}')), 500,
        scrollable: find
            .descendant(
                of: find.byType(ListView), matching: find.byType(Scrollable))
            .first);
    await t.pumpAndSettle();
    expect(
        find.byKey(ValueKey('monthly-identity-${batch + 44}')), findsOneWidget);
    expect(t.takeException(), isNull);
    await unmount(t);
  });
  testWidgets('month dialog cancel preserves expansion and apply changes month',
      (t) async {
    final (_, batch) = await mount(t);
    await t.tap(find.byKey(ValueKey('monthly-identity-$batch')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('monthly-month')));
    await t.pumpAndSettle();
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(find.byKey(ValueKey('monthly-details-$batch')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('monthly-month')));
    await t.pumpAndSettle();
    await t.tap(find.text('7 月'));
    await t.pumpAndSettle();
    await t.tap(find.text('8 月').last);
    await t.pumpAndSettle();
    await t.tap(find.text('应用'));
    await t.pumpAndSettle();
    expect(find.text('2026年 8月'), findsOneWidget);
    expect(find.text('本月无出库记录'), findsOneWidget);
    expect(t.takeException(), isNull);
    await unmount(t);
  });
  testWidgets(
      'continuous resize preserves selected batch and horizontal context',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final batch = (await seed(db)).$1;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    Widget app(double width, double scale) => captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: MediaQuery(
                data: MediaQueryData(
                    size: Size(width, 768),
                    textScaler: TextScaler.linear(scale)),
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: DesktopMonthlyReport(
                        database: db,
                        initialMonth: DateTime(2026, 7),
                        onOpenOrder: (_) {}))))));
    t.view.physicalSize = const Size(1366, 768);
    await t.pumpWidget(app(1366, 1));
    await t.pumpAndSettle();
    await t.drag(
        find.byKey(ValueKey('monthly-cell-$batch-1')), const Offset(-220, 0));
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('monthly-identity-$batch')));
    await t.pumpAndSettle();
    for (final value in [
      (800.0, 1.5),
      (552.0, 1.0),
      (1920.0, 1.25),
      (1024.0, 1.0)
    ]) {
      t.view.physicalSize = Size(value.$1, 768);
      await t.pumpWidget(app(value.$1, value.$2));
      await t.pumpAndSettle();
      expect(find.byKey(ValueKey('monthly-details-$batch')), findsOneWidget);
      expect(find.text('2026年 7月'), findsOneWidget);
      expect(t.takeException(), isNull);
    }
    print(
        'CONTINUOUS_RESIZE=true;MONTH_PRESERVED=true;EXPANSION_PRESERVED=true');
    await unmount(t);
  });
  testWidgets('query error is visible and retry recovers', (t) async {
    final (db, _) = await mount(t);
    await db.customStatement('DROP TABLE order_items');
    db.notifyUpdates({const TableUpdate('order_items')});
    await t.pumpAndSettle();
    expect(find.text('月报读取失败'), findsOneWidget);
    await db.customStatement(
        'CREATE TABLE order_items (order_id INTEGER, batch_id INTEGER, pieces_per_box INTEGER, boxes_per_board INTEGER)');
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    expect(find.byTooltip('5 箱 / 120 件'), findsWidgets);
    expect(find.text('月报读取失败'), findsNothing);
    expect(t.takeException(), isNull);
    print('QUERY_ERROR_VISIBLE=true;RETRY_RECOVERED=true');
    await unmount(t);
  });
}
