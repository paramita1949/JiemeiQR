// ignore_for_file: avoid_print
import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:printing/printing.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'desktop_order_labels_test.dart' show fixture;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  test('order prints remaining labels immediately using saved properties',
      () async {
    final store = MemoryDesktopStore();
    await store.write(
        'order_label_printer', '{"url":"test://LABEL","name":"标签机"}');
    await store.write(
        'order_label_current',
        jsonEncode(
            {...DesktopLabelLayout.defaults.toJson(), 'columnGapMm': 3}));
    final jobs = <DesktopLabelBatch>[];
    final resumes = <int>[];
    final services = DesktopLabelServices(
        layoutStore: store,
        listPrinters: () async => [const Printer(url: 'test://LABEL')],
        readResume: (order) async {
          expect(order.productCode, isNull);
          return 3;
        },
        saveResume: (_, next) async => resumes.add(next),
        fontLoader: () async => Uint8List(0),
        nativePrint: (printer, callback, format) async {
          expect(printer.url, 'test://LABEL');
          return true;
        },
        printPdf: (printer, bytes, format) async => true,
        pdfBuilder: (batch, font) async {
          jobs.add(batch);
          return Uint8List(0);
        });
    expect(await services.printOrder(fixture(5)), contains('已发送'));
    expect(jobs.single.startNumber, 3);
    expect(jobs.single.groups, 2);
    expect(jobs.single.labelCount, 3);
    expect(jobs.single.showProductCode, isFalse);
    expect(jobs.single.gapMm, 3);
    expect(resumes, [6]);
    print('DIRECT_ORDER=3_LABELS;START=3;NEXT=6;SAVED_GAP=3');
  });
  test('missing saved printer never silently uses a different device',
      () async {
    final store = MemoryDesktopStore();
    await store.write('order_label_printer', '{"url":"missing","name":"旧设备"}');
    var sent = false;
    final services = DesktopLabelServices(
        layoutStore: store,
        listPrinters: () async =>
            [const Printer(url: 'other', isDefault: true)],
        printPdf: (printer, bytes, format) async {
          sent = true;
          return true;
        });
    await expectLater(services.printOrder(fixture(5)), throwsStateError);
    expect(sent, isFalse);
  });
  test('no saved printer uses the available system default', () async {
    final services = DesktopLabelServices(
        layoutStore: MemoryDesktopStore(),
        listPrinters: () async =>
            [const Printer(url: 'default', isDefault: true)],
        readResume: (_) async => null,
        saveResume: (order, next) async {},
        fontLoader: () async => Uint8List(0),
        pdfBuilder: (order, next) async => Uint8List(0),
        printPdf: (printer, bytes, format) async {
          expect(printer.url, 'default');
          return true;
        });
    expect(await services.printOrder(fixture(2)), contains('已发送'));
  });
  test(
      'failed submission does not advance resume; completed orders do not reprint',
      () async {
    var saves = 0, jobs = 0;
    final services = DesktopLabelServices(
        layoutStore: MemoryDesktopStore(),
        listPrinters: () async =>
            [const Printer(url: 'default', isDefault: true)],
        readResume: (_) async => null,
        saveResume: (order, next) async => saves++,
        fontLoader: () async => Uint8List(0),
        pdfBuilder: (order, next) async => Uint8List(0),
        printPdf: (printer, bytes, format) async {
          jobs++;
          return false;
        });
    expect(await services.printOrder(fixture(2)), contains('未完成'));
    expect(saves, 0);
    expect(jobs, 1);
    final completed = DesktopLabelServices(
        layoutStore: MemoryDesktopStore(),
        listPrinters: services.listPrinters,
        readResume: (order) async {
          expect(order.productCode, isNull);
          return 3;
        },
        fontLoader: () async =>
            throw StateError('must not render completed order'));
    expect(await completed.printOrder(fixture(2)), contains('已全部发送'));
  });
}
