import 'package:printing/printing.dart';
// ignore_for_file: avoid_print
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'desktop_monthly_report_test.dart' show seed;
import 'desktop_order_labels_test.dart' show fixture;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

Finder key(String s) => find.byKey(ValueKey(s));
void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('monthly immediate following hover and Ctrl wheel whole table',
      (t) async {
    t.view.physicalSize = const Size(1024, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final (id, orderId) = await seed(db, rows: 2);
    // The compact matrix separately exercises the long, screen-clamped label.
    // Use a short label here so horizontal pointer tracking is observable.
    await (db.update(db.orders)..where((order) => order.id.equals(orderId)))
        .write(const OrdersCompanion(merchantName: Value('华凯日用')));
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await db.close();
    });
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopMonthlyReport(
                database: db,
                initialMonth: DateTime(2026, 7),
                onOpenOrder: (_) {})))));
    await t.pumpAndSettle();
    final filled = key('monthly-filled-$id-1');
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(1, 1));
    final p = t.getCenter(filled);
    await mouse.moveTo(p);
    await t.pump();
    final hovered = key('monthly-order-hover').evaluate().isNotEmpty;
    print('IMMEDIATE_HOVER=$hovered');
    expect(hovered, isTrue);
    expect(find.textContaining('箱数'), findsOneWidget);
    final before = t.getTopLeft(key('monthly-order-hover'));
    await mouse.moveTo(p + const Offset(5, 0));
    await t.pump();
    final moved = t.getRect(key('monthly-order-hover'));
    expect(moved.left, closeTo(before.dx + 5, 0.1));
    expect(moved.right, lessThanOrEqualTo(1024));
    await captureDesktopUi(t, 'requested-monthly-hover');
    await mouse.moveTo(const Offset(1, 1));
    await t.pump();
    expect(key('monthly-order-hover'), findsNothing);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    await t.sendEventToBinding(
        PointerScrollEvent(position: p, scrollDelta: const Offset(0, 120)));
    await t.pumpAndSettle();
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    final transform = t.widget<Transform>(key('monthly-table-scale'));
    print('CTRL_ZOOM=${transform.transform.entry(0, 0)}');
    expect(transform.transform.entry(0, 0), lessThan(1));
    await t.tap(key('monthly-fit'));
    await t.pumpAndSettle();
    expect(t.getRect(key('monthly-day-31')).right, lessThanOrEqualTo(1024));
    expect(t.takeException(), isNull);
    await captureDesktopUi(t, 'requested-monthly-fit');
    await mouse.removePointer();
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets('left right offset columns are vertically arranged', (t) async {
    await t.pumpWidget(const MaterialApp(
        home:
            Scaffold(body: DesktopLabelPageDialog(page: DesktopLabelPage()))));
    await t.pumpAndSettle();
    final lx = t.getTopLeft(key('label-page-leftHorizontalMm'));
    final ly = t.getTopLeft(key('label-page-leftVerticalMm'));
    final rx = t.getTopLeft(key('label-page-rightHorizontalMm'));
    final ry = t.getTopLeft(key('label-page-rightVerticalMm'));
    print(
        'OFFSETS_TWO_COLUMNS=${lx.dx == ly.dx && rx.dx == ry.dx && rx.dx > lx.dx}');
    expect(lx.dx, ly.dx);
    expect(rx.dx, ry.dx);
    expect(ly.dy, greaterThan(lx.dy));
    expect(find.textContaining('输入后立即预览'), findsNothing);
  });
  testWidgets('inline scheme rename persists without a new dialog', (t) async {
    final store = MemoryDesktopStore();
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: fixture(10),
                services: DesktopLabelServices(
                    layoutStore: store,
                    listPrinters: () async => [
                          const Printer(
                              url: 'test://DEFAULT',
                              name: '默认打印机',
                              isDefault: true)
                        ],
                    readResume: (_) async => null)))));
    await t.pumpAndSettle();
    final layout = key('label-layout-默认方案');
    await t.ensureVisible(layout);
    await t.tap(layout);
    await t.pump(const Duration(milliseconds: 70));
    await t.tap(layout);
    await t.pumpAndSettle();
    print('INLINE_RENAME=${key('label-scheme-name').evaluate().isNotEmpty}');
    expect(key('label-scheme-name'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await t.enterText(key('label-scheme-name'), '洁美自定义');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(key('label-layout-洁美自定义'), findsOneWidget);
    expect(store.documents['order_label_layouts'], contains('洁美自定义'));
  });
  testWidgets('selected products sequentially print their own numbered boxes',
      (t) async {
    final sent = <String>[];
    final detail = fixture(3);
    final first = detail.lines.first;
    OrderDetailLine line(String code, int boxes) => OrderDetailLine(
        item: first.item.copyWith(boxes: boxes),
        product: first.product.copyWith(code: code),
        batch: first.batch,
        availableAfterReserveBoxes: 0);
    final order = OrderDetail(order: detail.order, lines: [
      line('72067', 100),
      line('20148', 10),
      for (final code in ['30001', '30002', '30003', '30004']) line(code, 3),
    ]);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: order,
                services: DesktopLabelServices(
                    layoutStore: MemoryDesktopStore(),
                    readResume: (_) async => null,
                    listPrinters: () async => [
                          const Printer(
                              url: 'test://DEFAULT',
                              name: '默认打印机',
                              isDefault: true)
                        ],
                    fontLoader: () async => Uint8List(0),
                    pdfBuilder: (batch, _) async {
                      sent.add(
                          '${batch.order.productCode}:${batch.startNumber}-${batch.nextNumber - 1}:${batch.showProductCode}');
                      return Uint8List(0);
                    },
                    printPdf: (_, __, ___) async => true,
                    saveResume: (_, __) async {})))));
    await t.pumpAndSettle();
    final sequential = key('label-sequential');
    await t.ensureVisible(sequential);
    print('SEQUENCE_UI=${sequential.evaluate().isNotEmpty}');
    expect(sequential, findsOneWidget);
    await t.tap(sequential);
    await t.pumpAndSettle();
    for (final code in ['30003', '30004']) {
      await t.ensureVisible(key('label-sequence-$code'));
      await t.tap(key('label-sequence-$code'));
      await t.pumpAndSettle();
    }
    await t.ensureVisible(key('label-printers'));
    await t.tap(key('label-printers'));
    await t.pumpAndSettle();
    await t.tap(find.text('系统默认打印机').last);
    await t.pumpAndSettle();
    await t.tap(key('label-send'));
    await t.pumpAndSettle();
    print('SEQUENCE_JOBS=$sent');
    expect(sent, [
      '72067:1-100:true',
      '20148:1-10:true',
      '30001:1-3:true',
      '30002:1-3:true'
    ]);
    expect(t.takeException(), isNull);
  });
}
