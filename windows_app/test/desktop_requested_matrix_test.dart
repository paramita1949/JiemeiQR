import 'package:printing/printing.dart';
// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'desktop_order_labels_test.dart' show fixture;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

Finder key(String s) => find.byKey(ValueKey(s));
OrderDetail multi() {
  final d = fixture(3);
  final l = d.lines.first;
  return OrderDetail(order: d.order, lines: [
    for (final code in ['72067', '20148', '30001', '30002', '30003', '30004'])
      OrderDetailLine(
          item: l.item,
          product: l.product.copyWith(code: code),
          batch: l.batch,
          availableAfterReserveBoxes: 0)
  ]);
}

Widget app({DesktopLabelServices? services, double scale = 1}) =>
    captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
                body: DesktopOrderLabelsDialog(
                    detail: multi(),
                    services: services ??
                        DesktopLabelServices(
                            layoutStore: MemoryDesktopStore(),
                            listPrinters: () async => [
                                  const Printer(
                                      url: 'test://DEFAULT',
                                      name: '默认打印机',
                                      isDefault: true)
                                ],
                            readResume: (_) async => null))))));
Future<void> printer(WidgetTester t) async {
  await t.ensureVisible(key('label-printers'));
  await t.tap(key('label-printers'));
  await t.pumpAndSettle();
  await t.tap(find.text('系统默认打印机').last);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets('requested label matrix $width/$height/$scale', (t) async {
          t.view.physicalSize = Size(width, height);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          await t.pumpWidget(app(scale: scale));
          await t.pumpAndSettle();
          final settings = t.getRect(key('label-studio-settings'));
          expect(settings.width, lessThanOrEqualTo(400));
          expect(find.text('右标签'), findsOneWidget);
          expect(find.textContaining('打印前弹出系统对话框'), findsNothing);
          await t.ensureVisible(key('label-sequential'));
          await t.tap(key('label-sequential'));
          await t.pumpAndSettle();
          expect(t.widget<CheckboxListTile>(key('label-select-all')).value,
              isTrue);
          final preview = t
              .widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview))
              .batch;
          expect(preview.order.productCode, '72067');
          expect(preview.showProductCode, isTrue);
          expect(preview.continuousNumbering, isTrue);
          await t.ensureVisible(key('label-sequence-30004'));
          expect(t.takeException(), isNull);
          print(
              'LABEL_MATRIX=$width/$height/$scale;SETTINGS=${settings.width};LAST_PRODUCT_REACHABLE=true');
          if (width == 1366 && height == 768 && scale == 1) {
            await captureDesktopUi(t, 'requested-sequential-print');
          }
          await t.pumpWidget(MaterialApp(
              home: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: const Scaffold(
                      body:
                          DesktopLabelPageDialog(page: DesktopLabelPage())))));
          await t.pumpAndSettle();
          final left = t.getRect(key('label-page-leftHorizontalMm')),
              right = t.getRect(key('label-page-rightHorizontalMm'));
          expect(right.left, greaterThan(left.right));
          expect(t.getTopLeft(key('label-page-leftVerticalMm')).dx, left.left);
          await t.ensureVisible(key('label-page-save'));
          expect(t.takeException(), isNull);
        });
      }
    }
  }
  testWidgets(
      'sequential cancellation resumes only unsubmitted products and all selection prints all',
      (t) async {
    var cancel = true;
    final attempted = <String>[];
    final saved = <String>[];
    await t.pumpWidget(app(
        services: DesktopLabelServices(
            layoutStore: MemoryDesktopStore(),
            readResume: (_) async => null,
            listPrinters: () async => [
                  const Printer(
                      url: 'test://DEFAULT', name: '默认打印机', isDefault: true)
                ],
            fontLoader: () async => Uint8List(0),
            pdfBuilder: (batch, _) async {
              attempted.add(batch.order.productCode!);
              return Uint8List(0);
            },
            printPdf: (_, __, ___) async =>
                attempted.last != '20148' || !cancel,
            saveResume: (order, _) async => saved.add(order.productCode!))));
    await t.pumpAndSettle();
    await t.ensureVisible(key('label-sequential'));
    await t.tap(key('label-sequential'));
    await t.pumpAndSettle();
    await printer(t);
    await t.tap(key('label-send'));
    await t.pumpAndSettle();
    expect(attempted, ['72067', '20148']);
    expect(saved, ['72067']);
    cancel = false;
    await t.tap(key('label-send'));
    await t.pumpAndSettle();
    expect(saved, ['72067', '20148', '30001', '30002', '30003', '30004']);
    expect(attempted.where((s) => s == '72067').length, 1);
    print(
        'CANCEL_STOPS=true;RESUME_NO_DUPLICATE=true;ALL_SELECTED_SIX_PRODUCTS=true');
  });
}
