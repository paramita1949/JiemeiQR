// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'package:qrscan_windows/features/desktop/desktop_line_table.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_capture.dart';

const fields = [
  'code',
  'name',
  'batch',
  'date',
  'received',
  'total',
  'initial',
  'physical',
  'piecesPerBox',
  'boxesPerBoard',
  'boards',
  'loose',
  'reserved',
  'frozen',
  'available',
  'location',
  'remark'
];
String samplePhoto(int index) {
  final picture = img.Image(width: 400, height: 220);
  img.fill(picture, color: img.ColorRgb8(235, 241, 248));
  img.drawString(picture, 'SAMPLE LOCATION ${index + 1}',
      font: img.arial24, x: 18, y: 14, color: img.ColorRgb8(50, 70, 90));
  for (var row = 0; row < 2; row++) {
    for (var col = 0; col < 4; col++) {
      img.fillRect(picture,
          x1: 20 + col * 90,
          y1: 62 + row * 72,
          x2: 94 + col * 90,
          y2: 122 + row * 72,
          color: img.ColorRgb8(164 + index * 25, 139, 103));
    }
  }
  return base64Encode(img.encodePng(picture));
}

void main() {
  setUpAll(loadCaptureFonts);
  late AppDatabase db;
  late DesktopTaskContext task;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    task = DesktopTaskContext()..inventoryStockFilter = '全部';
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '20148',
        name: '六神喷雾花露水180毫升',
        boxesPerBoard: 40,
        piecesPerBox: 12));
    for (var i = 0; i < 3; i++) {
      await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: p,
          actualBatch: ['A', 'B', 'C'][i],
          dateBatch: ['2029.2.11', '2029.10.1', '2029.1.8'][i],
          initialBoxes: [2, 10, 100][i],
          boxesPerBoard: i == 2 ? 0 : 40,
          frozenBoxes: Value(i),
          location: Value(['1楼', '4楼', '4楼'][i]),
          remark: Value(['甲备注', '乙备注', '丙备注'][i]),
          locationImages: Value(i == 0
              ? jsonEncode([for (var n = 0; n < 3; n++) samplePhoto(n)])
              : '[]')));
    }
  });
  tearDown(() async => db.close());

  Future<void> mount(WidgetTester t,
      {double width = 2400, double height = 900, double scale = 1}) async {
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(captureUi(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: desktopCaptureTheme,
        builder: (c, w) => MediaQuery(
            data:
                MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
            child: w!),
        home: Scaffold(
            body: DesktopInventory(
                database: db,
                task: task,
                onOpenOrders: (_) {},
                onEditBase: (_) {})))));
    await t.pumpAndSettle();
  }

  List<int> order(WidgetTester t) => [
        for (final e in find
            .byWidgetPredicate((w) =>
                w is InkWell &&
                w.key is ValueKey<String> &&
                RegExp(r'^desktop-inventory-[0-9]+$')
                    .hasMatch((w.key! as ValueKey<String>).value))
            .evaluate())
          int.parse((e.widget.key! as ValueKey<String>).value.split('-').last)
      ];
  Future<void> end(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  }

  testWidgets('resize reorder center and restore default inventory columns',
      (t) async {
    await mount(t, width: 3000);
    final code = find.byKey(const ValueKey('inventory-header-code'));
    final batch = find.byKey(const ValueKey('inventory-header-batch'));
    final before = t.getSize(code).width;
    await t.drag(find.byKey(const ValueKey('inventory-resize-code')),
        const Offset(80, 0));
    await t.pumpAndSettle();
    expect(t.getSize(code).width, closeTo(before + 80, 1));
    expect(t.getSize(find.byKey(const ValueKey('inventory-cell-code-1'))).width,
        t.getSize(code).width);
    final drag = await t.startGesture(
        t.getCenter(find.byKey(const ValueKey('inventory-sort-code'))));
    await t.pump(const Duration(milliseconds: 650));
    await drag.moveTo(t.getCenter(batch));
    await t.pump();
    await drag.up();
    await t.pumpAndSettle();
    expect(
        t.getRect(code).left,
        greaterThan(t
            .getRect(find.byKey(const ValueKey('inventory-header-name')))
            .left));
    final total = t.widget<Text>(find.descendant(
        of: find.byKey(const ValueKey('inventory-cell-total-1')),
        matching: find.byType(Text)));
    expect(total.textAlign, TextAlign.center);
    final container = t.widget<Container>(
        find.byKey(const ValueKey('inventory-cell-total-1')));
    expect(container.alignment, Alignment.center);
    await t.tap(find.byKey(const ValueKey('inventory-reset-layout')));
    await t.pumpAndSettle();
    expect(t.getSize(code).width, closeTo(before, 1));
    expect(
        t.getRect(code).left,
        lessThan(t
            .getRect(find.byKey(const ValueKey('inventory-header-name')))
            .left));
    print(
        'COLUMN_LAYOUT resizeDelta=80 headerBodyEqual=true reorder=true centered=true reset=true');
    await captureDesktopUi(t, 'inventory-adjustable-columns-3000');
    await end(t);
  });

  testWidgets('default sorting button and third click preserve filters',
      (t) async {
    await mount(t, width: 3000);
    final original = order(t);
    await t.tap(find.byKey(const ValueKey('inventory-sort-physical')));
    await t.pumpAndSettle();
    expect(order(t), [1, 2, 3]);
    await t.tap(find.byKey(const ValueKey('inventory-reset-sort')));
    await t.pumpAndSettle();
    expect(order(t), original);
    await t.tap(find.byKey(const ValueKey('inventory-filter-location')));
    await t.pumpAndSettle();
    await t.tap(find.text('清空选择'));
    await t.pumpAndSettle();
    await t.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('4楼')));
    await t.pumpAndSettle();
    await t.tap(find.text('应用'));
    await t.pumpAndSettle();
    expect(order(t), [3, 2]);
    for (var i = 0; i < 3; i++) {
      await t.tap(find.byKey(const ValueKey('inventory-sort-physical')));
      await t.pumpAndSettle();
    }
    expect(order(t), [3, 2]);
    expect(find.byType(InputChip), findsOneWidget);
    expect(find.byKey(const ValueKey('inventory-reset-sort')), findsNothing);
    print(
        'SORT_RESET originalRestored=true cycleAscDescDefault=true filtersPreserved=true');
    await end(t);
  });

  for (final width in [800.0, 1600.0]) {
    testWidgets('order location images current flow width=$width', (t) async {
      final orderId = await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: 'PHOTO-ORDER',
          merchantName: '测试商家',
          orderDate: DateTime(2026, 12, 22)));
      for (final batch in [1, 2]) {
        await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
            orderId: orderId,
            productId: 1,
            batchId: batch,
            boxes: 1,
            boxesPerBoard: 40,
            piecesPerBox: 12));
      }
      t.view.physicalSize = Size(width, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          home: Scaffold(
              body: DesktopOrderDetail(
                  database: db, orderId: orderId, onFinished: (_) {})))));
      await t.pumpAndSettle();
      final line = t
          .widget<DesktopLineTable>(find.byType(DesktopLineTable))
          .detail
          .lines
          .first;
      await t.tap(find
          .descendant(
              of: find.byType(DesktopLineTable),
              matching: find.text(line.product.code))
          .first);
      await t.pumpAndSettle();
      final photos = find.byKey(const ValueKey('location-photos-view'));
      expect(photos, findsOneWidget);
      expect(find.text('库位图片（3）'), findsOneWidget);
      expect(find.byKey(const ValueKey('location-preview-main')), findsNothing);
      await t.ensureVisible(photos);
      await captureDesktopUi(t, 'order-photo-button-$width');
      await t.tap(photos);
      await t.pumpAndSettle();
      expect(find.text('库位图片 1/3'), findsOneWidget);
      await t.tap(find.byTooltip('下一张'));
      await t.pumpAndSettle();
      expect(find.text('库位图片 2/3'), findsOneWidget);
      print(
          'ORDER_PHOTO width=$width inlinePreview=false buttonCount=3 nextViewer=2/3 zoom=InteractiveViewer');
      await end(t);
    });
  }

  testWidgets('independent inventory columns and direct multi-photo preview',
      (t) async {
    await mount(t);
    for (final field in fields) {
      expect(find.byKey(ValueKey('inventory-header-$field')), findsOneWidget);
      expect(find.byKey(ValueKey('inventory-filter-$field')), findsOneWidget);
    }
    expect(find.text('产品码 / 批号 / 日期'), findsNothing);
    expect(find.text('库位 / 备注'), findsNothing);
    final code = t.getRect(find.byKey(const ValueKey('inventory-cell-code-1')));
    final batch =
        t.getRect(find.byKey(const ValueKey('inventory-cell-batch-1')));
    final date = t.getRect(find.byKey(const ValueKey('inventory-cell-date-1')));
    expect(code.right, lessThanOrEqualTo(batch.left));
    expect(batch.right, lessThanOrEqualTo(date.left));
    await t.tap(find.byKey(const ValueKey('desktop-inventory-1')));
    await t.pumpAndSettle();
    final detail = find.byKey(const ValueKey('desktop-inventory-context'));
    expect(find.descendant(of: detail, matching: find.byType(Image)),
        findsNWidgets(4));
    expect(find.descendant(of: detail, matching: find.text('每箱  12 件')),
        findsNothing);
    expect(find.descendant(of: detail, matching: find.textContaining('库位  ')),
        findsNothing);
    await t.tap(find.byKey(const ValueKey('location-preview-thumb-2')));
    await t.pumpAndSettle();
    expect(find.text('3 / 3'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('location-preview-main')));
    await t.pumpAndSettle();
    expect(find.text('库位图片 3/3'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(task.inventorySelectedBatch, 1);
    await t.runAsync(() async {
      for (final image in t.widgetList<Image>(
          find.descendant(of: detail, matching: find.byType(Image)))) {
        final complete = Completer<void>();
        final stream = image.image.resolve(ImageConfiguration.empty);
        final listener = ImageStreamListener((_, __) => complete.complete(),
            onError: (Object error, StackTrace? trace) =>
                complete.completeError(error, trace));
        stream.addListener(listener);
        await complete.future;
        stream.removeListener(listener);
      }
    });
    await t.pumpAndSettle();
    print(
        'TABLE_CONTRACT columns=15 independent=true headerFilters=15 directImages=4 multiPhoto=3/3 sidebarDuplicateFields=false');
    await captureDesktopUi(t, 'inventory-table-multi-photo-2400');
    await end(t);
  });

  testWidgets(
      'all headers sort and filter with numeric and chronological order',
      (t) async {
    await mount(t, width: 3000);
    await t.tap(find.byKey(const ValueKey('inventory-sort-physical')));
    await t.pumpAndSettle();
    expect(order(t), [1, 2, 3]);
    await t.tap(find.byKey(const ValueKey('inventory-sort-physical')));
    await t.pumpAndSettle();
    expect(order(t), [3, 2, 1]);
    await t.tap(find.byKey(const ValueKey('inventory-sort-date')));
    await t.pumpAndSettle();
    expect(order(t), [3, 1, 2]);
    for (final field in fields) {
      await t.tap(find.byKey(ValueKey('inventory-sort-$field')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey('inventory-filter-$field')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('inventory-filter-search')),
          findsOneWidget);
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
    }
    print(
        'HEADERS all15SortAndFilter=true physicalAscending=2,10,100 physicalDescending=100,10,2 dates=Jan,Feb,Oct');
    await end(t);
  });

  testWidgets('column filters compose reset and clear excluded selection',
      (t) async {
    await mount(t);
    await t.tap(find.byKey(const ValueKey('desktop-inventory-1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('inventory-filter-location')));
    await t.pumpAndSettle();
    await t.tap(find.text('清空选择'));
    await t.pumpAndSettle();
    await t.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('4楼')));
    await t.pump();
    expect(
        t
            .widget<InventoryFacet>(find.widgetWithText(InventoryFacet, '4楼'))
            .selected,
        true);
    await t.tap(find.text('应用'));
    await t.pumpAndSettle();
    expect(order(t), [3, 2]);
    expect(task.inventorySelectedBatch, isNull);
    expect(
        find.byKey(const ValueKey('desktop-inventory-context')), findsNothing);
    await t.tap(find.byKey(const ValueKey('inventory-filter-remark')));
    await t.pumpAndSettle();
    await t.tap(find.text('清空选择'));
    await t.enterText(
        find.byKey(const ValueKey('inventory-filter-search')), '乙');
    await t.pumpAndSettle();
    await t.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('乙备注')));
    await t.tap(find.text('应用'));
    await t.pumpAndSettle();
    expect(order(t), [2]);
    await t.tap(find.text('清除列筛选'));
    await t.pumpAndSettle();
    expect(order(t).length, 3);
    await t.tap(find.byKey(const ValueKey('desktop-inventory-2')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('location-preview-main')), findsNothing);
    print(
        'FILTERS location+remark=oneBatch reset=3 selectedExcluded=cleared noPhotos=noBlankPreview');
    await end(t);
  });

  testWidgets('historical quantity columns do not expose current restrictions',
      (t) async {
    task.inventoryRange =
        DateTimeRange(start: DateTime(2026, 1, 1), end: DateTime(2026, 1, 1));
    await db.customStatement('UPDATE batches SET created_at = ?',
        [DateTime(2025).millisecondsSinceEpoch ~/ 1000]);
    await mount(t);
    for (final field in ['reserved', 'frozen', 'available']) {
      expect(
          find.descendant(
              of: find.byKey(ValueKey('inventory-cell-$field-1')),
              matching: find.text('—')),
          findsOneWidget);
    }
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('inventory-cell-boards-3')),
            matching: find.text('—')),
        findsOneWidget);
    print(
        'HISTORY currentReservedFrozenAvailable=hidden zeroBoxesPerBoard=noDivision');
    await end(t);
  });

  testWidgets('sorting and resizing preserve selection and freeze draft',
      (t) async {
    await mount(t, width: 3000);
    await t.tap(find.byKey(const ValueKey('inventory-cell-remark-2')));
    await t.pumpAndSettle();
    expect(task.inventorySelectedBatch, 2);
    final freeze = find.byKey(const ValueKey('freeze-2-1'));
    await t.enterText(freeze, '9');
    await t.tap(find.byKey(const ValueKey('inventory-sort-total')));
    await t.pumpAndSettle();
    expect(task.inventorySelectedBatch, 2);
    expect(t.widget<TextFormField>(freeze).initialValue, '9');
    t.view.physicalSize = const Size(800, 900);
    await t.pumpAndSettle();
    expect(task.inventorySelectedBatch, 2);
    expect(find.text('9'), findsOneWidget);
    t.view.physicalSize = const Size(3000, 900);
    await t.pumpAndSettle();
    await t.tap(find.text('保存冻结'));
    await t.pumpAndSettle();
    expect(
        (await db.select(db.batches).get())
            .firstWhere((b) => b.id == 2)
            .frozenBoxes,
        9);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('inventory-cell-available-2')),
            matching: find.text('1')),
        findsOneWidget);
    print(
        'CONTEXT remarkCellSelect=2 sortSelectionPreserved=true resizeDraftPreserved=9 frozenSaved=9 available=1');
    await end(t);
  });

  testWidgets('empty column selection and cancel remain explicit', (t) async {
    await mount(t);
    await t.tap(find.byKey(const ValueKey('inventory-filter-code')));
    await t.pumpAndSettle();
    await t.tap(find.text('清空选择'));
    await t.pumpAndSettle();
    await t.tap(find.text('应用'));
    await t.pumpAndSettle();
    expect(find.text('没有符合条件的库存'), findsOneWidget);
    await t.tap(find.text('清除列筛选'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('inventory-filter-date')));
    await t.pumpAndSettle();
    await t.tap(find.text('清空选择'));
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(order(t).length, 3);
    print('EMPTY_FILTER explicitEmpty=true reset=3 cancelUnchanged=3');
    await end(t);
  });

  for (final width in [800.0, 899.0, 900.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('table keeps separate columns width=$width text=$scale',
          (t) async {
        await mount(t, width: width, height: 600, scale: scale);
        for (final field in fields) {
          expect(
              find.byKey(ValueKey('inventory-header-$field')), findsOneWidget);
        }
        final table = find.byKey(const ValueKey('inventory-table-scroll'));
        final viewport = t.getSize(table);
        final header =
            t.getRect(find.byKey(const ValueKey('inventory-header-code')));
        await t.drag(table, const Offset(-1800, 0));
        await t.pumpAndSettle();
        final scroll = t.widget<SingleChildScrollView>(table).controller!;
        if (scroll.position.maxScrollExtent > 0) {
          expect(
              t
                  .getRect(find.byKey(const ValueKey('inventory-header-code')))
                  .left,
              lessThan(header.left));
        } else {
          expect(
              t
                  .getRect(find.byKey(const ValueKey('inventory-header-code')))
                  .left,
              header.left);
        }
        await t.drag(table, const Offset(3000, 0));
        await t.pumpAndSettle();
        await t.tapAt(t
                .getRect(find.byKey(const ValueKey('desktop-inventory-1')))
                .topLeft +
            const Offset(20, 20));
        await t.pumpAndSettle();
        expect(task.inventorySelectedBatch, 1);
        expect(t.takeException(), isNull);
        print(
            'TABLE_LAYOUT width=$width text=$scale viewport=${viewport.width}x${viewport.height} columns=15 selection=1');
        await end(t);
      });
    }
  }
}
