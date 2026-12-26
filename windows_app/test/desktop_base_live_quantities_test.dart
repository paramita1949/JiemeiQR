import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_base_editor.dart';
import 'package:qrscan_windows/features/desktop/desktop_base.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_capture.dart';

Finder key(String name) => find.byKey(ValueKey(name));

void main() {
  setUpAll(loadCaptureFonts);
  for (final (width, scale) in [
    (800.0, 1.5),
    (1024.0, 1.25),
    (1366.0, 1.5),
    (1440.0, 1.0),
    (1920.0, 1.0)
  ]) {
    testWidgets('base quantities fit $width / $scale', (t) async {
      await t.binding.setSurfaceSize(Size(width, 768));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = ProductDao(db);
      final p = await dao.createProduct(
          code: '72067', name: '六神花露水', boxesPerBoard: 40, piecesPerBox: 30);
      final b = await dao.createBatch(
          productId: p,
          actualBatch: 'FCKBPEZ',
          dateBatch: '2029.9.10',
          initialBoxes: 205);
      final task = DesktopTaskContext()..baseBatchId = b;
      await t.pumpWidget(captureUi(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: desktopCaptureTheme,
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!),
          home: Scaffold(
              body: DesktopBaseWorkspace(
                  database: db,
                  task: task,
                  onOpenInventory: (_) {},
                  onOpenOrders: (_) {})))));
      await t.pumpAndSettle();
      final editor = key('desktop-base-editor');
      final initial = key('base-initial-quantity');
      final physical = key('base-current-quantity');
      final extent = t.getRect(editor);
      for (final f in [initial, physical]) {
        expect(t.getRect(f).left, greaterThan(extent.left));
        expect(t.getRect(f).right, lessThan(extent.right));
      }
      if (t.getTopLeft(physical).dy == t.getTopLeft(initial).dy) {
        expect(
            t.getTopLeft(physical).dx, greaterThan(t.getTopRight(initial).dx));
      } else {
        expect(t.getTopLeft(physical).dy,
            greaterThan(t.getBottomLeft(initial).dy));
      }
      // ignore: avoid_print
      print(
          'width=$width scale=$scale panel=${extent.width} initial=${t.getSize(initial)} current=${t.getSize(physical)}');
      expect(t.takeException(), isNull);
      if (width == 1440) await captureDesktopUi(t, 'base-inbound-and-physical');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    });
  }

  testWidgets('sold-out batch allows layer edit; fixed receipt and live stock',
      (t) async {
    await t.binding.setSurfaceSize(const Size(1000, 768));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = ProductDao(db);
    final p = await dao.createProduct(
        code: '72067', name: '六神花露水', boxesPerBoard: 40, piecesPerBox: 30);
    final b = await dao.createBatch(
        productId: p,
        actualBatch: 'FCKBPEZ',
        dateBatch: '2029.9.10',
        initialBoxes: 205);
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: b,
        movementDate: DateTime(2026, 6, 4),
        type: StockMovementType.orderOut,
        boxes: 205));
    var saves = 0;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopBaseEditor(
                database: db,
                task: DesktopTaskContext(),
                entry: await dao.getBaseInfoEntry(b),
                onSaved: (_, __) => saves++,
                onCancel: () {}))));
    await t.pumpAndSettle();
    await t.ensureVisible(key('base-boxesPerLayer'));
    await t.enterText(key('base-boxesPerLayer'), '8');
    await t.tap(key('base-save'));
    await t.pumpAndSettle();
    final saved = (await db.select(db.batches).get()).single;
    // ignore: avoid_print
    print(
        'saves=$saves layer=${saved.boxesPerLayer} initial=${saved.initialBoxes} oldFooter=${find.textContaining('数量须为整箱').evaluate().isNotEmpty}');
    expect(saves, 1);
    expect(saved.boxesPerLayer, 8);
    expect(saved.initialBoxes, 205);
    expect(await StockDao(db).currentBoxesForBatch(b), 0);
    expect(
        find.descendant(
            of: key('base-initial-quantity'), matching: find.text('205')),
        findsOneWidget);
    expect(
        find.descendant(
            of: key('base-current-quantity'), matching: find.text('0')),
        findsOneWidget);
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: b,
        movementDate: DateTime(2026, 6, 5),
        type: StockMovementType.inAdjust,
        boxes: 2));
    await t.pumpAndSettle();
    expect(
        find.descendant(
            of: key('base-initial-quantity'), matching: find.text('205')),
        findsOneWidget);
    expect(
        find.descendant(
            of: key('base-current-quantity'), matching: find.text('60')),
        findsOneWidget);
    await t.enterText(key('base-boxesPerLayer'), '41');
    await t.tap(key('base-save'));
    await t.pumpAndSettle();
    final layer = t.widget<TextField>(key('base-boxesPerLayer'));
    expect(layer.decoration!.enabledBorder?.borderSide.color,
        Theme.of(t.element(key('base-boxesPerLayer'))).colorScheme.error);
    expect(
        t
            .widget<TextField>(key('base-boxesPerBoard'))
            .decoration!
            .enabledBorder,
        isNull);
    expect(find.textContaining('每层箱数须'), findsNothing);
    expect(saves, 1);
    await t.enterText(key('base-boxesPerLayer'), '8');
    await t.pumpAndSettle();
    expect(
        t
            .widget<TextField>(key('base-boxesPerLayer'))
            .decoration!
            .enabledBorder,
        isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
}
