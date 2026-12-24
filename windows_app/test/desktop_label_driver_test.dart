import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:printing/src/interface.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';

class DriverProbe extends PrintingPlatform {
  final List<Printer?> printers = [];
  final List<PdfPageFormat> formats = [];
  final List<Uint8List> documents = [];
  bool completed = true;
  @override
  Future<bool> layoutPdf(
      Printer? printer,
      LayoutCallback onLayout,
      String name,
      PdfPageFormat format,
      bool dynamicLayout,
      bool usePrinterSettings,
      OutputType outputType,
      bool forceCustomPrintPaper) async {
    printers.add(printer);
    expect(usePrinterSettings, isTrue);
    if (!completed) return false;
    for (final effective in formats) {
      documents.add(await onLayout(effective));
    }
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

DesktopLabelBatch batch({double gap = 0}) => DesktopLabelBatch(
    order: const DesktopLabelOrder(
        id: 7, merchant: '华南RDC', waybill: '1719034', boxes: 5),
    groups: 3,
    gapMm: gap);
PdfPageFormat paper(double w, double h) =>
    PdfPageFormat(w * PdfPageFormat.mm, h * PdfPageFormat.mm, marginAll: 0);

void expectLabelPages(Uint8List bytes, {double gap = 0}) {
  final text = String.fromCharCodes(bytes);
  expect(RegExp(r'/Type\s*/Page\b').allMatches(text).length, 3);
  final boxes = RegExp(r'/MediaBox\s*\[([^\]]+)\]').allMatches(text);
  expect(boxes.length, 3);
  for (final box in boxes) {
    final values =
        box[1]!.trim().split(RegExp(r'\s+')).map(double.parse).toList();
    expect(values[2] - values[0], closeTo((80 + gap) * PdfPageFormat.mm, .001));
    expect(values[3] - values[1], closeTo(30 * PdfPageFormat.mm, .001));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('simplification: printer paper and direction never change label pages',
      () async {
    final font = await loadDesktopLabelFont();
    final probe = DriverProbe()..formats.addAll([paper(80, 60), paper(60, 80)]);
    final old = PrintingPlatform.instance;
    PrintingPlatform.instance = probe;
    addTearDown(() => PrintingPlatform.instance = old);
    final observed = <PdfPageFormat>[];
    expect(
        await DesktopLabelServices().printBatch(
            const Printer(url: 'test://R32P', name: 'R32P'), batch(), font,
            onFormat: observed.add),
        isTrue);
    expect(probe.printers.single?.url, 'test://R32P');
    expect(observed, probe.formats);
    expect(probe.documents.length, 2);
    for (var i = 0; i < probe.documents.length; i++) {
      expectLabelPages(probe.documents[i]);
      final dir = Platform.environment['QRSCAN_LABEL_ARTIFACT_DIR'];
      if (dir != null) {
        await File('$dir/labels-simple-${i == 0 ? '80x60' : '60x80'}.pdf')
            .writeAsBytes(probe.documents[i]);
      }
    }
  });
  test('simplification: print head margins are printer configuration only',
      () async {
    final font = await loadDesktopLabelFont();
    for (final format in [
      const PdfPageFormat(80 * PdfPageFormat.mm, 60 * PdfPageFormat.mm,
          marginLeft: 20 * PdfPageFormat.mm,
          marginRight: 20 * PdfPageFormat.mm),
      paper(40, 30),
      paper(double.infinity, 60)
    ]) {
      expectLabelPages(await buildDesktopOrderLabelPdf(batch(),
          fontBytes: font, printerFormat: format));
    }
  });
  test('column gap persists as physical spacing, not a scaling factor',
      () async {
    final layout = DesktopLabelLayout(
        name: 'gap',
        elements: DesktopLabelLayout.defaults.elements,
        footerGrouped: true,
        columnGapMm: 3);
    expect(DesktopLabelLayout.fromJson(layout.toJson()).columnGapMm, 3);
    final doc = await buildDesktopOrderLabelPdf(batch(gap: 3),
        fontBytes: await loadDesktopLabelFont(), printerFormat: paper(80, 60));
    expectLabelPages(doc, gap: 3);
    final dir = Platform.environment['QRSCAN_LABEL_ARTIFACT_DIR'];
    if (dir != null) await File('$dir/labels-simple-gap.pdf').writeAsBytes(doc);
    expect(
        () => DesktopLabelLayout.fromJson(
            {...layout.toJson(), 'columnGapMm': -1}),
        throwsFormatException);
  });
  test(
      'system default sends directly with driver settings; failure builds no PDF',
      () async {
    final probe = DriverProbe()..completed = false;
    final old = PrintingPlatform.instance;
    PrintingPlatform.instance = probe;
    addTearDown(() => PrintingPlatform.instance = old);
    expect(
        await DesktopLabelServices(
            listPrinters: () async => [
                  const Printer(
                      url: 'test://DEFAULT', name: 'Default', isDefault: true)
                ]).printBatch(
            const Printer(url: '', name: '系统打印对话框'), batch(), Uint8List(0)),
        isFalse);
    expect(probe.printers.single?.url, 'test://DEFAULT');
    expect(probe.documents, isEmpty);
  });
}
