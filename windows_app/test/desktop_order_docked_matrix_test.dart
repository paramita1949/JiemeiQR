// ignore_for_file: avoid_print
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_line_table.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_refinement_test.dart' as fixture;
import 'desktop_ui_capture.dart';

Finder key(String s) => find.byKey(ValueKey(s));
void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets('docked width$width height$height text$scale', (t) async {
          fixture.viewport(t, width, height: height);
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);
          final (o, _) = await fixture.seed(db);
          await (db.update(db.orders)..where((v) => v.id.equals(o))).write(
              const OrdersCompanion(
                  merchantName: Value('宁波洁美日用品商贸有限公司华南配送中心')));
          final task = DesktopTaskContext();
          await t.pumpWidget(captureUi(MaterialApp(
              theme: desktopCaptureTheme,
              builder: (c, w) => MediaQuery(
                  data: MediaQuery.of(c)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: w!),
              home: Scaffold(
                  body: DesktopOrderDetail(
                      database: db,
                      orderId: o,
                      task: task,
                      onFinished: (_) {})))));
          await t.pumpAndSettle();
          await t.ensureVisible(key('order-line-cell-0-1'));
          await t.tap(key('order-line-cell-0-1'));
          await t.pumpAndSettle();
          final stock = t.getRect(key('desktop-stock-panel')),
              primary = t.getRect(key('desktop-order-primary-panel'));
          expect(stock.left, greaterThanOrEqualTo(primary.right + 11));
          expect(stock.right, lessThanOrEqualTo(width - 11));
          expect(stock.width, lessThanOrEqualTo(360));
          expect(primary.width, lessThanOrEqualTo(840 * scale));
          expect(key('order-line-header-1'), findsNothing);
          expect(
              t
                  .widget<DesktopLineTable>(find.byType(DesktopLineTable))
                  .selectedBatch,
              1);
          await t.drag(key('desktop-line-horizontal'), const Offset(-2000, 0));
          await t.pumpAndSettle();
          expect(key('order-line-cell-8-1').hitTestable(), findsOneWidget);
          for (final i in [0, 2, 3, 4, 5, 6, 7, 8]) {
            expect(t.getRect(key('order-line-header-$i')).center.dx,
                closeTo(t.getRect(key('order-line-cell-$i-1')).center.dx, .1));
          }
          await t.drag(key('desktop-line-horizontal'), const Offset(2000, 0));
          await t.pumpAndSettle();
          final oldOffset = t
              .state<ScrollableState>(find
                  .descendant(
                      of: key('desktop-detail-rows'),
                      matching: find.byType(Scrollable))
                  .first)
              .position
              .pixels;
          await t.drag(key('desktop-stock-panel'), const Offset(0, -160));
          await t.pumpAndSettle();
          expect(
              t
                  .state<ScrollableState>(find
                      .descendant(
                          of: key('desktop-detail-rows'),
                          matching: find.byType(Scrollable))
                      .first)
                  .position
                  .pixels,
              oldOffset);
          await t.ensureVisible(find.byTooltip('编辑订单'));
          await t.tap(find.byTooltip('编辑订单'));
          await t.pumpAndSettle();
          final field = key('desktop-header-merchant');
          await t.ensureVisible(field);
          await t.enterText(field, '保留编辑草稿');
          t.view.physicalSize = Size(width + 24, height);
          await t.pumpAndSettle();
          expect(t.widget<TextField>(field).controller!.text, '保留编辑草稿');
          await t.ensureVisible(find.widgetWithText(TextButton, '取消'));
          await t.tap(find.widgetWithText(TextButton, '取消'));
          await t.pumpAndSettle();
          expect(
              t
                  .widget<DesktopLineTable>(find.byType(DesktopLineTable))
                  .selectedBatch,
              1);
          expect(t.takeException(), isNull);
          print(
              'DOCK_MATRIX window=$width/$height text=$scale primary=${primary.size} stock=${stock.size} noOverlap=true columnAlignment=true itemActionsReachable=true independentScroll=true draftAndBatchPreserved=true');
          if (width == 800 && height == 600 && scale == 1.5) {
            await captureDesktopUi(t, 'order-docked-800-150');
          }
          await fixture.close(t);
        });
      }
    }
  }
  for (final count in [0, 1, 80]) {
    testWidgets('empty short long docked list $count', (t) async {
      fixture.viewport(t, 1120, height: 600);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final (o, _) = await fixture.seed(db);
      final first = (await OrderDao(db).orderDetail(o)).lines.first.item;
      await (db.delete(db.orderItems)..where((i) => i.orderId.equals(o))).go();
      for (var i = 0; i < count; i++) {
        await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
            orderId: o,
            productId: first.productId,
            batchId: first.batchId,
            boxes: 1,
            piecesPerBox: 30,
            boxesPerBoard: 40,
            isPicked: const Value(true)));
      }
      await t.pumpWidget(captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          home: Scaffold(
              body: DesktopOrderDetail(
                  database: db, orderId: o, onFinished: (_) {})))));
      await t.pumpAndSettle();
      expect(key('desktop-order-total-boxes').hitTestable(), findsOneWidget);
      if (count == 0) {
        expect(find.textContaining('暂无产品'), findsOneWidget);
      } else {
        await t.tap(find.text('20148').first);
        await t.pumpAndSettle();
        final main = t.getRect(key('desktop-order-primary-panel')),
            stock = t.getRect(key('desktop-stock-panel'));
        expect(stock.left, greaterThan(main.right));
        if (count == 80) {
          final items = await (db.select(db.orderItems)
                ..where((i) => i.orderId.equals(o)))
              .get();
          await t.scrollUntilVisible(
              key('desktop-order-line-${items.last.id}'), 200,
              scrollable: find
                  .descendant(
                      of: key('desktop-detail-rows'),
                      matching: find.byType(Scrollable))
                  .first,
              maxScrolls: 40);
          expect(key('desktop-order-line-${items.last.id}'), findsOneWidget);
        }
      }
      expect(t.takeException(), isNull);
      print(
          'DOCK_LIST count=$count noOverflow=true fixedTotals=true lastRowReachable=true');
      await fixture.close(t);
    });
  }
}
