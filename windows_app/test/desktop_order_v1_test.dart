import 'desktop_navigation_helper.dart';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'package:qrscan_windows/features/desktop/desktop_line_table.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());
  Future<int> fixture({int boxes = 20, int frozen = 10}) async {
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'DESKTOP-P', name: '桌面商品', boxesPerBoard: 40, piecesPerBox: 12));
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'DESKTOP-B',
        dateBatch: '261218',
        initialBoxes: 100,
        boxesPerBoard: 40,
        frozenBoxes: Value(frozen),
        remark: const Value('成品备注')));
    final o = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'V1-ORDER',
        merchantName: '商家',
        orderDate: DateTime(2026, 12, 18)));
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: o,
        productId: p,
        batchId: b,
        boxes: boxes,
        boxesPerBoard: 40,
        piecesPerBox: 12));
    return o;
  }

  Future<void> mount(WidgetTester t, int id) async {
    t.view.physicalSize = const Size(1440, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOrderDetail(
                database: db, orderId: id, onFinished: (_) {}))));
    await t.pumpAndSettle();
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  }

  testWidgets(
      'desktop batch physical total includes reservations frozen and source remark',
      (t) async {
    final id = await fixture();
    await mount(t, id);
    await t.tap(find.descendant(
        of: find.byType(DesktopLineTable), matching: find.text('DESKTOP-P')));
    await t.pumpAndSettle();
    expect(find.text('1200'), findsOneWidget);
    expect(find.text('70'), findsOneWidget);
    expect(find.text('成品备注：成品备注'), findsOneWidget);
    expect(find.byType(DesktopLineTable), findsOneWidget);
    expect(find.text('240'), findsOneWidget);
    await close(t);
  });
  testWidgets(
      'insufficient completion keeps transaction and selected desktop object',
      (t) async {
    final id = await fixture(boxes: 95, frozen: 10);
    await mount(t, id);
    await t.tap(find.widgetWithText(OutlinedButton, '完成'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '确认完成'));
    await t.pumpAndSettle();
    expect(find.textContaining('库存不足'), findsOneWidget);
    expect(
        (await db.select(db.orders).get()).single.status, OrderStatus.pending);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    expect(find.byType(DesktopOrderDetail), findsOneWidget);
    await close(t);
  });
  testWidgets(
      'desktop same-pane basic edit saves manual number merchant note without route pop',
      (t) async {
    final id = await fixture();
    await mount(t, id);
    await t.tap(find.byTooltip('编辑订单'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await t.enterText(
        find.byKey(const ValueKey('desktop-header-number')), 'V1-MANUAL');
    await t.enterText(
        find.byKey(const ValueKey('desktop-header-merchant')), '电脑商家');
    await t.enterText(
        find.byKey(const ValueKey('desktop-header-note')), '同屏备注');
    await t.tap(find.widgetWithText(FilledButton, '保存'));
    await t.pumpAndSettle();
    final order = (await db.select(db.orders).get()).single;
    expect(order.waybillNo, 'V1-MANUAL');
    expect(order.merchantName, '电脑商家');
    expect(order.remark, '同屏备注');
    expect(find.byType(DesktopOrderDetail), findsOneWidget);
    await close(t);
  });
  testWidgets('global two buttons save lock per-card and reload native model',
      (t) async {
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final store = MemoryDesktopStore(),
        pref = await DesktopPreferences.load(store: store);
    final w = await DesktopWorkspace.load(store: store);
    await t.pumpWidget(MaterialApp(
        home: DesktopShell(
            database: db,
            preferences: pref,
            workspace: w,
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {})));
    await t.pumpAndSettle();
    await navigateDesktop(t, 'home');
    await t.pumpAndSettle();
    expect(find.byTooltip('编辑组件'), findsOneWidget);
    expect(find.byTooltip('锁定布局'), findsOneWidget);
    expect(find.text('保存布局'), findsNothing);
    await t.tap(find.byKey(const ValueKey('desktop-edit-components')));
    await t.pumpAndSettle();
    expect(w.editing, true);
    final c = w.widgets.firstWhere((c) => c.type == 'order-trend');
    await t.ensureVisible(find.byKey(ValueKey('canvas-lock-${c.id}')));
    await t.tap(find.byKey(ValueKey('canvas-lock-${c.id}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('desktop-lock-layout')));
    await t.pumpAndSettle();
    expect(w.editing, false);
    expect(w.widgets.firstWhere((x) => x.id == c.id).rect, isNotNull);
    final loadedCollection =
        await DesktopWorkspaceCollection.load(store: store);
    final loaded = loadedCollection.active.layout;
    expect(loaded.widgets.firstWhere((x) => x.id == c.id).positionLocked, true);
    await close(t);
    w.dispose();
    pref.dispose();
    loadedCollection.dispose();
  });
}
