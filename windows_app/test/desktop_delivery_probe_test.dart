// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'desktop_preferences_test.dart';

void main() {
  testWidgets('native order has observed stage and next action', (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final id = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'PROBE-ORDER',
        merchantName: '测试商家',
        orderDate: DateTime(2026, 12, 18)));
    await t.binding.setSurfaceSize(const Size(1440, 900));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOrderDetail(
                database: db, orderId: id, onFinished: (_) {}))));
    await t.pumpAndSettle();
    final flow =
        find.byKey(const ValueKey('desktop-order-flow')).evaluate().isNotEmpty;
    print('ORDER_FLOW_PROBE flow=$flow');
    await t.pumpWidget(const SizedBox());
    await db.close();
    await t.binding.setSurfaceSize(null);
    expect(flow, true);
  });
  testWidgets('native delivery has directory review and scoped record action',
      (t) async {
    final store = MemoryDesktopStore();
    final prefs = await DesktopPreferences.load(store: store);
    final workspaces = await DesktopWorkspaceCollection.load(store: store);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await t.binding.setSurfaceSize(const Size(1440, 900));
    await t.pumpWidget(MaterialApp(
        home: DesktopShell(
            database: db,
            preferences: prefs,
            workspaces: workspaces,
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = true}) async {})));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('desktop-nav-delivery')));
    await t.pumpAndSettle();
    final directory = find
        .byKey(const ValueKey('desktop-plan-directory'))
        .evaluate()
        .isNotEmpty;
    final review =
        find.byKey(const ValueKey('desktop-plan-review')).evaluate().isNotEmpty;
    final source =
        find.byKey(const ValueKey('desktop-plan-source')).evaluate().isNotEmpty;
    print('DELIVERY_PROBE directory=$directory review=$review source=$source');
    await t.pumpWidget(const SizedBox());
    await db.close();
    await t.binding.setSurfaceSize(null);
    expect(directory && review && source, true);
  });
}
