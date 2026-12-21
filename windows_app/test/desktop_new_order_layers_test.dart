import 'desktop_ui_capture.dart';
// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_new_order.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets(
      'one page merchant dropdown continue same order and next resets safely',
      (t) async {
    t.view.physicalSize = const Size(1440, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'P001', name: '产品一', boxesPerBoard: 40, piecesPerBox: 12));
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'B001',
        dateBatch: '2029.9.25',
        initialBoxes: 100,
        boxesPerBoard: 40));
    await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'HISTORY',
        merchantName: '历史商家',
        orderDate: DateTime(2026, 1, 1)));
    final task = DesktopTaskContext();
    var navigations = 0;
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        debugShowCheckedModeBanner: false,
        home: Scaffold(
            body: DesktopNewOrderWorkspace(
                database: db, task: task, onCreated: (_) => navigations++)))));
    await t.pumpAndSettle();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      await db.close();
    });
    await captureDesktopUi(t, 'new-order-layers');
    final merchant = find.byKey(const ValueKey('new-order-merchant'));
    print(
        'MERCHANT_DROPDOWNS=${find.byType(DropdownMenu<String>).evaluate().length}');
    expect(find.byType(DropdownMenu<String>), findsOneWidget);
    expect(find.text('填写订单'), findsNothing);
    expect(find.text('产品明细'), findsOneWidget);
    final menu = t.widget<DropdownMenu<String>>(merchant);
    expect(menu.dropdownMenuEntries.any((e) => e.value == '历史商家'), true);
    await t.enterText(
        find.byKey(const ValueKey('new-order-number')), 'NEW-001');
    await t.enterText(
        find.descendant(of: merchant, matching: find.byType(TextField)),
        '历史商家');
    await t.tap(find.byKey(const ValueKey('new-order-batch')));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('P001 · B001').last);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('new-order-pieces')), '120');
    final keep = find.byKey(const ValueKey('new-order-continue'));
    await t.ensureVisible(keep);
    await t.tap(keep);
    await t.pumpAndSettle();
    await captureDesktopUi(t, 'new-order-continue');
    final orders = await db.select(db.orders).get();
    expect(orders.length, 2);
    expect(orders.last.waybillNo, 'NEW-001');
    expect((await db.select(db.orderItems).get()).single.boxes, 10);
    expect(navigations, 0);
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('new-order-number')))
            .controller!
            .text,
        'NEW-001');
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('new-order-pieces')))
            .controller!
            .text,
        '');
    await t.tap(find.byKey(const ValueKey('new-order-batch')));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('P001 · B001').last);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('new-order-pieces')), '12000');
    await t.ensureVisible(keep);
    await t.tap(keep);
    await t.pumpAndSettle();
    expect((await db.select(db.orderItems).get()).single.boxes, 10);
    expect(find.textContaining('库存不足'), findsWidgets);
    await t.enterText(find.byKey(const ValueKey('new-order-pieces')), '60');
    final next = find.byKey(const ValueKey('new-order-save'));
    await t.ensureVisible(next);
    await t.tap(next);
    await t.pumpAndSettle();
    expect((await db.select(db.orderItems).get()).single.boxes, 15);
    expect((await db.select(db.orderItems).get()).single.batchId, b);
    expect((await db.select(db.orders).get()).length, 2);
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('new-order-number')))
            .controller!
            .text,
        '');
    expect(task.drafts, isEmpty);
    expect(navigations, 0);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
}
