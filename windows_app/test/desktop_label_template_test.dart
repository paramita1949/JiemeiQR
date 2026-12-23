import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'desktop_order_labels_test.dart' show fixture;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets('label dimensions width=$width height=$height scale=$scale',
            (t) async {
          t.view.physicalSize = Size(width, height);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          await t.pumpWidget(MaterialApp(
              builder: (c, w) => MediaQuery(
                  data: MediaQuery.of(c)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: w!),
              home: Scaffold(
                  body: DesktopOrderLabelsDialog(
                      detail: fixture(5),
                      services: DesktopLabelServices(
                          layoutStore: MemoryDesktopStore(),
                          listPrinters: () async => [],
                          readResume: (_) async => null,
                          saveResume: (_, __) async {})))));
          await t.pumpAndSettle();
          final paired = t.getRect(find.byKey(const ValueKey('label-paper-0')));
          final right = t.getRect(find.byKey(const ValueKey('label-paper-1')));
          expect(paired.width / paired.height, closeTo(4 / 3, .001));
          expect(right.width, closeTo(paired.width, .001));
          expect(right.left - paired.right, closeTo(0, .001));
          await t.tap(find.byKey(const ValueKey('label-edit')));
          await t.pumpAndSettle();
          final single = t.getSize(find.byKey(const ValueKey('label-paper-0')));
          expect(single.width, lessThanOrEqualTo(400));
          expect(single.width / single.height, closeTo(4 / 3, .001));
          expect(find.byKey(const ValueKey('label-paper-1')), findsNothing);
          expect(find.text('40 mm'), findsOneWidget);
          expect(find.text('30 mm'), findsOneWidget);
          debugPrint(
              'LABEL_MATRIX width=$width height=$height text=$scale pair=${paired.size} single=$single');
          expect(t.takeException(), isNull);
        });
      }
    }
  }
  testWidgets('preview column gap uses the same millimetre ratio as PDF',
      (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 830,
                child: DesktopLabelPreview(
                    batch: DesktopLabelBatch(
                        order: const DesktopLabelOrder(
                            id: 7,
                            merchant: '商家',
                            waybill: '1719034',
                            boxes: 2),
                        gapMm: 3),
                    group: 0)))));
    await t.pumpAndSettle();
    final left = t.getRect(find.byKey(const ValueKey('label-paper-0')));
    final right = t.getRect(find.byKey(const ValueKey('label-paper-1')));
    expect(left.width / left.height, closeTo(4 / 3, .001));
    expect((right.left - left.right) / left.width, closeTo(3 / 40, .001));
    expect(t.takeException(), isNull);
  });
  testWidgets(
      'simplification: drawing canvas explicitly shows width40 height30',
      (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: fixture(5),
                services: DesktopLabelServices(
                    layoutStore: MemoryDesktopStore(),
                    listPrinters: () async => [],
                    readResume: (_) async => null,
                    saveResume: (_, __) async {})))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('label-edit')));
    await t.pumpAndSettle();
    final size = t.getSize(find.byKey(const ValueKey('label-paper-0')));
    expect(size.width / size.height, closeTo(40 / 30, .001));
    expect(find.text('40 mm'), findsOneWidget);
    expect(find.text('30 mm'), findsOneWidget);
  });
  testWidgets('transaction: single template editor and paired print preview',
      (t) async {
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: fixture(5),
                services: DesktopLabelServices(
                    layoutStore: MemoryDesktopStore(),
                    listPrinters: () async => [],
                    fontLoader: () async => Uint8List(0),
                    readResume: (_) async => null,
                    saveResume: (_, __) async {}))))));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('label-paper-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('label-paper-1')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('label-edit')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('label-paper-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('label-paper-1')), findsNothing);
    await captureDesktopUi(t, 'label-single-template');
    await t.tap(find.byKey(const ValueKey('label-lock')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('label-paper-1')), findsOneWidget);
    await captureDesktopUi(t, 'label-paired-output');
  });
  testWidgets('transaction: label size is not asserted as driver paper size',
      (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: fixture(5),
                services: DesktopLabelServices(
                    layoutStore: MemoryDesktopStore(),
                    listPrinters: () async => [],
                    readResume: (_) async => null,
                    saveResume: (_, __) async {})))));
    await t.pumpAndSettle();
    expect(find.textContaining('每张40 × 30mm'), findsNothing);
    expect(find.textContaining('40 × 30mm · 2列'), findsNothing);
    final preview = t.widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview));
    expect(preview.batch.page.widthMm, 40);
    expect(preview.batch.page.heightMm, 30);
    expect(preview.batch.page.columns, 2);
  });
}
