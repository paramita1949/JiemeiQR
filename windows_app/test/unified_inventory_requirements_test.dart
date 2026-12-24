// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  late AppDatabase db;
  late int batch;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '00123',
        name: '超长中文商家库存产品',
        piecesPerBox: 12,
        boxesPerBoard: 40));
    batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'KEEP-BATCH',
        dateBatch: '2026.6.4',
        initialBoxes: 100,
        boxesPerBoard: 40,
        createdAt: Value(DateTime(2025)),
        receivedAt: Value(DateTime(2026, 6, 1))));
    for (final e in [
      (DateTime(2026, 6, 3), 3),
      (DateTime(2026, 6, 4, 23, 59, 59), 4),
      (DateTime(2026, 6, 5), 9)
    ]) {
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: batch,
          type: StockMovementType.inAdjust,
          boxes: e.$2,
          movementDate: e.$1));
    }
  });
  tearDown(() async => db.close());
  Future<void> end(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  }

  testWidgets('history cutoff includes all previous days excludes later days',
      (t) async {
    t.view.physicalSize = const Size(1920, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final task = DesktopTaskContext()
      ..inventoryRange =
          DateTimeRange(start: DateTime(2026, 6, 4), end: DateTime(2026, 6, 4));
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(body: DesktopInventory(database: db, task: task)))));
    await t.pumpAndSettle();
    final count = find.byKey(ValueKey('inventory-cell-physical-$batch'));
    expect(
        find.descendant(of: count, matching: find.text('107')), findsOneWidget);
    await t.tapAt(
        t.getRect(find.byKey(ValueKey('desktop-inventory-$batch'))).topLeft +
            const Offset(20, 20));
    await t.pumpAndSettle();
    expect(find.byKey(const PageStorageKey('inventory-day-2026-06-03')),
        findsOneWidget);
    expect(find.byKey(const PageStorageKey('inventory-day-2026-06-04')),
        findsOneWidget);
    expect(find.byKey(const PageStorageKey('inventory-day-2026-06-05')),
        findsNothing);
    await t.tap(find.text('全部展开'));
    await t.pumpAndSettle();
    expect(find.text('3 箱'), findsOneWidget);
    expect(find.text('4 箱'), findsOneWidget);
    expect(find.text('9 箱'), findsNothing);
    expect(find.textContaining('历史占用与冻结未记录'), findsNothing);
    expect(t.takeException(), isNull);
    print(
        'CUTOFF June4 includesJune3+June4=107 excludesJune5=9 daysExpand=true');
    await captureDesktopUi(t, 'unified-inventory-cutoff-1920');
    await end(t);
  });
  testWidgets(
      'visible-only export keeps column order widths numeric quantities',
      (t) async {
    t.view.physicalSize = const Size(1920, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    List<int>? bytes;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopInventory(
                database: db,
                onExport: (output, name) async {
                  bytes = output;
                }))));
    await t.pumpAndSettle();
    await t.drag(find.byKey(const ValueKey('inventory-resize-code')),
        const Offset(70, 0));
    await t.pumpAndSettle();
    final header = find.byKey(const ValueKey('inventory-header-name'));
    final right = await t.startGesture(t.getCenter(header),
        buttons: kSecondaryMouseButton);
    await right.up();
    await t.pumpAndSettle();
    await t.tap(find.text('折叠此列'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('inventory-export')));
    await t.pumpAndSettle();
    final sheet = utf8.decode(ZipDecoder()
        .decodeBytes(bytes!, verify: true)
        .findFile('xl/worksheets/sheet1.xml')!
        .content);
    expect(sheet, contains('失效日期'));
    expect(sheet, isNot(contains('日期批号')));
    expect(sheet, isNot(contains('超长中文商家库存产品')));
    expect(sheet, contains('00123'));
    expect(sheet, contains('<v>100</v>'));
    expect(sheet, contains('<v>116</v>'));
    expect(sheet, isNot(contains('版</t>')));
    expect(sheet, contains('customWidth="1"'));
    expect(t.takeException(), isNull);
    print(
        'EXPORT visibleOnly=true textLeadingZeros=true unitsNumeric=true widthRespected=true');
    await end(t);
  });
  for (final scale in [1.0, 1.25, 1.5]) {
    testWidgets('date control natural width June4 scale=$scale', (t) async {
      t.view.physicalSize = const Size(1024, 768);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(MaterialApp(
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!),
          home: Scaffold(
              body: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                DesktopDateControl(
                    value: DateTimeRange(
                        start: DateTime(2026, 6, 4), end: DateTime(2026, 6, 4)),
                    onChanged: (_) {})
              ]))));
      await t.pumpAndSettle();
      final button =
          t.getSize(find.byKey(const ValueKey('desktop-date-calendar')));
      expect(button.width, lessThan(170));
      expect(find.text('6/4'), findsOneWidget);
      expect(t.takeException(), isNull);
      print(
          'DATE scale=$scale buttonWidth=${button.width} noStretchedBlank=true');
      await end(t);
    });
  }
}
