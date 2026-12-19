import 'desktop_navigation_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/features/base_info/base_info_edit_screen.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  testWidgets('native base editor and order item task matching input',
      (t) async {
    t.view.physicalSize = const Size(1440, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final store = MemoryDesktopStore();
    final prefs = await DesktopPreferences.load(store: store);
    final order = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'NATIVE-ITEM',
        merchantName: '商家',
        orderDate: DateTime(2026, 12, 18)));
    final product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'P', name: '测试产品', piecesPerBox: 12, boxesPerBoard: 40));
    await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'BATCH01',
        dateBatch: '261218',
        initialBoxes: 100,
        boxesPerBoard: 40));
    await t.pumpWidget(MaterialApp(
        home: DesktopShell(
            database: db,
            preferences: prefs,
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {})));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('desktop-nav-base')));
    await t.pumpAndSettle();
    final native = find.byType(BaseInfoEditScreen).evaluate().isEmpty;
    final panel = find
        .byKey(const ValueKey('desktop-base-workspace'))
        .evaluate()
        .isNotEmpty;
    await navigateDesktop(t, 'orders');
    await t.pumpAndSettle();
    await t.tap(find.text('新增产品'));
    await t.pumpAndSettle();
    final item =
        find.byKey(const ValueKey('desktop-item-editor')).evaluate().isNotEmpty;
    final modal = find.byType(AlertDialog).evaluate().isNotEmpty;
    // ignore: avoid_print
    print(
        'BASEITEM_PROBE nativeBase=$native basePanel=$panel nativeItem=$item modal=$modal order=$order');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    prefs.dispose();
    await db.close();
    expect(native, true);
    expect(panel, true);
    expect(item, true);
    expect(modal, false);
  });
}
