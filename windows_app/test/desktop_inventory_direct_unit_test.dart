// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1920.0]) {
    testWidgets('direct header right-click unit and icon-only toolbar $width',
        (t) async {
      t.view.physicalSize = Size(width, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final p = await db.into(db.products).insert(ProductsCompanion.insert(
          code: '00123', name: '测试产品', boxesPerBoard: 40, piecesPerBox: 30));
      await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: p,
          actualBatch: 'AB',
          dateBatch: '2029.1.8',
          initialBoxes: 120,
          boxesPerBoard: 40));
      await t.pumpWidget(captureUi(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: desktopCaptureTheme,
          home: Scaffold(body: DesktopInventory(database: db)))));
      await t.pumpAndSettle();
      final export = find.byKey(const ValueKey('inventory-export'));
      expect(t.widget(export), isA<IconButton>());
      expect(find.descendant(of: export, matching: find.byType(Text)),
          findsNothing);
      expect(t.widget<IconButton>(export).tooltip, '导出库存表格（当前可见列）');
      expect(
          find.byKey(const ValueKey('inventory-inbound-unit')), findsNothing);
      final header = find.byKey(const ValueKey('inventory-header-initial'));
      await t.ensureVisible(header);
      await t.pumpAndSettle();
      final gesture = await t.startGesture(
          t.getRect(header).topLeft + const Offset(10, 10),
          buttons: kSecondaryMouseButton);
      await gesture.up();
      await t.pumpAndSettle();
      expect(find.text('入库数（件）'), findsOneWidget);
      expect(find.text('按件显示'), findsNothing);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('inventory-cell-initial-1')),
              matching: find.text('3600')),
          findsOneWidget);
      final reverse = await t.startGesture(
          t.getCenter(find.byKey(const ValueKey('inventory-sort-initial'))),
          buttons: kSecondaryMouseButton);
      await reverse.up();
      await t.pumpAndSettle();
      expect(find.text('入库数（箱）'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('inventory-cell-initial-1')),
              matching: find.text('120')),
          findsOneWidget);
      expect((await db.select(db.batches).get()).single.initialBoxes, 120);
      final nameHeader = find.byKey(const ValueKey('inventory-header-name'));
      await t.ensureVisible(nameHeader);
      await t.pumpAndSettle();
      final original = t.getRect(nameHeader);
      final fold = await t.startGesture(original.topLeft + const Offset(10, 10),
          buttons: kSecondaryMouseButton);
      await fold.up();
      await t.pumpAndSettle();
      await t.tap(find.text('折叠此列'));
      await t.pumpAndSettle();
      expect(t.getSize(nameHeader).width, 28);
      expect(find.byKey(const ValueKey('inventory-cell-name-1')), findsNothing);
      await t.tap(find.byKey(const ValueKey('inventory-expand-name')));
      await t.pumpAndSettle();
      expect(t.getRect(nameHeader), original);
      await t.ensureVisible(
          find.byKey(const ValueKey('inventory-filter-initial')));
      await t.pumpAndSettle();
      final initialMenu = await t.startGesture(
          t.getCenter(find.byKey(const ValueKey('inventory-filter-initial'))),
          buttons: kSecondaryMouseButton);
      await initialMenu.up();
      await t.pumpAndSettle();
      await t.tap(find.text('折叠此列'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('inventory-expand-initial')),
          findsOneWidget);
      await t.tap(find.byKey(const ValueKey('inventory-expand-initial')));
      await t.pumpAndSettle();

      expect(t.takeException(), isNull);
      print(
          'DIRECT_UNIT width=$width rightClickPieces3600=true rightClickBackBoxes120=true noPopup=true noTopUnit=true exportIcon=true dataUnchanged=true foldNameAndInitial=true arrowRestores=true');
      if (width == 1920) {
        await captureDesktopUi(t, 'inventory-direct-unit-icon-toolbar');
      }
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      await db.close();
    });
  }
}
