import 'desktop_ui_capture.dart';
import 'package:qrscan_windows/features/desktop/desktop_line_table.dart';
// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets(
      'selected stock emphasizes product code batch and date above name',
      (t) async {
    t.view.physicalSize = const Size(1440, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '20148',
        name: '六神喷雾花露水180ml',
        boxesPerBoard: 40,
        piecesPerBox: 12));
    final batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'FCZAGEZ',
        dateBatch: '2029.9.25',
        initialBoxes: 100,
        boxesPerBoard: 40));
    final order = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'STOCK-IDENTITY',
        merchantName: '测试商家',
        orderDate: DateTime(2026, 8, 24)));
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: order,
        productId: product,
        batchId: batch,
        boxes: 10,
        boxesPerBoard: 40,
        piecesPerBox: 12));
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        debugShowCheckedModeBanner: false,
        home: Scaffold(
            body: DesktopOrderDetail(
                database: db, orderId: order, onFinished: (_) {})))));
    await t.pumpAndSettle();
    await t.tap(find.descendant(
        of: find.byType(DesktopLineTable), matching: find.text('20148')));
    await t.pumpAndSettle();
    await captureDesktopUi(t, 'stock-identity');
    final code = find.byKey(const ValueKey('desktop-stock-product-code'));
    print('RIGHT_PRODUCT_CODE=${code.evaluate().length}');
    expect(code, findsOneWidget);
    final name = find.byKey(const ValueKey('desktop-stock-product-name'));
    final actualBatch = find.byKey(const ValueKey('desktop-stock-batch'));
    final date = find.byKey(const ValueKey('desktop-stock-date'));
    expect(t.widget<Text>(code).data, '20148');
    expect(find.descendant(of: actualBatch, matching: find.text('FCZAGEZ')),
        findsOneWidget);
    expect(t.widget<Text>(date).data, '2029.9.25');
    expect(t.widget<Text>(code).style!.fontSize!,
        greaterThan(t.widget<Text>(name).style!.fontSize!));
    expect(find.descendant(of: actualBatch, matching: find.byType(Text)),
        findsOneWidget);
    expect(t.widget<Text>(date).style!.fontWeight, FontWeight.w600);
    expect(find.text('1200'), findsOneWidget);
    expect(find.text('90'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await db.close();
  });
}
