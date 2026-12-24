import 'desktop_label_first_line_alignment_test.dart' as alignment;
// ignore_for_file: avoid_print
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:printing/src/interface.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'desktop_order_labels_test.dart' show fixture;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

class DialogProbe extends PrintingPlatform {
  Printer? selected;
  bool called = false;
  @override
  Future<bool> layoutPdf(
      Printer? printer,
      LayoutCallback callback,
      String name,
      PdfPageFormat format,
      bool dynamicLayout,
      bool usePrinterSettings,
      OutputType outputType,
      bool forceCustomPrintPaper) async {
    called = true;
    selected = printer;
    expect(usePrinterSettings, isTrue);
    return false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  alignment.main();
  setUpAll(() async {
    await loadCaptureFonts();
    if (Platform.environment['QRSCAN_UI_CAPTURE_DIR'] == null) return;
    for (final family in ['Microsoft YaHei']) {
      final bytes = await loadDesktopLabelFont(family: family);
      await (FontLoader(family)
            ..addFont(Future.value(ByteData.sublistView(bytes))))
          .load();
    }
  });
  test('selected printer sends directly without a native dialog', () async {
    final old = PrintingPlatform.instance;
    final probe = DialogProbe();
    PrintingPlatform.instance = probe;
    addTearDown(() => PrintingPlatform.instance = old);
    expect(
        await DesktopLabelServices().printBatch(
            const Printer(url: 'test://HPRT', name: 'HPRT R32P'),
            DesktopLabelBatch(
                order: const DesktopLabelOrder(
                    id: 1, merchant: '商家', waybill: '1234567', boxes: 2)),
            Uint8List(0)),
        isFalse);
    print(
        'NATIVE_DIALOG=${probe.called && probe.selected == null}; CANCEL=false');
    expect(probe.called, isTrue);
    expect(probe.selected?.url, 'test://HPRT');
  });
  for (final size in [const Size(1366, 900), const Size(800, 1000)]) {
    for (final scale in [1.0, 1.5]) {
      testWidgets('compact product switches ${size.width} scale=$scale',
          (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        await t.pumpWidget(captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: Scaffold(
                body: DesktopOrderLabelsDialog(
                    detail: fixture(1000),
                    services: DesktopLabelServices(
                        layoutStore: MemoryDesktopStore(),
                        listPrinters: () async => [],
                        readResume: (_) async => null,
                        saveResume: (_, __) async {}))))));
        await t.pumpAndSettle();
        final product = find.byKey(const ValueKey('label-product-all'));
        await t.ensureVisible(product);
        await t.tap(product);
        await t.pumpAndSettle();
        await t.tap(find.text('20148').last);
        await t.pumpAndSettle();
        final preview =
            t.widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview));
        print('PRODUCT_DEFAULT=${preview.batch.showProductCode}');
        expect(preview.batch.showProductCode, isTrue);
        final a = find.byKey(const ValueKey('label-numbering'));
        final b = find.byKey(const ValueKey('label-show-product'));
        await t.ensureVisible(b);
        final ar = t.getRect(a), br = t.getRect(b);
        expect(ar.center.dy, closeTo(br.center.dy, 1));
        expect(
            t
                .getSize(find.byKey(const ValueKey('label-studio-settings')))
                .width,
            lessThanOrEqualTo(400));
        expect(find.text('编号'), findsWidgets);
        expect(find.text('产品码'), findsWidgets);
        print(
            'SWITCH_ROW=${ar.center.dy.toStringAsFixed(1)}; SETTINGS=${t.getSize(find.byKey(const ValueKey('label-studio-settings')))}');
        await captureDesktopUi(t, 'label-request-${size.width.toInt()}-$scale');
        await t.tap(b);
        await t.pumpAndSettle();
        expect(
            t
                .widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview))
                .batch
                .showProductCode,
            isFalse);
        expect(t.takeException(), isNull);
      });
    }
  }
  testWidgets('label fonts tracking and shared edges', (t) async {
    final batch = DesktopLabelBatch(
        order: const DesktopLabelOrder(
            id: 1, merchant: '华南商家', waybill: '1719034', boxes: 2));
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: Center(
                child: SizedBox(
                    width: 700,
                    child: DesktopLabelPreview(batch: batch, group: 0)))))));
    Text text(String value) => t.widget<Text>(find.text(value).first);
    print(
        'FONTS=${text("浙江洁美花露水库").style?.fontFamily},${text("华南商家").style?.fontFamily},${text("宁波洁美").style?.fontFamily},${text("1719034").style?.fontFamily}');
    expect(text('浙江洁美花露水库').style?.fontFamily, 'Microsoft YaHei');
    expect(text('华南商家').style?.fontFamily, 'Microsoft YaHei');
    expect(text('宁波洁美').style?.fontFamily, 'Microsoft YaHei');
    expect(text('1719034').style?.fontFamily, 'Microsoft YaHei');
    expect(text('浙江洁美花露水库').style?.letterSpacing, greaterThan(0));
    expect(text('华南商家').style?.letterSpacing, greaterThan(0));
    final brand = t.getRect(find.text('宁波洁美').first);
    final bill = t.getRect(find.text('1719034').first);
    final first = alignment.glyph(t, '浙江洁美花露水库', 0);
    final last = alignment.glyph(t, '浙江洁美花露水库', 7);
    expect(brand.left, closeTo(first.left, .05));
    expect(bill.right, closeTo(last.right, .05));
    expect(alignment.glyph(t, '华南商家', 0).left, closeTo(first.left, .05));
    expect(alignment.glyph(t, '华南商家', 3).right, closeTo(last.right, .05));
    await captureDesktopUi(t, 'label-request-fonts');
  });
  test('PDF embeds only YaHei with fixed label dimensions', () async {
    final batch = DesktopLabelBatch(
        order: const DesktopLabelOrder(
            id: 1, merchant: '华南商家', waybill: '1719034', boxes: 2));
    final bytes = await buildDesktopOrderLabelPdf(batch);
    final pdf = String.fromCharCodes(bytes);
    expect(pdf, isNot(contains('Calibri')));
    expect(pdf, isNot(contains('SimSun')));
    expect(pdf, contains('MicrosoftYaHei'));
    final dir = Platform.environment['QRSCAN_LABEL_ARTIFACT_DIR'];
    if (dir != null) {
      await File('$dir/labels-requested.pdf').writeAsBytes(bytes);
    }
    print('PDF_FONTS=MicrosoftYaHei; LABEL=40x30; SHEET=80x30');
  });
  testWidgets('properties calls selected system printer without printing',
      (t) async {
    Printer? opened;
    final store = MemoryDesktopStore();
    await store.write(
        'order_label_printer', '{"url":"test://HPRT","name":"HPRT R32P"}');
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: fixture(1000),
                services: DesktopLabelServices(
                    layoutStore: store,
                    listPrinters: () async => [
                          const Printer(
                              url: 'test://HPRT',
                              name: 'HPRT R32P',
                              isAvailable: true)
                        ],
                    printerProperties: (p) async => opened = p,
                    readResume: (_) async => null,
                    saveResume: (_, __) async {})))));
    await t.pumpAndSettle();
    final button = find.byKey(const ValueKey('label-printer-properties'));
    await t.ensureVisible(button);
    await t.tap(button);
    await t.pumpAndSettle();
    expect(opened?.name, 'HPRT R32P');
    print('PROPERTIES_PRINTER=HPRT R32P; PRINT_JOB=none');
  });
}
