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
    expect(dynamicLayout, isTrue);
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
      'driver 80x60 retained without scaling single labels; 60x80 row turns once',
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
    expect(probe.printers.single!.url, 'test://R32P');
    expect(observed, probe.formats);
    final a = DesktopLabelPrintGeometry.forPrinter(batch(), probe.formats[0]);
    final b = DesktopLabelPrintGeometry.forPrinter(batch(), probe.formats[1]);
    expect(a.quarterTurns, 0);
    expect(a.left, closeTo(0, .01));
    expect(a.top, 0);
    expect(b.quarterTurns, 1);
    expect(b.left, closeTo(15 * PdfPageFormat.mm, .01));
    for (var i = 0; i < probe.documents.length; i++) {
      final pdf = probe.documents[i];
      expect(
          RegExp(r'/Type\s*/Page\b')
              .allMatches(String.fromCharCodes(pdf))
              .length,
          3);
      final dir = Platform.environment['QRSCAN_LABEL_ARTIFACT_DIR'];
      if (dir != null) {
        await File('$dir/labels-driver-${i == 0 ? '80x60' : '60x80'}.pdf')
            .writeAsBytes(pdf);
      }
    }
  });
  test('column gap persists with scheme and never becomes a scaling factor',
      () async {
    final layout = DesktopLabelLayout(
        name: 'gap',
        elements: DesktopLabelLayout.defaults.elements,
        footerGrouped: true,
        columnGapMm: 3);
    expect(DesktopLabelLayout.fromJson(layout.toJson()).columnGapMm, 3);
    final doc = await buildDesktopOrderLabelPdf(batch(gap: 3),
        fontBytes: await loadDesktopLabelFont(), printerFormat: paper(83, 60));
    final dir = Platform.environment['QRSCAN_LABEL_ARTIFACT_DIR'];
    if (dir != null) await File('$dir/labels-driver-gap.pdf').writeAsBytes(doc);
    expect(
        DesktopLabelPrintGeometry.forPrinter(batch(gap: 3), paper(83, 60))
            .quarterTurns,
        0);
    expect(
        () =>
            DesktopLabelPrintGeometry.forPrinter(batch(gap: 3), paper(80, 60)),
        throwsStateError);
    expect(
        () => DesktopLabelLayout.fromJson(
            {...layout.toJson(), 'columnGapMm': -1}),
        throwsFormatException);
  });
  test(
      'printable margins honoured; undersized, infinite and zero paper refused',
      () {
    const f = PdfPageFormat(84 * PdfPageFormat.mm, 60 * PdfPageFormat.mm,
        marginLeft: 2 * PdfPageFormat.mm,
        marginRight: 2 * PdfPageFormat.mm,
        marginTop: PdfPageFormat.mm);
    final g = DesktopLabelPrintGeometry.forPrinter(batch(), f);
    expect(g.left, closeTo(2 * PdfPageFormat.mm, .01));
    expect(g.top, PdfPageFormat.mm);
    for (final f in [
      paper(40, 30),
      paper(72, 60),
      paper(double.infinity, 60)
    ]) {
      expect(() => DesktopLabelPrintGeometry.forPrinter(batch(), f),
          throwsStateError);
    }
    expect(() => paper(0, 60), throwsAssertionError);
  });
  test('native dialog route uses driver settings; cancel builds no PDF',
      () async {
    final probe = DriverProbe()..completed = false;
    final old = PrintingPlatform.instance;
    PrintingPlatform.instance = probe;
    addTearDown(() => PrintingPlatform.instance = old);
    expect(
        await DesktopLabelServices().printBatch(
            const Printer(url: '', name: '系统打印对话框'), batch(), Uint8List(0)),
        isFalse);
    expect(probe.printers.single, isNull);
    expect(probe.documents, isEmpty);
  });
}
