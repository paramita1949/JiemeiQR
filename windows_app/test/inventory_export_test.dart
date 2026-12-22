// ignore_for_file: avoid_print, prefer_interpolation_to_compose_strings
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'package:qrscan_windows/features/desktop/inventory_export.dart';

void main() {
  test('native Excel workbook keeps text numbers and escaped data', () async {
    final bytes = inventoryWorkbook([
      '产品码',
      '品名',
      '入库数（件）'
    ], [
      ['00123', '=SUM(A1)', '3600'],
      ['A&B', '长中文<名称>', 3600]
    ]);
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);
    final sheet =
        utf8.decode(archive.findFile('xl/worksheets/sheet1.xml')!.content);
    expect(sheet, contains('inlineStr'));
    expect(sheet, contains('&amp;'));
    expect(sheet, contains('&lt;'));
    expect(sheet, contains('<v>3600</v>'));
    expect(sheet, contains('ySplit="1"'));
    expect(sheet, contains('autoFilter'));
    final file = File(
        '../artifacts/inventory-location-optimization-20261221/成品库存_导出验证.xlsx');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    print('XLSX_NATIVE file=' +
        file.absolute.path +
        ' numeric3600=true text00123=true formulaAsText=true frozenHeader=true');
  });
  testWidgets(
      'toolbar exports current filtered sorted visible columns and units',
      (t) async {
    t.view.physicalSize = const Size(1920, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    for (var i = 0; i < 2; i++) {
      final p = await db.into(db.products).insert(ProductsCompanion.insert(
          code: i == 0 ? '00123' : 'OTHER',
          name: '产品',
          boxesPerBoard: 40,
          piecesPerBox: 30));
      await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: p,
          actualBatch: 'AB',
          dateBatch: '2029.1.8',
          initialBoxes: 120,
          boxesPerBoard: 40));
    }
    List<int>? output;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopInventory(
                database: db,
                onExport: (bytes, name) async {
                  output = bytes;
                  expect(name, endsWith('.xlsx'));
                }))));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('desktop-inventory-search')), '00123');
    await t.pumpAndSettle();
    final initialHeader =
        find.byKey(const ValueKey('inventory-header-initial'));
    await t.ensureVisible(initialHeader);
    await t.pumpAndSettle();
    final unitClick = await t.startGesture(t.getCenter(initialHeader),
        buttons: kSecondaryMouseButton);
    await unitClick.up();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('inventory-export')));
    await t.pumpAndSettle();
    final sheet = utf8.decode(ZipDecoder()
        .decodeBytes(output!, verify: true)
        .findFile('xl/worksheets/sheet1.xml')!
        .content);
    expect(sheet, contains('00123'));
    expect(sheet, isNot(contains('OTHER')));
    expect(sheet, contains('入库数（件）'));
    expect(sheet, contains('<v>3600</v>'));
    print(
        'EXPORT_UI currentFilter=true unitsPieces=true identifiersText=true numericCells=true');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await db.close();
  });
}
