// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:ui' as ui;
import 'package:drift/drift.dart' hide Column, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/features/desktop/desktop_daily_report.dart';
import 'package:qrscan_windows/features/desktop/desktop_calendar.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  setUpAll(() async {
    for (final e in [
      ('Microsoft YaHei UI', 'C:/Windows/Fonts/msyh.ttc'),
      ('Consolas', 'C:/Windows/Fonts/consola.ttf'),
      (
        'MaterialIcons',
        'C:/tools/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'
      ),
    ]) {
      await (FontLoader(e.$1)
            ..addFont(File(e.$2).readAsBytes().then(ByteData.sublistView)))
          .load();
    }
  });
  testWidgets('native optimized business views, historical range and geometry',
      (t) async {
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final store = MemoryDesktopStore();
    final layoutFixture = Platform.environment['QRSCAN_LAYOUT_FIXTURE'];
    if (layoutFixture != null) {
      store.documents['workspaces'] = File(layoutFixture).readAsStringSync();
    }
    final prefs = await DesktopPreferences.load(store: store);
    final collection = await DesktopWorkspaceCollection.load(store: store);
    final range =
        DateTimeRange(start: DateTime(2026, 7, 3), end: DateTime(2026, 7, 3));
    collection.active.task.dateRange = range;
    final product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '1707253',
        name: '测试成品 · 中文品名辅助',
        piecesPerBox: 10,
        boxesPerBoard: 50));
    final batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'FG-0703-A',
        dateBatch: '2026.07.03',
        initialBoxes: 500,
        boxesPerBoard: 50,
        location: const Value('2楼 A-03'),
        createdAt: Value(DateTime(2026, 7, 1))));
    for (var i = 0; i < 6; i++) {
      final order = await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: '107253${i + 1}',
          merchantName: '测试客户 ${i + 1}',
          orderDate: DateTime(2026, 7, 3),
          createdAt: Value(DateTime(2026, 7, 3, 9 + i)),
          status: Value(OrderStatus.values[i % 3])));
      await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
          orderId: order,
          productId: product,
          batchId: batch,
          boxes: i == 0 ? 125 : 10 + i,
          piecesPerBox: 10,
          boxesPerBoard: 50,
          isPicked: Value(i % 3 != 0)));
      if (i % 3 == 2) {
        await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
            batchId: batch,
            orderId: Value(order),
            movementDate: DateTime(2026, 7, 3, 12 + i),
            type: StockMovementType.orderOut,
            boxes: 10 + i));
      }
    }
    final snapshots = await StockDao(db)
        .inventoryDetailRows(snapshotAt: DateTime(2026, 7, 3, 23, 59, 59));
    expect(snapshots.single.currentBoxes, 473);
    final multi =
        DateTimeRange(start: DateTime(2026, 7, 2), end: DateTime(2026, 7, 3));
    final reports =
        await watchDesktopDailyReport(db, multi.end, range: multi).first;
    expect(reports.single.boxes, 27);
    expect((await desktopOutboundRows(db, range)).first.productCode, '1707253');
    print(
        'HISTORICAL_LEDGER_BOXES=473;RANGE_REPORT_BOXES=27;CALENDAR_CODE=1707253');
    final key = GlobalKey();
    await t.pumpWidget(RepaintBoundary(
        key: key,
        child: MaterialApp(
            theme: prefs.theme,
            debugShowCheckedModeBanner: false,
            home: DesktopShell(
                database: db,
                preferences: prefs,
                workspaces: collection,
                onPrepareImport: () async {},
                onImportCompleted: ({bool seedIfEmpty = false}) async {}))));
    Future<void> settle() async {
      for (var i = 0; i < 3; i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 60)));
        await t.pumpAndSettle();
      }
    }

    Future<void> shot(String name) async {
      expect(t.takeException(), isNull);
      await t.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final dir = Directory(Platform.environment['QRSCAN_CAPTURE_DIR'] ??
            'D:/img/QRSCAN-archive/desktop-ui-20261219/screenshots');
        await dir.create(recursive: true);
        await File('${dir.path}/$name.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      print('NATIVE_SCREENSHOT=$name');
    }

    await settle();
    await shot('overview');
    collection.active.task.dateRange = multi;
    collection.notifyListeners();
    await settle();
    expect(find.text('出库汇总'), findsOneWidget);
    expect(find.text('2026-07-02 至 2026-07-03'), findsWidgets);
    await shot('overview-range');
    collection.active.task.dateRange = range;
    collection.notifyListeners();
    await settle();
    final before =
        t.getRect(find.byKey(const ValueKey('canvas-card-order-workbench')));
    collection.active.layout.beginEdit();
    await settle();
    expect(t.getRect(find.byKey(const ValueKey('canvas-card-order-workbench'))),
        before);
    await shot('overview-edit');
    collection.active.layout.cancel();
    await settle();
    await t.tap(find.byKey(const ValueKey('desktop-overview-value-inventory')));
    await settle();
    await t.tap(find.byKey(const ValueKey('desktop-inventory-1')));
    await settle();
    await shot('finished-inventory-detail');
    expect(collection.active.task.inventoryRange, range);
    expect(find.textContaining('历史占用与冻结未记录'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('desktop-nav-calendar')));
    await settle();
    await shot('outbound-calendar');
    await t.tap(find.byKey(const ValueKey('desktop-nav-orders')));
    await settle();
    await t.tap(find.byKey(const ValueKey('desktop-right-tab-unpicked-view')));
    await settle();
    await shot('picking-remainder-boards');
    t.view.physicalSize = const Size(1024, 900);
    await settle();
    await shot('picking-compact');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    collection.dispose();
    prefs.dispose();
    await db.close();
  });
}
