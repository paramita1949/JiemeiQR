// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:ui' as ui;
import 'package:drift/drift.dart' as d;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';

void main() {
  setUpAll(() async {
    for (final e in [
      ('Microsoft YaHei UI', 'C:/Windows/Fonts/msyh.ttc'),
      ('Consolas', 'C:/Windows/Fonts/consola.ttf'),
      (
        'MaterialIcons',
        'C:/tools/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'
      )
    ]) {
      await (FontLoader(e.$1)
            ..addFont(File(e.$2).readAsBytes().then(ByteData.sublistView)))
          .load();
    }
  });
  test(
      'mobile key merges physical records by product actual batch and date batch',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    try {
      final p = await db.into(db.products).insert(ProductsCompanion.insert(
          code: 'LS-095', name: '六神花露水', piecesPerBox: 10, boxesPerBoard: 40));
      for (final boxes in [8, 12]) {
        final b = await db.into(db.batches).insert(BatchesCompanion.insert(
            productId: p,
            actualBatch: 'FDVCZEZ',
            dateBatch: '2029.10.21',
            initialBoxes: 100,
            boxesPerBoard: 40));
        final o = await db.into(db.orders).insert(OrdersCompanion.insert(
            waybillNo: 'JM-$boxes',
            merchantName: '华凯日用',
            orderDate: DateTime(2026, 12, 19)));
        await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
            orderId: o,
            productId: p,
            batchId: b,
            boxes: boxes,
            boxesPerBoard: 40,
            piecesPerBox: 10));
      }
      final rows =
          await DesktopData(db).watchPickingSummary(picked: false).first;
      print(
          'RIGHT_GROUP rows=${rows.length} boxes=${rows.fold<int>(0, (n, r) => n + r.boxes)}');
      expect(rows.length, 1);
      expect(rows.single.boxes, 20);
      expect(rows.single.pieces, 200);
    } finally {
      await db.close();
    }
  });
  for (final width in [1024.0, 1440.0, 1920.0]) {
    testWidgets('left stays fixed and right alone switches at $width',
        (t) async {
      t.view.physicalSize = Size(width, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final errorHandler = FlutterError.onError;
      FlutterError.onError = (details) {
        print('RENDER_DIAGNOSTIC=$details');
        errorHandler?.call(details);
      };
      addTearDown(() => FlutterError.onError = errorHandler);
      final p = await db.into(db.products).insert(ProductsCompanion.insert(
          code: 'LS-095',
          name: '六神花露水 95ml',
          piecesPerBox: 40,
          boxesPerBoard: 40));
      final b = await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: p,
          actualBatch: 'FDVCZEZ',
          dateBatch: '2029.10.21',
          initialBoxes: 100,
          boxesPerBoard: 40,
          location: const d.Value('二楼 A03')));
      for (var i = 1; i <= 14; i++) {
        final o = await db.into(db.orders).insert(OrdersCompanion.insert(
            waybillNo: 'JM-100$i',
            merchantName: i == 1
                ? '华凯日用'
                : i == 2
                    ? '华南RDC'
                    : '门店 $i',
            orderDate: DateTime(2026, 12, 19),
            createdAt: d.Value(DateTime(2026, 12, 19, 12 - i))));
        if (i <= 2) {
          await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
              orderId: o,
              productId: p,
              batchId: b,
              boxes: i == 1 ? 10 : 6,
              boxesPerBoard: 40,
              piecesPerBox: 40,
              isPicked: d.Value(i == 2)));
        }
      }
      final capture = GlobalKey();
      await t.pumpWidget(RepaintBoundary(
          key: capture,
          child: MaterialApp(
              debugShowCheckedModeBanner: false,
              locale: const Locale('zh', 'CN'),
              supportedLocales: const [Locale('zh', 'CN')],
              localizationsDelegates: const [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate
              ],
              theme: DesktopPreferences().theme,
              home: Scaffold(
                  body: DesktopOrderWorkbench(
                      database: db,
                      onNewOrder: () {},
                      onOpenOrderList: () {})))));
      await t.pumpAndSettle();
      Future<void> shot(String name) async {
        if (Platform.environment['RIGHT_CAPTURE'] != '1') return;
        await t.runAsync(() async {
          final boundary = capture.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
          final im = await boundary.toImage(pixelRatio: 1);
          final bytes = await im.toByteData(format: ui.ImageByteFormat.png);
          final f = File(
              'D:/img/QRSCAN/artifacts/windows-separation-20261219/screenshots/$name.png');
          f.parent.createSync(recursive: true);
          f.writeAsBytesSync(bytes!.buffer.asUint8List());
          im.dispose();
        });
      }

      final left = find.byKey(const ValueKey('desktop-order-list')),
          right = find.byKey(const ValueKey('desktop-right-workspace'));
      final fixed = left.evaluate().isNotEmpty && right.evaluate().isNotEmpty;
      print('RIGHT_LAYOUT width=$width fixedLeft=$fixed');
      if (fixed) {
        final datePanel = find.byType(DesktopDatePanel);
        expect(datePanel, findsOneWidget);
        expect(t.widget<DesktopDatePanel>(datePanel).title, '订单日期');
        expect(t.widget<DesktopDatePanel>(datePanel).showInputs, isFalse);
        expect(t.widget<DesktopDatePanel>(datePanel).createdDate, isFalse);
        await t.ensureVisible(
            find.descendant(of: datePanel, matching: find.text('创建日期')));
        await t.pumpAndSettle();
        // ensureVisible deliberately scrolls the whole narrow workbench.
        // Freeze geometry after that setup, before either date interaction.
        final initial = t.getRect(left);
        final listPosition = t
            .state<ScrollableState>(
                find.descendant(of: left, matching: find.byType(Scrollable)))
            .position;
        final initialListOffset = listPosition.pixels;
        await t
            .tap(find.descendant(of: datePanel, matching: find.text('创建日期')));
        await t.pumpAndSettle();
        expect(t.widget<DesktopDatePanel>(datePanel).createdDate, isTrue);
        await t
            .tap(find.descendant(of: datePanel, matching: find.text('运单日期')));
        await t.pumpAndSettle();
        expect(t.widget<DesktopDatePanel>(datePanel).createdDate, isFalse);
        expect(t.getRect(left), initial);
        expect(listPosition.pixels, initialListOffset);
        for (final mode in ['unpicked-view', 'picked-view', 'orders']) {
          final size =
              t.getSize(find.byKey(ValueKey('desktop-right-tab-$mode')));
          expect(size.height, inInclusiveRange(40, 44));
          expect(size.width, lessThan(220));
        }
        expect(
            t
                .getSize(find.byKey(const ValueKey('desktop-right-content')))
                .width,
            lessThanOrEqualTo(1120));
        expect(find.byKey(const ValueKey('desktop-unpicked-board')),
            findsOneWidget);
        await shot('right-unpicked-${width.toInt()}');
        await t.drag(left, const Offset(0, -140));
        await t.pumpAndSettle();
        final scroll = t
            .state<ScrollableState>(find
                .descendant(of: left, matching: find.byType(Scrollable))
                .first)
            .position
            .pixels;
        await t
            .tap(find.byKey(const ValueKey('desktop-right-tab-picked-view')));
        await t.pumpAndSettle();
        expect(t.getRect(left), initial);
        expect(
            t
                .state<ScrollableState>(find
                    .descendant(of: left, matching: find.byType(Scrollable))
                    .first)
                .position
                .pixels,
            scroll);
        expect(
            t
                .widget<Text>(
                    find.byKey(const ValueKey('desktop-picking-total-boxes')))
                .data,
            '6 箱');
        await shot('right-picked-${width.toInt()}');
        await t.tap(find.byKey(
            const ValueKey('desktop-summary-row-LS-095|FDVCZEZ|2029.10.21')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('desktop-source-orders')),
            findsOneWidget);
        expect(
            find.byKey(const ValueKey('desktop-picked-board')), findsOneWidget);
        final sourceSize =
            t.getSize(find.byKey(const ValueKey('desktop-source-orders')));
        expect(sourceSize.width, lessThanOrEqualTo(640));
        expect(sourceSize.height, lessThanOrEqualTo(900));
        expect(find.byType(Dialog), findsNothing);
        expect(find.byKey(const ValueKey('desktop-source-quantity-2')),
            findsOneWidget);
        await shot('right-source-${width.toInt()}');
        await t.tap(find.widgetWithText(ListTile, 'JM-1002'));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('desktop-order-header-inline')),
            findsOneWidget);
        expect(t.getRect(left), initial);
        expect(find.byKey(const ValueKey('desktop-order-scope')), findsNothing);
        await shot('right-detail-${width.toInt()}');
        final items = await t.runAsync(() => db.select(db.orderItems).get());
        await t.runAsync(() => (db.update(db.orderItems)
              ..where((i) => i.id.equals(items!.first.id)))
            .write(const OrderItemsCompanion(isPicked: d.Value(true))));
        for (var i = 0; i < 15; i++) {
          await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)));
          await t.pump();
        }
        expect(find.byKey(const ValueKey('desktop-order-header-inline')),
            findsOneWidget);
        expect(
            find.descendant(
                of: find.byKey(const ValueKey('desktop-right-tab-picked-view')),
                matching: find.textContaining('16 箱')),
            findsOneWidget);
        await t
            .tap(find.byKey(const ValueKey('desktop-right-tab-unpicked-view')));
        await t.pumpAndSettle();
        expect(t.getRect(left), initial);
        print(
            'RIGHT_VERIFIED tabsInRight=true scrollPreserved=true picked=16boxes detailNotStolen=true sourceQuantity=true');
      }
      final error = t.takeException();
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      expect(fixed, true);
      expect(error, isNull);
    });
  }
}
