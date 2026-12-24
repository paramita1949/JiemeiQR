// ignore_for_file: avoid_print
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:printing/src/interface.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'desktop_order_labels_test.dart' show fixture;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

class TransactionPrintProbe extends PrintingPlatform {
  Printer? selected;
  bool called = false;
  @override
  Future<bool> layoutPdf(Printer? p, LayoutCallback cb, String n,
      PdfPageFormat f, bool d, bool settings, OutputType o, bool force) async {
    called = true;
    selected = p;
    return false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('transaction direct printer and failure', () async {
    final old = PrintingPlatform.instance;
    final p = TransactionPrintProbe();
    PrintingPlatform.instance = p;
    addTearDown(() => PrintingPlatform.instance = old);
    final result = await DesktopLabelServices().printBatch(
        const Printer(url: 'test://HPRT', name: 'HPRT R32P'),
        DesktopLabelBatch(
            order: const DesktopLabelOrder(
                id: 1, merchant: '华南RDC', waybill: '1719034', boxes: 2)),
        Uint8List(0));
    print('NATIVE_DIALOG=${p.called && p.selected == null}; RESULT=$result');
    expect(p.selected?.url, 'test://HPRT');
    expect(result, isFalse);
  });
  test('transaction default dimensions fonts and signed offsets', () {
    final l = DesktopLabelLayout.defaults;
    final page = DesktopLabelPage.fromJson(
            {...l.page.toJson(), 'leftHorizontalMm': -5, 'rightVerticalMm': 3})
        .toJson();
    print(
        'DEFAULT_MERCHANT=${l.fontSize("merchant")}; BOTTOM=${l.fontSize("number")}; LEFT_X=${page["leftHorizontalMm"]}; RIGHT_Y=${page["rightVerticalMm"]}; PAPER=${l.page.widthMm}x${l.page.heightMm}');
    expect(l.fontSize('merchant'), 18);
    expect(l.fontSize('number'), 11);
    expect(page['leftHorizontalMm'], -5);
    expect(page['rightVerticalMm'], 3);
  });
  testWidgets('transaction product selected defaults code on', (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: fixture(1000),
                services: DesktopLabelServices(
                    layoutStore: MemoryDesktopStore(),
                    listPrinters: () async => [],
                    readResume: (_) async => null)))));
    await t.pumpAndSettle();
    final dropdown = find.byKey(const ValueKey('label-product-all'));
    await t.ensureVisible(dropdown);
    await t.tap(dropdown);
    await t.pumpAndSettle();
    await t.tap(find.text('20148').last);
    await t.pumpAndSettle();
    final batch =
        t.widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview)).batch;
    print('PRODUCT_CODE_DEFAULT=${batch.showProductCode}');
    expect(batch.showProductCode, isTrue);
  });
  testWidgets('transaction label font families', (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 700,
                child: DesktopLabelPreview(
                    group: 0,
                    batch: DesktopLabelBatch(
                        order: const DesktopLabelOrder(
                            id: 1,
                            merchant: '华南RDC',
                            waybill: '1719034',
                            boxes: 2)))))));
    String? family(String value) =>
        t.widget<Text>(find.text(value).first).style?.fontFamily;
    print(
        'FONT_FAMILIES=${family("浙江洁美花露水库")},${family("华南RDC")},${family("宁波洁美")},${family("1719034")}');
    expect(family('浙江洁美花露水库'), 'Microsoft YaHei');
    expect(family('华南RDC'), 'Microsoft YaHei');
    expect(family('宁波洁美'), 'Microsoft YaHei');
    expect(family('1719034'), 'Microsoft YaHei');
  });
}
