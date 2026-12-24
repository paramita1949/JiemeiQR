// ignore_for_file: avoid_print, prefer_interpolation_to_compose_strings
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_refinement_test.dart' as fixture;
import 'desktop_ui_capture.dart';

Finder key(String v) => find.byKey(ValueKey(v));
void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('transaction: remove name column and hover product for full name',
      (t) async {
    fixture.viewport(t, 1120);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final (o, _) = await fixture.seed(db);
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopOrderDetail(
                database: db, orderId: o, onFinished: (_) {})))));
    await t.pumpAndSettle();
    expect(key('order-line-header-1'), findsNothing);
    expect(find.text('品名'), findsNothing);
    for (final i in [0, 2, 3, 4, 5, 6, 7, 8]) {
      final h = t.getRect(key('order-line-header-$i')),
          c = t.getRect(key('order-line-cell-$i-1'));
      expect(h.center.dx, closeTo(c.center.dx, .1));
      expect(h.width, closeTo(c.width, .1));
    }
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: t.getCenter(key('order-line-cell-0-1')));
    await t.pumpAndSettle(const Duration(milliseconds: 600));
    // The automatically selected stock panel shows the name as well as hover.
    expect(find.text('六神喷雾驱蚊花露水180ml'), findsNWidgets(2));
    await mouse.removePointer();
    print(
        'NAME_COLUMN_REMOVED=true; CODE_HOVER_FULL_NAME=true; EIGHT_COLUMN_ALIGNMENT=true');
    await fixture.close(t);
  });
  testWidgets(
      'transaction: whole order tightens and stock docks without overlap',
      (t) async {
    fixture.viewport(t, 1120);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final (o, _) = await fixture.seed(db);
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopOrderDetail(
                database: db, orderId: o, onFinished: (_) {})))));
    await t.pumpAndSettle();
    expect(key('desktop-stock-panel'), findsOneWidget);
    final main = key('desktop-order-primary-panel');
    expect(t.getSize(main).width, lessThanOrEqualTo(840));
    final headerBefore = t.getRect(key('desktop-order-header-inline'));
    await t.tap(key('order-line-cell-0-1'));
    await t.pumpAndSettle();
    final stock = t.getRect(key('desktop-stock-panel')),
        primary = t.getRect(main);
    expect(stock.left, greaterThanOrEqualTo(primary.right + 11));
    expect(stock.width, lessThanOrEqualTo(360));
    expect(t.getRect(key('desktop-order-header-inline')), headerBefore);
    for (final f in [
      find.byTooltip('编辑订单'),
      find.byTooltip('打印订单标签'),
      key('desktop-order-flow-compact'),
      key('desktop-order-total-boxes'),
      key('order-line-cell-8-1')
    ]) {
      expect(t.getRect(f).right, lessThanOrEqualTo(primary.right));
    }
    await t.tap(key('order-line-cell-0-2'));
    await t.pumpAndSettle();
    expect(
        find.descendant(
            of: key('desktop-stock-batch'), matching: find.text('BATCH-1')),
        findsOneWidget);
    expect(t.takeException(), isNull);
    print(
        'WHOLE_ORDER_COMPACT=true; STOCK_DOCKED=true; NO_LEFT_OVERLAP=true; EXACT_BATCH_SWITCH=true');
    await captureDesktopUi(t, 'order-docked-1120');
    await fixture.close(t);
  });
  testWidgets('transaction: actual workbench leaves right stock space at 1920',
      (t) async {
    fixture.viewport(t, 1920);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final (o, _) = await fixture.seed(db);
    final task = DesktopTaskContext()..orderView = 'orders';
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopOrderWorkbench(
                database: db,
                initialSelectedOrderId: o,
                taskContext: task,
                onNewOrder: () {},
                onOpenOrderList: () {})))));
    await t.pumpAndSettle();
    await t.tap(key('order-line-cell-0-1'));
    await t.pumpAndSettle();
    final main = t.getRect(key('desktop-order-primary-panel')),
        stock = t.getRect(key('desktop-stock-panel'));
    expect(stock.left, greaterThanOrEqualTo(main.right + 11));
    expect(t.getRect(key('desktop-order-total-boxes')).right,
        lessThanOrEqualTo(main.right));
    expect(key('order-line-header-1'), findsNothing);
    expect(t.takeException(), isNull);
    expect(key('desktop-order-total-boxes').hitTestable(), findsOneWidget);
    print('REAL_WORKBENCH_WIDTH=1920; PRIMARY=' +
        main.size.toString() +
        '; STOCK=' +
        stock.size.toString() +
        '; NO_OVERLAP=true');
    await captureDesktopUi(t, 'order-workbench-docked-1920');
    await fixture.close(t);
  });
}
