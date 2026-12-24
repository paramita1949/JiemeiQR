// ignore_for_file: avoid_print
import 'dart:typed_data';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:printing/src/interface.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'desktop_monthly_report_test.dart' show seed;

class PrintTransactionProbe extends PrintingPlatform {
  Printer? selected;
  bool? driverSettings;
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
    selected = printer;
    driverSettings = usePrinterSettings;
    return false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('observe same input print route and label fonts', () async {
    final old = PrintingPlatform.instance;
    final probe = PrintTransactionProbe();
    PrintingPlatform.instance = probe;
    addTearDown(() => PrintingPlatform.instance = old);
    final result = await DesktopLabelServices().printBatch(
        const Printer(url: 'test://HPRT', name: 'HPRT R32P'),
        DesktopLabelBatch(
            order: const DesktopLabelOrder(
                id: 1, merchant: '商家', waybill: '1234567', boxes: 2)),
        Uint8List(0));
    print(
        'PRINTER=${probe.selected?.url ?? "dialog"};DRIVER_SETTINGS=${probe.driverSettings};RESULT=$result');
    print('FONTS=${[
      'warehouse',
      'merchant',
      'brand',
      'waybill',
      'product',
      'number'
    ].map(desktopLabelFontFamily).join(",")}');
    expect(result, isFalse);
    expect(probe.driverSettings, isTrue);
  });
  testWidgets('observe monthly scrollbar with same seeded month', (t) async {
    t.view.physicalSize = const Size(1024, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await seed(db);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopMonthlyReport(
                database: db,
                initialMonth: DateTime(2026, 7),
                onOpenOrder: (_) {}))));
    await t.pumpAndSettle();
    final finder = find.byWidgetPredicate((w) =>
        w is Scrollbar &&
        w.scrollbarOrientation == ScrollbarOrientation.bottom);
    final bar = t.widget<Scrollbar>(finder);
    print(
        'MONTHLY_THICKNESS=${bar.thickness};TRACK_HEIGHT=${t.getSize(finder).height}');
    expect(bar.interactive, isTrue);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
