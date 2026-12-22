// ignore_for_file: avoid_print
import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'package:qrscan_windows/features/desktop/desktop_base_editor.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1920.0]) {
    testWidgets('default in-stock and dynamic inbound years width=$width',
        (t) async {
      t.view.physicalSize = Size(width, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final task = DesktopTaskContext();
      final p = await db.into(db.products).insert(ProductsCompanion.insert(
          code: '19723', name: '年份测试', boxesPerBoard: 40, piecesPerBox: 30));
      for (var i = 0; i < 4; i++) {
        await db.into(db.batches).insert(BatchesCompanion.insert(
            productId: p,
            actualBatch: 'B$i',
            dateBatch: '2030.1.1',
            initialBoxes: i == 3 ? 0 : 10,
            boxesPerBoard: 40,
            receivedAt:
                Value(i == 2 ? null : DateTime(i == 0 ? 2026 : 2027, 1, 1))));
      }
      await t.pumpWidget(captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          home: Scaffold(body: DesktopInventory(database: db, task: task)))));
      await t.pumpAndSettle();
      expect(
          t
              .widget<SegmentedButton<String>>(
                  find.byKey(const ValueKey('desktop-inventory-stock-filter')))
              .selected,
          {'有库存'});
      expect(find.byKey(const ValueKey('desktop-inventory-4')), findsNothing);
      expect(find.byKey(const ValueKey('inventory-year-2026')), findsOneWidget);
      expect(find.byKey(const ValueKey('inventory-year-2027')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('inventory-year-2027')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('desktop-inventory-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('desktop-inventory-1')), findsNothing);
      await t.tap(find.text('全部').first);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('desktop-inventory-4')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('inventory-year-unknown')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('desktop-inventory-3')), findsOneWidget);
      expect(find.byKey(const ValueKey('desktop-inventory-4')), findsNothing);
      await captureDesktopUi(t, 'inventory-years-$width');
      expect(t.takeException(), isNull);
      print(
          'YEAR_FILTER width=$width defaultInStock=true years=2026,2027 zeroHidden=true allShowsZero=true unknownSeparate=true dateCode2030Ignored=true');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      await db.close();
    });
  }

  test('schema27 migrates unknown inbound without rewriting baseline bytes',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('qrscan-inbound-migrate-');
    final file = File('${dir.path}/v27.sqlite');
    var db = AppDatabase.forTesting(NativeDatabase(file));
    try {
      final p = await db.into(db.products).insert(ProductsCompanion.insert(
          code: 'OLD', name: '旧资料', boxesPerBoard: 40, piecesPerBox: 12));
      await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: p,
          actualBatch: 'LEGACY',
          dateBatch: '2029.1.8',
          initialBoxes: 100,
          boxesPerBoard: 40));
      await db.customStatement('ALTER TABLE batches DROP COLUMN received_at');
      await db.customStatement('PRAGMA user_version=27');
      await db.close();
      db = AppDatabase.forTesting(NativeDatabase(file));
      final row = (await db.select(db.batches).get()).single;
      expect(row.receivedAt, isNull);
      expect(row.initialBoxes, 100);
      expect(row.dateBatch, '2029.1.8');
      expect(
          (await db.customSelect('PRAGMA user_version').get())
              .single
              .data
              .values
              .single,
          28);
      print(
          'MIGRATION27to28 original100=true dateCodePreserved=true legacyInboundUnknown=true');
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });

  testWidgets('new desktop editor exposes and saves separate inbound date',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final task = DesktopTaskContext();
    var saved = false;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopBaseEditor(
                database: db,
                task: task,
                onSaved: (_, __) => saved = true,
                onCancel: () {}))));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('base-receivedAt')), findsOneWidget);
    for (final entry in {
      'code': 'NEWDATE',
      'name': '日期测试',
      'batch': 'A',
      'dateBatch': '2030.1.1',
      'pieces': '120'
    }.entries) {
      final f = find.byKey(ValueKey('base-${entry.key}'));
      await t.ensureVisible(f);
      await t.enterText(f, entry.value);
    }
    await t.tap(find.byKey(const ValueKey('base-save')));
    await t.pumpAndSettle();
    expect(saved, true);
    final row = (await db.select(db.batches).get()).single;
    expect(row.receivedAt, isNotNull);
    expect(row.dateBatch, '2030.1.1');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await db.close();
  });
}
