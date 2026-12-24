// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'package:qrscan_windows/features/desktop/desktop_line_table.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'desktop_monthly_report_test.dart' show seed;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

Finder key(String value) => find.byKey(ValueKey(value));
void main() {
  setUpAll(loadCaptureFonts);
  testWidgets(
      'first item defaults, manual selection survives refresh and order switch resets',
      (t) async {
    t.view.physicalSize = const Size(1366, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final (batch, order) = await seed(db, rows: 2);
    var active = order;
    late StateSetter update;
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(body: StatefulBuilder(builder: (c, set) {
          update = set;
          return DesktopOrderDetail(
              database: db, orderId: active, onFinished: (_) {});
        })))));
    await t.pumpAndSettle();
    int? selected() =>
        t.widget<DesktopLineTable>(find.byType(DesktopLineTable)).selectedBatch;
    print('INITIAL_SELECTION=${selected()}; FIRST_BATCH=$batch');
    expect(selected(), batch);
    expect(key('desktop-stock-panel'), findsOneWidget);
    final lines =
        t.widget<DesktopLineTable>(find.byType(DesktopLineTable)).detail.lines;
    await t.tap(key('order-line-cell-0-${lines.last.item.id}'));
    await t.pumpAndSettle();
    expect(selected(), batch + 1);
    await t.tap(key('desktop-order-urgent'));
    await t.pumpAndSettle();
    expect(selected(), batch + 1);
    await captureDesktopUi(t, 'order-default-and-manual');
    final empty = await OrderDao(db).createOrder(
        waybillNo: 'EMPTY',
        merchantName: '空订单',
        orderDate: DateTime(2026, 7, 1));
    update(() => active = empty);
    await t.pumpAndSettle();
    expect(selected(), isNull);
    expect(key('desktop-stock-panel'), findsNothing);
    update(() => active = order);
    await t.pumpAndSettle();
    expect(selected(), batch);
    // Removing the selected item must select the first remaining item on reload.
    await OrderDao(db).deleteOrderItem(itemId: lines.first.item.id);
    await t.tap(key('desktop-order-urgent'));
    await t.pumpAndSettle();
    expect(selected(), batch + 1);
    print(
        'MANUAL_REFRESH=true; SWITCH_RESET=true; EMPTY_SAFE=true; DELETED_SELECTION_RECOVERED=true');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets(
          'compact monthly boxes and hover pieces width=$width scale=$scale',
          (t) async {
        t.view.physicalSize = Size(width, width == 800 ? 600 : 768);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final (batch, _) = await seed(db, rows: 2);
        await t.pumpWidget(captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: Scaffold(
                body: DesktopMonthlyReport(
                    database: db,
                    initialMonth: DateTime(2026, 7),
                    preferenceStore: MemoryDesktopStore(),
                    onOpenOrder: (_) {})))));
        await t.pumpAndSettle();
        final cell = key('monthly-cell-$batch-1');
        final text = find.descendant(of: cell, matching: find.byType(Text));
        final labels =
            text.evaluate().map((e) => (e.widget as Text).data).toList();
        final height = t.getSize(cell).height;
        print(
            'MONTHLY width=$width scale=$scale height=$height labels=$labels');
        expect(height, closeTo(64 * scale, .1));
        expect(labels, contains('5 箱'));
        expect(labels.any((s) => s?.contains('件') == true), isFalse);
        expect(t.widget<Text>(key('monthly-day-total-1')).data, '10 箱');
        expect(t.widget<Text>(key('monthly-total')).data, '10 箱');
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(1, 1));
        await mouse.moveTo(t.getCenter(key('monthly-filled-$batch-1')));
        await t.pump();
        expect(key('monthly-order-hover'), findsOneWidget);
        expect(
            find.descendant(
                of: key('monthly-order-hover'),
                matching: find.textContaining('60 件')),
            findsOneWidget);
        final sourceLabel = find.descendant(
            of: key('monthly-order-hover'),
            matching: find.textContaining('WB-LONG-001'));
        final sourceText = t.widget<Text>(sourceLabel);
        print(
            'HOVER_SOURCE: ${sourceText.data?.replaceAll("\n", " / LINE BREAK / ")}');
        expect(sourceText.data, isNot(contains('\n')));
        expect(sourceText.data, contains('WB-LONG-001 · 上海市'));
        expect(sourceText.maxLines, 1);
        final hover = t.getRect(key('monthly-order-hover'));
        expect(hover.left, greaterThanOrEqualTo(0));
        expect(hover.right, lessThanOrEqualTo(width));
        if (width == 1366 && scale == 1) {
          await captureDesktopUi(t, 'monthly-compact-hover');
        }
        await mouse.moveTo(const Offset(1, 1));
        await t.pump();
        expect(key('monthly-order-hover'), findsNothing);
        await mouse.removePointer();
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      });
    }
  }
}
