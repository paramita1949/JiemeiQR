import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';

OrderDetail fixture(int boxes) {
  final date = DateTime(2026, 12, 22);
  return OrderDetail(
    order: Order(
        id: 7,
        waybillNo: 'JM202612220001',
        merchantName: '宁波市鄞州区洁美日用品商贸有限公司配送中心',
        orderDate: date,
        status: OrderStatus.pending,
        isUrgent: false,
        createdAt: date),
    lines: [
      OrderDetailLine(
          item: OrderItem(
              id: 1,
              orderId: 7,
              productId: 1,
              batchId: 1,
              boxes: boxes,
              boxesPerBoard: 40,
              piecesPerBox: 12,
              isPicked: false,
              isException: false,
              createdAt: date),
          product: Product(
              id: 1,
              code: '20148',
              name: '六神花露水',
              boxesPerBoard: 40,
              piecesPerBox: 12,
              createdAt: date),
          batch: BatchRecord(
              id: 1,
              productId: 1,
              actualBatch: 'A',
              dateBatch: '2026.12.22',
              initialBoxes: boxes,
              frozenBoxes: 0,
              boxesPerBoard: 40,
              locationImages: '[]',
              hasShipped: false,
              tsRequired: false,
              createdAt: date),
          availableAfterReserveBoxes: 0)
    ],
  );
}

void main() {
  test('1000 boxes are 1000 labels / 500 groups; batches are lazy', () {
    final order = DesktopLabelOrder.fromDetail(fixture(1000));
    expect(order.boxes, 1000);
    expect(order.totalGroups, 500);
    final batch = DesktopLabelBatch(order: order, groups: 100);
    expect(batch.labelCount, 200);
    expect(batch.groupAt(0), (1, 2));
    expect(batch.groupAt(99), (199, 200));
    expect(batch.nextNumber, 201);
    expect(() => DesktopLabelBatch(order: order, groups: 500),
        throwsArgumentError);
  });

  test('odd last right is blank; batch continuation does not duplicate', () {
    final order = DesktopLabelOrder.fromDetail(fixture(5));
    var batch = DesktopLabelBatch(order: order, groups: 1);
    expect(batch.groupAt(0), (1, 2));
    batch = DesktopLabelBatch(
        order: order, groups: 1, startNumber: batch.nextNumber);
    expect(batch.groupAt(0), (3, 4));
    batch = DesktopLabelBatch(
        order: order,
        groups: 1,
        startNumber: batch.nextNumber,
        continuousNumbering: false);
    expect(batch.groupAt(0), (5, null));
    expect(batch.labelCount, 1);
    expect(batch.nextNumber, 6);
    expect(order.totalGroups, 3);
    expect(() => DesktopLabelBatch(order: order, startNumber: 6),
        throwsArgumentError);
    expect(
        () => DesktopLabelBatch(order: order, groups: 0), throwsArgumentError);
    expect(() => DesktopLabelBatch(order: order, gapMm: double.nan),
        throwsArgumentError);
  });

  test('merchant, waybill and boxes come from real OrderDetail DAO', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '20148', name: '花露水', boxesPerBoard: 40, piecesPerBox: 12));
    final batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'A',
        dateBatch: '2026.12.22',
        initialBoxes: 1000,
        boxesPerBoard: 40));
    final dao = OrderDao(db);
    final id = await dao.createOrder(
        waybillNo: 'DAO123456789',
        merchantName: '数据库商家',
        orderDate: DateTime(2026, 12, 22));
    for (final boxes in [600, 400]) {
      await dao.addOrderItem(
          orderId: id,
          productId: product,
          batchId: batch,
          boxes: boxes,
          boxesPerBoard: 40,
          piecesPerBox: 12);
    }
    final order = DesktopLabelOrder.fromDetail(await dao.orderDetail(id));
    expect(order.merchant, '数据库商家');
    expect(order.waybill, 'DAO123456789');
    expect(order.boxes, 1000);
  });

  test('real local YaHei PDF: physical size, bounded preview and blank right',
      () async {
    final font = await loadDesktopLabelFont();
    expect(String.fromCharCodes(font.take(4)), isNot('ttcf'));
    final batch = DesktopLabelBatch(
        order: DesktopLabelOrder.fromDetail(fixture(5)), groups: 3, gapMm: 3);
    final pdf = await buildDesktopOrderLabelPdf(batch, fontBytes: font);
    final preview = await buildDesktopOrderLabelPdf(batch,
        fontBytes: font, previewGroup: 2);
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    final text = String.fromCharCodes(pdf);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(text).length, 3);
    expect(
        RegExp(r'/Type\s*/Page\b')
            .allMatches(String.fromCharCodes(preview))
            .length,
        1);
    expect(batch.pageFormat.width, closeTo(83 * PdfPageFormat.mm, .001));
    expect(batch.pageFormat.height, closeTo(30 * PdfPageFormat.mm, .001));
    final output = Platform.environment['QRSCAN_LABEL_ARTIFACT_DIR'];
    if (output != null) {
      await File('$output/labels-5-boxes.pdf').writeAsBytes(pdf);
      await File('$output/labels-last-group.pdf').writeAsBytes(preview);
    }
  });

  test('long Chinese PDF remains complete; empty identity refuses export',
      () async {
    final font = await loadDesktopLabelFont();
    final order = DesktopLabelOrder(
        id: 9,
        boxes: 1,
        merchant: List.filled(5, '商家名称配送中心').join(),
        waybill: 'JM202612220001');
    final pdf = await buildDesktopOrderLabelPdf(DesktopLabelBatch(order: order),
        fontBytes: font);
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    final output = Platform.environment['QRSCAN_LABEL_ARTIFACT_DIR'];
    if (output != null) {
      await File('$output/labels-long-chinese.pdf').writeAsBytes(pdf);
    }
    await expectLater(
        buildDesktopOrderLabelPdf(
            DesktopLabelBatch(
                order: DesktopLabelOrder(
                    id: 11,
                    boxes: 1,
                    merchant: List.filled(8, '商家名称配送中心').join(),
                    waybill: List.filled(4, '1234567890').join())),
            fontBytes: font),
        throwsStateError);
    await expectLater(
        buildDesktopOrderLabelPdf(
            DesktopLabelBatch(
                order: const DesktopLabelOrder(
                    id: 10, boxes: 1, merchant: '', waybill: 'A')),
            fontBytes: font),
        throwsStateError);
  });

  Future<void> mount(WidgetTester t,
      {int boxes = 1000,
      double width = 800,
      double height = 768,
      double scale = 1,
      Future<bool> Function(Printer, Uint8List, PdfPageFormat)? printPdf,
      Future<void> Function(DesktopLabelOrder, int)? save,
      Future<int?> Function(DesktopLabelOrder)? read,
      Future<void> Function(Uint8List)? exportPdf}) async {
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
        builder: (c, w) => MediaQuery(
            data:
                MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
            child: w!),
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: fixture(boxes),
                services: DesktopLabelServices(
                    listPrinters: () async => [
                          const Printer(
                              url: 'test://never-real',
                              name: '测试打印机',
                              isAvailable: true)
                        ],
                    printPdf: printPdf ??
                        (_, __, ___) async =>
                            throw StateError('Unexpected print call'),
                    fontLoader: () async => Uint8List(0),
                    pdfBuilder: (batch, font) async =>
                        Uint8List.fromList([37, 80, 68, 70]),
                    readResume: read ?? (_) async => null,
                    saveResume: save ?? (_, __) async {},
                    exportPdf: exportPdf ?? (_) async {})))));
    await t.pumpAndSettle();
  }

  Future<void> reveal(WidgetTester t, String key) async {
    await t.ensureVisible(find.byKey(ValueKey(key)));
    await t.pumpAndSettle();
  }

  Future<void> prepare(WidgetTester t) async {
    await reveal(t, 'label-printers');
    await t.tap(find.byKey(const ValueKey('label-printers')));
    await t.pumpAndSettle();
    await t.tap(find.text('测试打印机').last);
    await t.pumpAndSettle();
    await reveal(t, 'label-confirm-settings');
    await t.tap(find.byKey(const ValueKey('label-confirm-settings')));
    await t.pumpAndSettle();
  }

  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('bounded preview width $width scale $scale', (t) async {
        await mount(t, width: width, scale: scale);
        expect(find.text('箱数 1000 · 标签数 1000 · 总组数 500'), findsOneWidget);
        expect(t.getSize(find.byKey(const ValueKey('order-label-panel'))).width,
            lessThanOrEqualTo(560));
        expect(find.byType(DesktopLabelPreview), findsOneWidget);
        expect(find.text('浙江洁美花露水库'), findsNWidgets(2));
        expect(find.text('JM202612220001'), findsNWidgets(2));
        await t.enterText(find.byKey(const ValueKey('label-groups')), '10');
        await t.pumpAndSettle();
        await reveal(t, 'label-next-preview');
        await t.tap(find.byKey(const ValueKey('label-next-preview')));
        await t.pumpAndSettle();
        expect(find.text('第 2 / 10 组'), findsOneWidget);
        expect(find.text('浙江洁美花露水库'), findsNWidgets(2));
        expect(t.takeException(), isNull);
      });
    }
  }

  testWidgets('600px high / 1.5 scale keeps odd blank and parameters on reflow',
      (t) async {
    await mount(t, boxes: 5, width: 800, height: 600, scale: 1.5);
    await t.enterText(find.byKey(const ValueKey('label-start')), '5');
    await t.pumpAndSettle();
    expect(find.text('浙江洁美花露水库'), findsOneWidget);
    expect(find.text('本次 1组 / 1张 · 接续编号 6'), findsOneWidget);
    t.view.physicalSize = const Size(1920, 600);
    await t.pumpAndSettle();
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('label-start')))
            .controller!
            .text,
        '5');
    await reveal(t, 'label-export');
    expect(t.getRect(find.byKey(const ValueKey('label-export'))).bottom,
        lessThanOrEqualTo(600));
    expect(t.takeException(), isNull);
  });

  testWidgets('before confirmation blocked; cancel second dialog never prints',
      (t) async {
    var calls = 0;
    await mount(t, printPdf: (_, __, ___) async {
      calls++;
      return true;
    });
    final send = find.byKey(const ValueKey('label-send'));
    expect(t.widget<FilledButton>(send).onPressed, isNull);
    await prepare(t);
    await reveal(t, 'label-send');
    await t.tap(send);
    // The pending confirmation deliberately keeps an animated busy indicator.
    await t.pump(const Duration(milliseconds: 350));
    expect(find.text('再次确认发送'), findsOneWidget);
    expect(calls, 0);
    await t.tap(find.text('取消发送'));
    await t.pumpAndSettle();
    expect(calls, 0);
    await t.enterText(find.byKey(const ValueKey('label-gap')), '2');
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(send).onPressed, isNull);
  });

  testWidgets('failed print retries unchanged; only success persists next',
      (t) async {
    var attempts = 0;
    final saved = <int>[];
    await mount(t,
        boxes: 5,
        printPdf: (_, __, format) async {
          expect(format.width, closeTo(80 * PdfPageFormat.mm, .001));
          return ++attempts > 1;
        },
        save: (_, next) async => saved.add(next));
    await prepare(t);
    for (var attempt = 0; attempt < 2; attempt++) {
      await reveal(t, 'label-send');
      await t.tap(find.byKey(const ValueKey('label-send')));
      await t.pump(const Duration(milliseconds: 350));
      await t.tap(find.text('确认发送到打印机'));
      await t.pumpAndSettle();
      if (attempt == 0) {
        expect(saved, isEmpty);
        expect(
            t
                .widget<TextField>(find.byKey(const ValueKey('label-start')))
                .controller!
                .text,
            '1');
      }
    }
    expect(saved, [3]);
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('label-start')))
            .controller!
            .text,
        '3');
    expect(attempts, 2);
  });

  testWidgets('resume restored; export never advances or prints; limit guards',
      (t) async {
    var exports = 0;
    await mount(t,
        read: (_) async => 201,
        exportPdf: (_) async {
          exports++;
        });
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('label-start')))
            .controller!
            .text,
        '201');
    await reveal(t, 'label-export');
    await t.tap(find.byKey(const ValueKey('label-export')));
    await t.pumpAndSettle();
    expect(exports, 1);
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('label-start')))
            .controller!
            .text,
        '201');
    await t.enterText(find.byKey(const ValueKey('label-groups')), '101');
    await t.pumpAndSettle();
    expect(
        t
            .widget<FilledButton>(find.byKey(const ValueKey('label-send')))
            .onPressed,
        isNull);
    expect(
        t
            .widget<OutlinedButton>(find.byKey(const ValueKey('label-export')))
            .onPressed,
        isNull);
  });
}
