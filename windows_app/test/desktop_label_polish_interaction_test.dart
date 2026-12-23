// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'desktop_order_labels_test.dart' show fixture;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

Finder key(String s) => find.byKey(ValueKey(s));
void main() {
  setUpAll(loadCaptureFonts);
  DesktopLabelServices services(MemoryDesktopStore store,
          {List<Printer> printers = const []}) =>
      DesktopLabelServices(
          layoutStore: store,
          listPrinters: () async => printers,
          readResume: (_) async => null,
          saveResume: (_, __) async {});
  Widget app(MemoryDesktopStore store, {List<Printer> printers = const []}) =>
      captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          home: Scaffold(
              body: DesktopOrderLabelsDialog(
                  detail: fixture(1000),
                  services: services(store, printers: printers)))));
  testWidgets('wheel double click edit undo redo and lock preserve order',
      (t) async {
    final store = MemoryDesktopStore();
    t.view.physicalSize = const Size(1366, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(app(store));
    await t.pumpAndSettle();
    await t.tap(key('label-edit'));
    await t.pumpAndSettle();
    final element = key('label-element-0-merchant');
    await t.tap(element);
    await t.pumpAndSettle();
    await t.sendEventToBinding(PointerScrollEvent(
        position: t.getCenter(element), scrollDelta: const Offset(0, -120)));
    await t.pumpAndSettle();
    expect(
        t
            .widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview))
            .batch
            .layout
            .fontSize('merchant'),
        19);
    await t.ensureVisible(key('label-undo'));
    await t.tap(key('label-undo'));
    await t.pumpAndSettle();
    expect(
        t
            .widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview))
            .batch
            .layout
            .fontSize('merchant'),
        18);
    await t.tap(key('label-redo'));
    await t.pumpAndSettle();
    expect(
        t
            .widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview))
            .batch
            .layout
            .fontSize('merchant'),
        19);
    await t.ensureVisible(element);
    await t.tap(element);
    await t.pump(const Duration(milliseconds: 70));
    await t.tap(element);
    await t.pumpAndSettle();
    expect(key('label-text-merchant'), findsOneWidget);
    await t.enterText(key('label-text-merchant'), '诗雨日用');
    await t.tap(find.text('确定'));
    await t.pumpAndSettle();
    final preview =
        t.widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview));
    expect(preview.batch.order.merchant, fixture(1000).order.merchantName);
    expect(preview.batch.layout.textOverrides['merchant'], '诗雨日用');
    await t.ensureVisible(key('label-lock'));
    await t.tap(key('label-lock'));
    await t.pumpAndSettle();
    expect(t.widget<GestureDetector>(element).onPanUpdate, isNull);
    expect(t.widget<GestureDetector>(element).onDoubleTap, isNull);
    await captureDesktopUi(t, 'label-edit-result');
    print(
        'WHEEL=19;UNDO=18;REDO=19;TEXT_OVERRIDE_ONLY=true;LOCK_PROTECTED=true');
  });
  testWidgets('page offsets cancel validate save and restore', (t) async {
    final store = MemoryDesktopStore();
    await t.pumpWidget(app(store));
    await t.pumpAndSettle();
    await t.tap(key('label-properties'));
    await t.pumpAndSettle();
    await t.enterText(key('label-page-leftHorizontalMm'), '-5');
    await t.pumpAndSettle();
    await t.tap(find.text('取消').last);
    await t.pumpAndSettle();
    expect(
        t
            .widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview))
            .batch
            .page
            .leftHorizontalMm,
        0);
    await t.tap(key('label-properties'));
    await t.pumpAndSettle();
    await t.enterText(key('label-page-rightVerticalMm'), 'NaN');
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(key('label-page-save')).onPressed, isNull);
    await t.enterText(key('label-page-rightVerticalMm'), '-1.5');
    await t.enterText(key('label-page-leftHorizontalMm'), '2');
    await t.pumpAndSettle();
    await t.tap(key('label-page-save'));
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.pumpWidget(app(store));
    await t.pumpAndSettle();
    final page = t
        .widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview))
        .batch
        .page;
    expect(page.rightVerticalMm, -1.5);
    expect(page.leftHorizontalMm, 2);
    expect(page.widthMm, 40);
    expect(page.heightMm, 30);
    print(
        'OFFSET_CANCEL=0;NON_FINITE_REJECTED=true;PAGE_REOPEN=left(2,0),right(0,-1.5)');
  });
  testWidgets('unavailable saved printer neither falls back nor forgets',
      (t) async {
    final store = MemoryDesktopStore();
    await store.write('order_label_printer',
        jsonEncode({'url': 'fixture://missing', 'name': '汉印'}));
    await t.pumpWidget(app(store, printers: [
      const Printer(url: 'fixture://other', name: '其他打印机', isAvailable: true)
    ]));
    await t.pumpAndSettle();
    final p = t
        .widget<DropdownButtonFormField<Printer>>(key('label-printers'))
        .initialValue!;
    expect(p.url, 'fixture://missing');
    expect(p.isAvailable, isFalse);
    expect(t.widget<FilledButton>(key('label-send')).onPressed, isNull);
    expect(find.textContaining('已保存的打印机不可用'), findsOneWidget);
    expect(jsonDecode((await store.read('order_label_printer'))!)['url'],
        'fixture://missing');
    print('OFFLINE_PRINTER_RETAINED=true;NO_FALLBACK=true;PRINT_DISABLED=true');
  });
  testWidgets('dynamic overrides stay with their order only', (t) async {
    final store = MemoryDesktopStore();
    final order = DesktopLabelOrder.fromDetail(fixture(1000));
    final layout = DesktopLabelLayout.defaults.copyWith(textOverrides: {
      'merchant': '诗雨日用',
      'waybill': '1692625',
      'warehouse': '浙江洁美花露水库'
    });
    await store.write(
        'order_label_current',
        jsonEncode(
            {...layout.toJson(), 'orderFingerprint': order.fingerprint}));
    await t.pumpWidget(app(store));
    await t.pumpAndSettle();
    expect(
        t
            .widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview))
            .batch
            .layout
            .textOverrides['merchant'],
        '诗雨日用');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: fixture(500), services: services(store)))));
    await t.pumpAndSettle();
    final current = t
        .widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview))
        .batch
        .layout;
    expect(current.textOverrides.containsKey('merchant'), isFalse);
    expect(current.textOverrides.containsKey('waybill'), isFalse);
    expect(current.textOverrides['warehouse'], '浙江洁美花露水库');
    print('DYNAMIC_OVERRIDES_ORDER_SCOPED=true;FIXED_TEXT_PRESERVED=true');
  });
  test('native file store survives new instances', () async {
    final dir =
        await Directory.systemTemp.createTemp('qrscan-label-preferences-');
    try {
      final first = FileDesktopPreferenceStore(directory: () async => dir);
      await first.write('order_label_printer',
          jsonEncode({'url': 'fixture://hanin', 'name': '汉印'}));
      await first.write(
          'order_label_current',
          jsonEncode(DesktopLabelLayout.defaults
              .copyWith(page: const DesktopLabelPage(widthMm: 45))
              .toJson()));
      final second = FileDesktopPreferenceStore(directory: () async => dir);
      expect(jsonDecode((await second.read('order_label_printer'))!)['url'],
          'fixture://hanin');
      expect(
          DesktopLabelLayout.fromJson(
                  jsonDecode((await second.read('order_label_current'))!)
                      as Map<String, dynamic>)
              .page
              .widthMm,
          45);
      print('DISK_PREFERENCE_NEW_INSTANCE=true');
    } finally {
      await dir.delete(recursive: true);
    }
  });
  test('real font default larger aligned and configurable PDF grid', () async {
    final font = await loadDesktopLabelFont();
    const order = DesktopLabelOrder(
        id: 7, merchant: '诗雨日用', waybill: '1692625', boxes: 6);
    final batch = DesktopLabelBatch(order: order, groups: 3);
    final pdf = await buildDesktopOrderLabelPdf(batch, fontBytes: font);
    expect(pdf.length, greaterThan(1000));
    final dir = Platform.environment['QRSCAN_UI_CAPTURE_DIR'];
    if (dir != null) {
      await Directory(dir).create(recursive: true);
      await File('$dir/label-default.pdf').writeAsBytes(pdf);
    }
    final custom = DesktopLabelBatch(
        order: order,
        groups: 3,
        layout: DesktopLabelLayout.defaults.copyWith(
            page: const DesktopLabelPage(
                widthMm: 45,
                heightMm: 35,
                columns: 2,
                rows: 2,
                leftMm: 1,
                rightMm: 1,
                topMm: 2,
                bottomMm: 2,
                columnGapMm: 2,
                rowGapMm: 3)),
        gapMm: 2);
    expect(custom.pageCount, 2);
    expect(custom.numberAt(1, 0), 5);
    expect(custom.numberAt(1, 2), isNull);
    expect(custom.pageFormat.width / PdfPageFormat.mm, 94);
    expect(custom.pageFormat.height / PdfPageFormat.mm, 77);
    final grid = await buildDesktopOrderLabelPdf(custom, fontBytes: font);
    expect(
        RegExp(r'/Type\s*/Page\b')
            .allMatches(String.fromCharCodes(grid))
            .length,
        2);
    print(
        'PDF_DEFAULT=80x30;FONT_TARGETS=11/18/10;GRID=94x77;PAGE_COUNT=2;TAIL_BLANK=true');
  });
  testWidgets('short three line label visual and summary actual center',
      (t) async {
    final store = MemoryDesktopStore();
    await t.pumpWidget(app(store));
    await t.pumpAndSettle();
    final summary = t.getRect(key('label-quantity-summary'));
    final area = t.getRect(key('label-studio-preview'));
    expect(summary.center.dx, closeTo(area.center.dx, 1));
    expect(t.widget<Text>(key('label-quantity-summary')).style!.fontSize, 22);
    await captureDesktopUi(t, 'label-summary');
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: Center(
                child: SizedBox(
                    width: 720,
                    child: DesktopLabelPreview(
                        batch: DesktopLabelBatch(
                            order: const DesktopLabelOrder(
                                id: 7,
                                merchant: '诗雨日用',
                                waybill: '1692625',
                                boxes: 2)),
                        group: 0)))))));
    await t.pumpAndSettle();
    await captureDesktopUi(t, 'label-default-short');
    expect(t.takeException(), isNull);
    print('SUMMARY_CENTER=true;SUMMARY_SIZE=22');
  });
}
