// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_components.dart';
import 'package:qrscan_windows/features/desktop/desktop_line_table.dart';
import 'package:qrscan_windows/features/desktop/desktop_scanner_manager.dart';
import 'desktop_order_labels_test.dart' as labels;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets(
      'four lines create four green nodes, including nonsequential picks',
      (t) async {
    final original = labels.fixture(4), line = original.lines.single;
    final detail = OrderDetail(order: original.order, lines: [
      for (var i = 0; i < 4; i++)
        OrderDetailLine(
            item: line.item.copyWith(id: i + 1, isPicked: i == 0 || i == 2),
            product: line.product,
            batch: line.batch,
            availableAfterReserveBoxes: 0)
    ]);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: DesktopPickingProgress(detail: detail))));
    expect(find.byType(LinearProgressIndicator), findsNothing);
    for (var i = 1; i <= 4; i++) {
      final node = find.byKey(ValueKey('desktop-picking-node-$i'));
      expect(node, findsOneWidget);
      expect(
          find.descendant(of: node, matching: find.byIcon(Icons.check_rounded)),
          i == 1 || i == 3 ? findsOneWidget : findsNothing);
      final decoration = t.widget<Container>(node).decoration as BoxDecoration;
      if (i == 1 || i == 3) expect(decoration.color, const Color(0xFF15803D));
    }
    expect(find.text('拣货中 · 拣货 2 / 4 项'), findsOneWidget);
    print('PICKING_NODES=4; COMPLETED=1,3; GREEN_NOT_BLUE=true');
  });
  testWidgets(
      'scanner compact menu selects once, clear and manage in same menu',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await OrderDao(db).addScannerGunOption('1号枪');
    await OrderDao(db).addScannerGunOption('2号枪');
    var selected = '';
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatefulBuilder(
                builder: (c, set) => DesktopScannerDropdown(
                    database: db,
                    selected: selected,
                    onChanged: (v) => set(() => selected = v))))));
    await t.pumpAndSettle();
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(find.byIcon(Icons.settings_outlined), findsNothing);
    await t.tap(find.byKey(const ValueKey('desktop-scanner-menu')));
    await t.pumpAndSettle();
    await t.tap(find.text('2号枪'));
    await t.pumpAndSettle();
    expect(selected, '2号枪');
    await t.tap(find.byKey(const ValueKey('desktop-scanner-menu')));
    await t.pumpAndSettle();
    expect(find.byTooltip('管理扫码枪'), findsOneWidget);
    await t.tap(find.byTooltip('清除选择'));
    await t.pumpAndSettle();
    expect(selected, '');
    print('SCANNER_MENU_SELECT=true; CLEAR=true; NO_FORM_OR_GEAR=true');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  for (final width in [800.0, 1024.0, 1366.0, 1920.0]) {
    testWidgets('row opens matching batch detail at width $width', (t) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final product = await db.into(db.products).insert(
          ProductsCompanion.insert(
              code: '20858',
              name: '六神喷雾驱蚊花露水180ml',
              boxesPerBoard: 40,
              piecesPerBox: 30));
      final order = await OrderDao(db).createOrder(
          waybillNo: '1718623',
          merchantName: '岚诺化妆',
          orderDate: DateTime(2026, 8, 21));
      for (final batchName in ['FBBZZEZ', 'FCZAGEZ']) {
        final batch = await db.into(db.batches).insert(BatchesCompanion.insert(
            productId: product,
            actualBatch: batchName,
            dateBatch: '2029.2.1',
            initialBoxes: 100,
            boxesPerBoard: 40));
        await OrderDao(db).addOrderItem(
            orderId: order,
            productId: product,
            batchId: batch,
            boxes: 1,
            boxesPerBoard: 40,
            piecesPerBox: 30);
      }
      t.view.physicalSize = Size(width, 768);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          home: Scaffold(
              body: DesktopOrderDetail(
                  database: db, orderId: order, onFinished: (_) {})))));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('desktop-stock-product-code')),
          findsOneWidget);
      final cell = find
          .descendant(
              of: find.byType(DesktopLineTable), matching: find.text('20858'))
          .first;
      await t.tap(cell);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('desktop-stock-product-code')),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('desktop-stock-batch')),
              matching: find.text('FBBZZEZ')),
          findsOneWidget);
      if (width >= 1366) {
        final panel =
            t.getRect(find.byKey(const ValueKey('desktop-stock-panel')));
        expect(panel.width, lessThanOrEqualTo(400));
        final second = find
            .descendant(
                of: find.byType(DesktopLineTable), matching: find.text('20858'))
            .last;
        await t.tap(second);
        await t.pumpAndSettle();
        expect(
            find.descendant(
                of: find.byKey(const ValueKey('desktop-stock-batch')),
                matching: find.text('FCZAGEZ')),
            findsOneWidget);
      }
      expect(t.takeException(), isNull);
      await captureDesktopUi(t, 'order-linked-detail-${width.toInt()}');
      print(
          'WIDTH=$width; ROW_OPENS_DETAIL=true; PANEL_BOUNDED=true; NO_EMPTY_SIDEBAR=true');
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });
  }
  testWidgets('calendar detail leaves stock closed until manually selected',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '20858', name: '商品', boxesPerBoard: 40, piecesPerBox: 30));
    final order = await OrderDao(db).createOrder(
        waybillNo: '1718623',
        merchantName: '商家',
        orderDate: DateTime(2026, 8, 21));
    final batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'FBBZZEZ',
        dateBatch: '2029.2.1',
        initialBoxes: 100,
        boxesPerBoard: 40));
    await OrderDao(db).addOrderItem(
        orderId: order,
        productId: product,
        batchId: batch,
        boxes: 1,
        boxesPerBoard: 40,
        piecesPerBox: 30);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOrderDetail(
                database: db,
                orderId: order,
                autoSelectFirstBatch: false,
                onFinished: (_) {}))));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('desktop-stock-panel')), findsNothing);
    final cell = find
        .descendant(
            of: find.byType(DesktopLineTable), matching: find.text('20858'))
        .first;
    await t.tap(cell);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('desktop-stock-panel')), findsOneWidget);
    await t.tap(find.byTooltip('收起详情'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('desktop-stock-panel')), findsNothing);
    expect(t.takeException(), isNull);
    print(
        'CALENDAR_STOCK=closed_by_default; manual_open=true; manual_close=true');
  });
}
