// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'desktop_order_labels_test.dart' show fixture;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  test('compact default keeps paper size and enlarges bottom values', () {
    final layout = DesktopLabelLayout.defaults;
    expect(layout.page.widthMm, 40);
    expect(layout.page.heightMm, 30);
    print(
        'DEFAULT_SIZES=${layout.fontSize("merchant")}/${layout.fontSize("number")}/${layout.fontSize("product")}');
    expect(layout.fontSize('merchant'), 18);
    expect(layout.fontSize('number'), 11);
    expect(layout.fontSize('product'), 11);
    expect(layout.elements['brand']!.top, .59);
    expect(layout.elements['number']!.top, .77);
  });
  test('signed left right offsets roundtrip and legacy starts at zero', () {
    final page = DesktopLabelPage.fromJson({
      ...const DesktopLabelPage().toJson(),
      'leftHorizontalMm': -5,
      'leftVerticalMm': 2.5,
      'rightHorizontalMm': 5,
      'rightVerticalMm': -3,
    });
    final saved = DesktopLabelPage.fromJson(page.toJson()).toJson();
    print('OFFSETS=${jsonEncode(saved)}');
    expect(saved['leftHorizontalMm'], -5);
    expect(saved['leftVerticalMm'], 2.5);
    expect(saved['rightHorizontalMm'], 5);
    expect(saved['rightVerticalMm'], -3);
    expect(
        DesktopLabelPage.fromJson({'widthMm': 40}).toJson()['rightVerticalMm'],
        0);
    for (final bad in [double.nan, double.infinity, 101]) {
      expect(() => DesktopLabelPage.fromJson({'leftHorizontalMm': bad}),
          throwsFormatException);
    }
  });
  test('PDF has independent millimetre offsets without changing media box',
      () async {
    const order = DesktopLabelOrder(
        id: 1,
        merchant: '华南RDC',
        waybill: '1719034',
        productCode: '72067',
        boxes: 2);
    final normal = DesktopLabelBatch(order: order, showProductCode: true);
    final shifted = DesktopLabelBatch(
        order: order,
        showProductCode: true,
        layout: DesktopLabelLayout.defaults.copyWith(
            page: const DesktopLabelPage(
                leftHorizontalMm: 1,
                leftVerticalMm: -1,
                rightHorizontalMm: -1.5,
                rightVerticalMm: 1.5)));
    expect(shifted.pageFormat.width, normal.pageFormat.width);
    expect(shifted.pageFormat.height, normal.pageFormat.height);
    final a = desktopLabelContentRect(shifted, 'warehouse', 0);
    final b = desktopLabelContentRect(shifted, 'warehouse', 1);
    expect(a.left, closeTo(.04 + 1 / 40, .0001));
    expect(b.left, closeTo(.04 - 1.5 / 40, .0001));
    final dir = Platform.environment['QRSCAN_LABEL_ARTIFACT_DIR'];
    for (final entry in {'normal': normal, 'shifted': shifted}.entries) {
      final bytes = await buildDesktopOrderLabelPdf(entry.value);
      expect(bytes.length, greaterThan(1000));
      if (dir != null) {
        await File('$dir/offsets-${entry.key}.pdf').writeAsBytes(bytes);
      }
    }
    print('PDF_OFFSETS=left(1,-1),right(-1.5,1.5); MEDIA_BOX_UNCHANGED=true');
  });
  for (final size in [const Size(1366, 900), const Size(800, 1000)]) {
    testWidgets('independent live offsets cancel save reopen ${size.width}',
        (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final store = MemoryDesktopStore();
      Widget app() => captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          home: Scaffold(
              body: DesktopOrderLabelsDialog(
                  detail: fixture(1000),
                  services: DesktopLabelServices(
                      layoutStore: store,
                      listPrinters: () async => [],
                      readResume: (_) async => null,
                      saveResume: (_, __) async {})))));
      Finder key(String s) => find.byKey(ValueKey(s));
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      await t.ensureVisible(key('label-properties'));
      await t.tap(key('label-properties'));
      await t.pumpAndSettle();
      expect(find.byType(TextFormField), findsNWidgets(4));
      final values = {
        'leftHorizontalMm': '-5',
        'leftVerticalMm': '2.5',
        'rightHorizontalMm': '5',
        'rightVerticalMm': '-3'
      };
      for (final e in values.entries) {
        await t.enterText(key('label-page-${e.key}'), e.value);
        await t.pumpAndSettle();
      }
      final dialog = find.byType(DesktopLabelPageDialog);
      final preview = find.descendant(
          of: dialog, matching: find.byType(DesktopLabelPreview));
      expect(preview, findsOneWidget);
      final batch = t.widget<DesktopLabelPreview>(preview).batch;
      expect(batch.page.toJson()['leftHorizontalMm'], -5);
      expect(batch.page.toJson()['rightHorizontalMm'], 5);
      // Positions are measured inside the same two physical label canvases.
      final left = t.getRect(find.descendant(
          of: dialog, matching: key('label-element-0-warehouse')));
      final right = t.getRect(find.descendant(
          of: dialog, matching: key('label-element-1-warehouse')));
      final lp = t
          .getRect(find.descendant(of: dialog, matching: key('label-paper-0')));
      final rp = t
          .getRect(find.descendant(of: dialog, matching: key('label-paper-1')));
      expect(left.left - lp.left, closeTo((.04 - 5 / 40) * lp.width, 1));
      expect(right.left - rp.left, closeTo((.04 + 5 / 40) * rp.width, 1));
      expect(left.top - lp.top, closeTo((.07 + 2.5 / 30) * lp.height, 1));
      expect(right.top - rp.top, closeTo((.07 - 3 / 30) * rp.height, 1));
      print(
          'LIVE_OFFSETS=left(-5,2.5),right(5,-3); LEFT_RECT=$left; RIGHT_RECT=$right');
      await captureDesktopUi(t, 'label-offsets-${size.width.toInt()}');
      await t.tap(find.text('取消').last);
      await t.pumpAndSettle();
      expect(
          t
              .widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview))
              .batch
              .page
              .toJson()['leftHorizontalMm'],
          0);
      await t.ensureVisible(key('label-properties'));
      await t.tap(key('label-properties'));
      await t.pumpAndSettle();
      await t.enterText(key('label-page-rightHorizontalMm'), '-1.5');
      await t.pumpAndSettle();
      await t.tap(key('label-page-save'));
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      final restored = t
          .widget<DesktopLabelPreview>(find.byType(DesktopLabelPreview))
          .batch
          .page
          .toJson();
      expect(restored['rightHorizontalMm'], -1.5);
      expect(restored['leftHorizontalMm'], 0);
      expect(t.takeException(), isNull);
      print('CANCEL_RESTORED=true; SAVED_RIGHT=-1.5; REOPEN_MATCH=true');
    });
  }
}
