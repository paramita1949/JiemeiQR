// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [1440.0, 800.0]) {
    testWidgets(
        'product code tags exact-match preserve search and status $width',
        (t) async {
      t.view.physicalSize = Size(width, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      for (final code in ['20148', '201480', '20380']) {
        final p = await db.into(db.products).insert(ProductsCompanion.insert(
            code: code, name: '产品$code', boxesPerBoard: 40, piecesPerBox: 12));
        for (final suffix in ['A', 'B']) {
          await db.into(db.batches).insert(BatchesCompanion.insert(
              productId: p,
              actualBatch: '$code-$suffix',
              dateBatch: '2029.9.25',
              initialBoxes: suffix == 'A' ? 100 : 0,
              boxesPerBoard: 40));
        }
      }
      final task = DesktopTaskContext()..inventoryStockFilter = '全部';
      Future<void> mount() async {
        await t.pumpWidget(captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            debugShowCheckedModeBanner: false,
            home: Scaffold(body: DesktopInventory(database: db, task: task)))));
        await t.pumpAndSettle();
      }

      addTearDown(() async {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        await db.close();
      });
      await mount();
      final tag = find.byKey(const ValueKey('inventory-product-tag-20148'));
      print(
          'PRODUCT_TAGS=${find.byType(InventoryFacet).evaluate().length};WIDTH=$width');
      expect(tag, findsOneWidget);
      await t.tap(tag);
      await t.pumpAndSettle();
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('desktop-inventory-rows')),
              matching: find.text('20148-A')),
          findsOneWidget);
      expect(find.text('201480-A'), findsNothing);
      expect(find.text('20380-A'), findsNothing);
      expect(t.widget<InventoryFacet>(tag).selected, true);
      await captureDesktopUi(t, 'inventory-product-tags-$width');
      final search = find.byKey(const ValueKey('desktop-inventory-search'));
      await t.enterText(search, '20148-B');
      await t.pumpAndSettle();
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('desktop-inventory-rows')),
              matching: find.text('20148-A')),
          findsNothing);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('desktop-inventory-rows')),
              matching: find.text('20148-B')),
          findsOneWidget);
      await t.enterText(search, '');
      await t.tap(find.text('有库存'));
      await t.pumpAndSettle();
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('desktop-inventory-rows')),
              matching: find.text('20148-A')),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('desktop-inventory-rows')),
              matching: find.text('20148-B')),
          findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      await mount();
      expect(t.widget<InventoryFacet>(tag).selected, true);
      expect(find.text('20380-A'), findsNothing);
      await t.tap(tag);
      await t.pumpAndSettle();
      expect(find.text('20380-A'), findsOneWidget);
      await t.tap(tag);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('inventory-product-tag-all')));
      await t.pumpAndSettle();
      expect(t.widget<InventoryFacet>(tag).selected, false);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    });
  }
}
