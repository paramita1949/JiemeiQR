// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('collapse arrow restores original column and compact tags',
      (t) async {
    t.view.physicalSize = const Size(1920, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '19723',
        name: '195ml上海花露水',
        boxesPerBoard: 40,
        piecesPerBox: 30));
    await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'AB',
        dateBatch: '2029.1.8',
        initialBoxes: 120,
        boxesPerBoard: 40));
    for (var i = 0; i < 2; i++) {
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: 1,
          type: StockMovementType.inAdjust,
          boxes: 2,
          movementDate: DateTime(2026, 1, i + 1)));
    }
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        debugShowCheckedModeBanner: false,
        home: Scaffold(body: DesktopInventory(database: db)))));
    await t.pumpAndSettle();
    expect(find.text('失效日期'), findsOneWidget);
    expect(find.text('日期批号'), findsNothing);
    expect(find.text('2029.1.8'), findsWidgets);
    final header = find.byKey(const ValueKey('inventory-header-name'));
    final old = t.getRect(header);
    expect(
        t.getSize(find.byKey(const ValueKey('inventory-product-tags'))).height,
        lessThanOrEqualTo(28));
    final cell = t
        .widget<Container>(find.byKey(const ValueKey('inventory-cell-name-1')));
    expect(cell.decoration, isNull);
    expect(find.text('未填写'), findsNothing);
    final gesture = await t.startGesture(
        t.getCenter(find.byKey(const ValueKey('inventory-sort-name'))),
        buttons: kSecondaryMouseButton);
    await gesture.up();
    await t.pumpAndSettle();
    await t.tap(find.text('折叠此列'));
    await t.pumpAndSettle();
    expect(t.getSize(header).width, 28);
    expect(find.byKey(const ValueKey('inventory-cell-name-1')), findsNothing);
    await captureDesktopUi(t, 'inventory-column-collapsed-arrow');
    await t.tap(find.byKey(const ValueKey('inventory-expand-name')));
    await t.pumpAndSettle();
    expect(t.getRect(header), old);
    final arrow = await t.startGesture(
        t.getCenter(find.byKey(const ValueKey('inventory-sort-name'))),
        buttons: kSecondaryMouseButton);
    await arrow.up();
    await t.pumpAndSettle();
    await t.tap(find.text('折叠此列'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('inventory-reset-layout')));
    await t.pumpAndSettle();
    expect(t.getRect(header), old);
    final initialHeader =
        find.byKey(const ValueKey('inventory-header-initial'));
    await t.ensureVisible(initialHeader);
    await t.pumpAndSettle();
    final unitClick = await t.startGesture(t.getCenter(initialHeader),
        buttons: kSecondaryMouseButton);
    await unitClick.up();
    await t.pumpAndSettle();
    expect(find.text('入库数（件）'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('inventory-cell-initial-1')),
            matching: find.text('3600')),
        findsOneWidget);
    await t.tapAt(
        t.getRect(find.byKey(const ValueKey('desktop-inventory-1'))).topLeft +
            const Offset(20, 20));
    await t.pumpAndSettle();
    expect(find.text('全部展开'), findsOneWidget);
    await t.tap(find.text('全部展开'));
    await t.pumpAndSettle();
    expect(find.text('2 箱'), findsNWidgets(2));
    await t.tap(find.text('全部收起'));
    await t.pumpAndSettle();
    expect(find.text('2 箱'), findsNothing);
    await captureDesktopUi(t, 'inventory-refined-collapse-units');
    print(
        'REFINEMENT arrow28=true restoreSameRect=true tags28=true noCellGrid=true unknownDash=true inboundPieces3600=true expandAllCollapseAll=true');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await db.close();
  });
}
