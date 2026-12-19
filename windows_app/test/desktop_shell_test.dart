import 'desktop_navigation_helper.dart';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:drift/drift.dart' hide Column, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  late AppDatabase database;
  late DesktopPreferences preferences;
  late DesktopWorkspace workspace;
  late MemoryDesktopStore store;
  setUp(() async {
    database = AppDatabase.forTesting(NativeDatabase.memory());
    store = MemoryDesktopStore();
    preferences = await DesktopPreferences.load(store: store);
    workspace = await DesktopWorkspace.load(store: store);
  });
  tearDown(() async {
    preferences.dispose();
    workspace.dispose();
    await database.close();
  });

  Widget app(
          {Map<String, WidgetBuilder> modules = const {},
          int refreshToken = 0}) =>
      ListenableBuilder(
          listenable: preferences,
          builder: (context, _) => MaterialApp(
              theme: preferences.theme,
              darkTheme: preferences.darkTheme,
              themeMode: preferences.themeMode,
              home: DesktopShell(
                  database: database,
                  preferences: preferences,
                  workspace: workspace,
                  refreshToken: refreshToken,
                  moduleBuilders: modules,
                  onPrepareImport: () async {},
                  onImportCompleted: ({bool seedIfEmpty = false}) async {})));

  testWidgets('desktop omits attendance navigation and shortcut',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    workspace.beginEdit();
    workspace.add('shortcuts');
    await workspace.save();
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text('考勤'), findsNothing);
    expect(find.text('签到'), findsNothing);
    expect(find.byKey(const ValueKey('desktop-nav-inventory')), findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-component-calls')), findsNothing);
    await navigateDesktop(tester, 'home');
    await tester.pumpAndSettle();
    expect(find.text('考勤'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  Future<(int, int)> stockOrder() async {
    final product = await database.into(database.products).insert(
        ProductsCompanion.insert(
            code: 'COMPLETE-P',
            name: '测试产品',
            boxesPerBoard: 40,
            piecesPerBox: 30));
    final batch = await database.into(database.batches).insert(
        BatchesCompanion.insert(
            productId: product,
            actualBatch: 'COMPLETE-B',
            dateBatch: '261218',
            initialBoxes: 100,
            boxesPerBoard: 40));
    final order = await database.into(database.orders).insert(
        OrdersCompanion.insert(
            waybillNo: 'COMPLETE-ORDER',
            merchantName: '商家',
            orderDate: DateTime(2026, 12, 18),
            createdAt: Value(DateTime(2026, 12, 18))));
    await database.into(database.orderItems).insert(OrderItemsCompanion.insert(
        orderId: order,
        productId: product,
        batchId: batch,
        boxes: 20,
        boxesPerBoard: 40,
        piecesPerBox: 30));
    return (order, batch);
  }

  testWidgets(
      'C shell completion deducts real stock and keeps selected detail pane',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final (order, batch) = await stockOrder();
    workspace.beginEdit();
    for (final config in workspace.widgets
        .where((x) => x.type != 'order-workbench')
        .toList()) {
      workspace.remove(config.id);
    }
    await workspace.save();
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(workspace.preset, DesktopPreset.c);
    await navigateDesktop(tester, 'orders');
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<DesktopOrderDetail>(find.byType(DesktopOrderDetail))
            .orderId,
        order);
    await tester.ensureVisible(find.text('完成').last);
    await tester.tap(find.text('完成').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确认完成'));
    await tester.pumpAndSettle();
    final completed = await (database.select(database.orders)
          ..where((x) => x.id.equals(order)))
        .getSingle();
    expect(completed.status, OrderStatus.done);
    expect(await StockDao(database).currentBoxesForBatch(batch), 80);
    final movement = await (database.select(database.stockMovements)
          ..where((x) =>
              x.orderId.equals(order) &
              x.type.equals(StockMovementType.orderOut.index)))
        .getSingle();
    expect(movement.boxes, 20);
    expect(find.byType(DesktopOrderDetail), findsOneWidget);
    expect(
        tester
            .widget<DesktopOrderDetail>(find.byType(DesktopOrderDetail))
            .orderId,
        order);
    expect(find.byKey(ValueKey('desktop-order-$order')), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '编辑订单'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
      'C embedded delete selects the next actual order without popping shell',
      (tester) async {
    final first = await database.into(database.orders).insert(
        OrdersCompanion.insert(
            waybillNo: 'DELETE',
            merchantName: '商家',
            orderDate: DateTime(2026, 12, 18),
            createdAt: Value(DateTime(2026, 12, 18))));
    final next = await database.into(database.orders).insert(
        OrdersCompanion.insert(
            waybillNo: 'NEXT',
            merchantName: '商家',
            orderDate: DateTime(2026, 12, 17),
            createdAt: Value(DateTime(2026, 12, 17))));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await navigateDesktop(tester, 'orders');
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<DesktopOrderDetail>(find.byType(DesktopOrderDetail))
            .orderId,
        first);
    await tester.ensureVisible(find.byTooltip('删除订单'));
    await tester.tap(find.byTooltip('删除订单'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<DesktopOrderDetail>(find.byType(DesktopOrderDetail))
            .orderId,
        next);
    expect((await database.select(database.orders).get()).length, 1);
    expect(find.byType(DesktopShell), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
      'transfer subtree survives database replacement and refresh revision',
      (tester) async {
    final modules = <String, WidgetBuilder>{
      'transfer': (_) => const _TransferProbe()
    };
    await tester.pumpWidget(app(modules: modules));
    await tester.pumpAndSettle();
    await navigateDesktop(tester, 'transfer');
    await tester.pumpAndSettle();
    final state = tester.state(find.byType(_TransferProbe));
    final originalDatabase = database;
    database = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.pumpWidget(app(modules: modules, refreshToken: 42));
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(_TransferProbe)), same(state));
    expect(find.byKey(const ValueKey('desktop-transfer')), findsOneWidget);
    await originalDatabase.close();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  for (final width in [1280.0, 1024.0, 768.0]) {
    testWidgets('C shell list/detail handles width $width and shares database',
        (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final first = await database.into(database.orders).insert(
          OrdersCompanion.insert(
              waybillNo: 'FIRST',
              merchantName: '商家一',
              orderDate: DateTime(2026, 12, 18),
              createdAt: Value(DateTime(2026, 12, 18))));
      final second = await database.into(database.orders).insert(
          OrdersCompanion.insert(
              waybillNo: 'SECOND',
              merchantName: '商家二',
              orderDate: DateTime(2026, 12, 17),
              createdAt: Value(DateTime(2026, 12, 17))));
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await navigateDesktop(tester, 'orders');
      await tester.pumpAndSettle();
      expect(
          find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == 'HomeScreen'),
          findsNothing);
      expect(find.byType(DesktopOrderDetail), findsOneWidget);
      expect(
          tester
              .widget<DesktopOrderDetail>(find.byType(DesktopOrderDetail))
              .orderId,
          first);
      expect(
          identical(
              tester
                  .widget<DesktopOrderDetail>(find.byType(DesktopOrderDetail))
                  .database,
              database),
          isTrue);
      await tester.ensureVisible(find.byKey(ValueKey('desktop-order-$second')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('desktop-order-$second')));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<DesktopOrderDetail>(find.byType(DesktopOrderDetail))
              .orderId,
          second);
      // Removing the selected record must select another actual order.
      await (database.delete(database.orders)
            ..where((x) => x.id.equals(second)))
          .go();
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<DesktopOrderDetail>(find.byType(DesktopOrderDetail))
              .orderId,
          first);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect((await database.select(database.orders).get()).length, 1);
    });
  }
  testWidgets('modules mount lazily and navigation uses selected module only',
      (tester) async {
    var inventoryBuilds = 0, calendarBuilds = 0;
    await tester.pumpWidget(app(modules: {
      'inventory': (_) {
        inventoryBuilds++;
        return const Text('库存测试模块');
      },
      'calendar': (_) {
        calendarBuilds++;
        return const Text('日历测试模块');
      },
    }));
    await tester.pumpAndSettle();
    expect(inventoryBuilds, 0);
    expect(calendarBuilds, 0);
    await navigateDesktop(tester, 'inventory');
    await tester.pumpAndSettle();
    expect(find.text('库存测试模块'), findsOneWidget);
    expect(calendarBuilds, 0);
    await navigateDesktop(tester, 'calendar');
    await tester.pumpAndSettle();
    expect(find.text('日历测试模块'), findsOneWidget);
    expect(find.text('库存测试模块'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
  testWidgets('theme notifier changes parent theme and not layout',
      (tester) async {
    await database.into(database.orders).insert(OrdersCompanion.insert(
        waybillNo: 'THEME',
        merchantName: '商家',
        orderDate: DateTime(2026, 12, 18),
        createdAt: Value(DateTime(2026, 12, 18))));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final before = workspace.widgets.map((x) => x.toJson()).toList();
    await preferences.setAppearance(choice: DesktopThemeChoice.dark);
    await tester.pumpAndSettle();
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark);
    expect(workspace.widgets.map((x) => x.toJson()).toList(), before);
    await navigateDesktop(tester, 'orders');
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(find.byType(DesktopOrderDetail))).brightness,
        Brightness.dark);
    await preferences.setAppearance(choice: DesktopThemeChoice.system);
    await tester.pumpAndSettle();
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.system);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
  testWidgets('unknown widget fallback is visible and raw settings survive',
      (tester) async {
    workspace.dispose();
    store.documents['workspace'] = jsonEncode({
      'schemaVersion': 1,
      'preset': 'c',
      'layouts': {
        'c': [
          {
            'id': 'future',
            'type': 'future-widget',
            'span': 12,
            'settings': {'raw': 9}
          }
        ]
      }
    });
    workspace = await DesktopWorkspace.load(store: store);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await navigateDesktop(tester, 'home');
    await tester.pumpAndSettle();
    expect(find.textContaining('不可用组件'), findsOneWidget);
    expect(find.textContaining('已保留配置'), findsOneWidget);
    expect(workspace.widgets.single.toJson()['settings'], {'raw': 9});
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
  testWidgets('unsaved layout navigation retains current workspace draft',
      (tester) async {
    await tester
        .pumpWidget(app(modules: {'inventory': (_) => const Text('库存测试模块')}));
    await tester.pumpAndSettle();
    workspace.beginEdit();
    workspace.remove('inventory');
    await tester.pumpAndSettle();
    await navigateDesktop(tester, 'inventory');
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(workspace.dirty, true);
    expect(find.text('库存测试模块'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('desktop-return-canvas')));
    await tester.pumpAndSettle();
    expect(workspace.widgets.any((e) => e.id == 'summary'), false);
    expect(workspace.canUndo, true);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}

class _TransferProbe extends StatefulWidget {
  const _TransferProbe();
  @override
  State<_TransferProbe> createState() => _TransferProbeState();
}

class _TransferProbeState extends State<_TransferProbe> {
  @override
  Widget build(BuildContext context) => const Text('transfer state retained');
}
