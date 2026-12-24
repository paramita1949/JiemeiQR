// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:typed_data';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printing/printing.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'package:qrscan_windows/features/desktop/desktop_scanner_manager.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas_model.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'desktop_order_labels_test.dart' as labels;
import 'desktop_monthly_report_test.dart' as monthly;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  test('monthly report height can exceed former 2000 cap', () {
    expect(
        DesktopGeometry.clamp(
                const Rect.fromLTWH(24, 24, 800, 4200), 'monthly-report')
            .height,
        4200);
  });
  test('product scope sums matching lines; all never includes product code',
      () {
    final original = labels.fixture(1000), line = original.lines.single;
    final product = Product(
        id: 2,
        code: '72067',
        name: '第二产品',
        boxesPerBoard: 40,
        piecesPerBox: 12,
        createdAt: DateTime(2026));
    final detail = OrderDetail(order: original.order, lines: [
      line,
      OrderDetailLine(
          item: line.item.copyWith(productId: 2, boxes: 75),
          product: product,
          batch: line.batch,
          availableAfterReserveBoxes: 0)
    ]);
    final all = DesktopLabelOrder.fromDetail(detail),
        single = DesktopLabelOrder.fromDetail(detail, productCode: '72067');
    expect(all.boxes, 1075);
    expect(single.boxes, 75);
    expect(single.totalGroups, 38);
    expect(
        desktopLabelTexts(
                DesktopLabelBatch(order: all, showProductCode: true), 1)
            .containsKey('product'),
        false);
    expect(
        desktopLabelTexts(
            DesktopLabelBatch(
                order: single,
                showProductCode: true,
                continuousNumbering: false),
            1),
        containsPair('product', '72067'));
    expect(
        desktopLabelTexts(
                DesktopLabelBatch(order: single, continuousNumbering: false), 1)
            .containsKey('number'),
        false);
  });
  testWidgets('monthly resize continues while pointer stays at viewport edge',
      (t) async {
    t.view.physicalSize = const Size(1200, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final model = await DesktopWorkspace.load(store: MemoryDesktopStore());
    model.beginEdit();
    for (final c in model.widgets.toList()) {
      model.remove(c.id);
    }
    final id = model.addAt('monthly-report')!;
    model.selectedComponentId = id;
    model.place(id, const Rect.fromLTWH(24, 24, 900, 380),
        allowCollision: true);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopCanvas(
                workspace: model, componentBuilder: (_) => const SizedBox()))));
    await t.pumpAndSettle();
    final handle = find.byKey(ValueKey('canvas-resize-$id'));
    final g = await t.startGesture(t.getCenter(handle));
    await g.moveTo(const Offset(930, 570));
    await t.pump();
    final afterDrag = model.geometry(model.widgets.single).height;
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    final afterHold = model.geometry(model.widgets.single).height;
    expect(afterHold, greaterThan(afterDrag + 100));
    await g.up();
    await t.pumpAndSettle();
    expect(model.geometry(model.widgets.single).height, greaterThan(380));
    expect(t.takeException(), isNull);
    print('EDGE_RESIZE=$afterDrag -> $afterHold');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    model.dispose();
  });
  testWidgets('specific product changes dialog count and optional printed code',
      (t) async {
    t.view.physicalSize = const Size(1024, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final original = labels.fixture(1000), line = original.lines.single;
    final detail = OrderDetail(order: original.order, lines: [
      line,
      OrderDetailLine(
          item: line.item.copyWith(productId: 2, boxes: 75),
          product: line.product.copyWith(id: 2, code: '72067'),
          batch: line.batch,
          availableAfterReserveBoxes: 0)
    ]);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: detail,
                services: DesktopLabelServices(
                    layoutStore: MemoryDesktopStore(),
                    listPrinters: () async => [],
                    readResume: (_) async => null)))));
    await t.pumpAndSettle();
    expect(find.text('箱数 1075    组数 538'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('label-product-all')));
    await t.pumpAndSettle();
    await t.tap(find.text('72067').last);
    await t.pumpAndSettle();
    expect(find.text('箱数 75    组数 38'), findsOneWidget);
    var batch =
        t.widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview)).batch;
    expect(desktopLabelTexts(batch, 1)['product'], '72067');
    await t.tap(find.byKey(const ValueKey('label-show-product')));
    await t.pumpAndSettle();
    batch =
        t.widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview)).batch;
    expect(desktopLabelTexts(batch, 1).containsKey('product'), isFalse);
    await t.tap(find.byKey(const ValueKey('label-product-72067')));
    await t.pumpAndSettle();
    await t.tap(find.text('全部').last);
    await t.pumpAndSettle();
    batch =
        t.widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview)).batch;
    expect(batch.order.boxes, 1075);
    expect(desktopLabelTexts(batch, 1).containsKey('product'), false);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets(
      '500 groups retains preview; drag/save two layouts and restart restore',
      (t) async {
    t.view.physicalSize = const Size(1024, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final store = MemoryDesktopStore();
    Future<void> mount() async {
      await t.pumpWidget(captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          home: Scaffold(
              body: DesktopOrderLabelsDialog(
                  detail: labels.fixture(2000),
                  services: DesktopLabelServices(
                      layoutStore: store,
                      listPrinters: () async => [
                            const Printer(
                                url: 'test://only',
                                name: '测试打印机',
                                isAvailable: true)
                          ],
                      fontLoader: () async => Uint8List(0),
                      pdfBuilder: (_, __) async => Uint8List(0),
                      readResume: (_) async => null,
                      saveResume: (_, __) async {}))))));
      await t.pumpAndSettle();
    }

    await mount();
    await t.enterText(find.byKey(const ValueKey('label-groups')), '500');
    await t.pumpAndSettle();
    expect(find.text('第 1 / 500 组'), findsOneWidget);
    expect(find.byType(DesktopLabelPreview), findsOneWidget);
    expect(find.text('JM202612220001'), findsNWidgets(2));
    await t.tap(find.byKey(const ValueKey('label-edit')));
    await t.pumpAndSettle();
    await t
        .ensureVisible(find.byKey(const ValueKey('label-element-0-merchant')));
    final before =
        t.getRect(find.byKey(const ValueKey('label-element-0-merchant')));
    await t.drag(find.byKey(const ValueKey('label-element-0-merchant')),
        const Offset(0, 30));
    await t.pumpAndSettle();
    expect(
        t.getRect(find.byKey(const ValueKey('label-element-0-merchant'))).top,
        greaterThan(before.top));
    await t.tap(find.byKey(const ValueKey('label-save-layout')));
    await t.pumpAndSettle();
    expect(jsonDecode(store.documents['order_label_layouts']!) as List,
        hasLength(1));
    await t.tap(find.text('另存方案'));
    await t.pumpAndSettle();
    expect(jsonDecode(store.documents['order_label_layouts']!) as List,
        hasLength(2));
    await t.enterText(find.byKey(const ValueKey('label-groups')), '0');
    await t.pumpAndSettle();
    expect(find.byType(DesktopLabelPreview), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('label-groups')), '500');
    await t.pumpAndSettle();
    await captureDesktopUi(t, 'requirements-label-500-draggable');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await mount();
    final restoredLayout = find.byKey(const ValueKey('label-layout-方案2'));
    await t.ensureVisible(restoredLayout);
    expect(restoredLayout.hitTestable(), findsOneWidget);
    final layoutDropdown = find.descendant(
        of: restoredLayout, matching: find.byType(DropdownButton<String>));
    expect(layoutDropdown.hitTestable(), findsOneWidget);
    await t.tap(layoutDropdown);
    // The enclosing onDoubleTap rename gesture holds a single tap until
    // the double-tap timeout; settling frames alone does not advance it.
    await t.pump(const Duration(milliseconds: 350));
    await t.pumpAndSettle();
    final firstLayout = find.text('方案1').last;
    await t.ensureVisible(firstLayout);
    await t.pumpAndSettle();
    expect(firstLayout.hitTestable(), findsOneWidget);
    await t.tap(firstLayout);
    await t.pumpAndSettle();
    final preview =
        t.widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview));
    expect(preview.batch.layout.name, '方案1');
    expect(preview.batch.layout.elements['merchant']!.top, greaterThan(.31));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets(
      'inline scanner dropdown persists DAO choice without large dialog',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = OrderDao(db);
    await dao.addScannerGunOption('1号枪');
    await dao.addScannerGunOption('2号枪');
    String selected = '';
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopScannerDropdown(
                database: db, selected: '', onChanged: (v) => selected = v))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('desktop-scanner-menu')));
    await t.pumpAndSettle();
    await t.tap(find.text('2号枪').last);
    await t.pumpAndSettle();
    expect(selected, '2号枪');
    expect(find.byType(AlertDialog), findsNothing);
  });
  testWidgets('inventory width order and collapse survive widget recreation',
      (t) async {
    t.view.physicalSize = const Size(2400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await monthly.seed(db);
    final store = MemoryDesktopStore();
    Future<void> mount() async {
      await t.pumpWidget(MaterialApp(
          theme: desktopCaptureTheme,
          home: Scaffold(
              body: DesktopInventory(database: db, layoutStore: store))));
      await t.pumpAndSettle();
    }

    await mount();
    final code = find.byKey(const ValueKey('inventory-header-code'));
    await t.drag(find.byKey(const ValueKey('inventory-resize-code')),
        const Offset(60, 0));
    await t.pumpAndSettle();
    final width = t.getSize(code).width;
    final g = await t.startGesture(
        t.getCenter(find.byKey(const ValueKey('inventory-sort-code'))));
    await t.pump(const Duration(milliseconds: 650));
    await g.moveTo(
        t.getCenter(find.byKey(const ValueKey('inventory-header-batch'))));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('inventory-header-name')),
        buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    await t.tap(find.text('折叠此列'));
    await t.pumpAndSettle();
    final saved = store.documents['inventory_layout']!;
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await mount();
    expect(t.getSize(code).width, closeTo(width, 1));
    expect(t.getSize(find.byKey(const ValueKey('inventory-header-name'))).width,
        28);
    expect(store.documents['inventory_layout'], saved);
    final doc = jsonDecode(saved) as Map<String, dynamic>;
    expect((doc['columns'] as List).indexOf('code'), greaterThan(0));
    expect(t.takeException(), isNull);
    print('INVENTORY_PERSIST=WIDTH/ORDER/COLLAPSE');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets(
      'monthly headers top totals and independently scrollable product rows',
      (t) async {
    t.view.physicalSize = const Size(1366, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final (id, _) = await monthly.seed(db, rows: 2);
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopMonthlyReport(
                database: db,
                initialMonth: DateTime(2026, 7),
                onOpenOrder: (_) {})))));
    await t.pumpAndSettle();
    expect(find.text('产品码'), findsOneWidget);
    expect(find.text('批号 / 日期'), findsOneWidget);
    final identity = find.byKey(ValueKey('monthly-identity-$id'));
    final before = t.getRect(identity);
    const name = '六神花露水清爽祛痱止痒家庭装长产品名称';
    expect(find.text(name), findsNothing);
    final tooltip =
        find.byWidgetPredicate((w) => w is Tooltip && w.message == name);
    expect(tooltip, findsNWidgets(2));
    final hover = await t.createGesture(kind: PointerDeviceKind.mouse);
    await hover.addPointer(location: t.getCenter(tooltip.first));
    await t.pump(const Duration(seconds: 1));
    expect(find.text(name), findsOneWidget);
    await hover.removePointer();
    await t.pumpAndSettle();
    final totals = find.byKey(const ValueKey('monthly-day-total-1'));
    expect(t.getTopLeft(totals).dy, lessThan(before.top));
    final header = find.byKey(const ValueKey('monthly-day-1'));
    final hx = t.getTopLeft(header).dx;
    final other = find.byKey(ValueKey('monthly-cell-${id + 1}-1'));
    final ox = t.getTopLeft(other).dx;
    await t.drag(
        find.byKey(ValueKey('monthly-cell-$id-1')), const Offset(-350, 0));
    await t.pumpAndSettle();
    expect(t.getTopLeft(header).dx, hx);
    expect(t.getTopLeft(other).dx, ox);
    expect(t.getRect(identity), before);
    expect(find.byType(Scrollbar), findsOneWidget);
    expect(t.takeException(), isNull);
    await captureDesktopUi(t, 'requirements-monthly-pinned-row');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
