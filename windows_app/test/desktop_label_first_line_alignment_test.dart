// ignore_for_file: avoid_print
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'desktop_ui_capture.dart';

Rect glyph(WidgetTester t, String text, int offset, {int side = 0}) {
  final finder = find.text(text).at(side);
  final paragraph = t.renderObject<RenderParagraph>(finder);
  final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: offset, extentOffset: offset + 1));
  final r = boxes.single.toRect();
  final spacing = t.widget<Text>(finder).style?.letterSpacing ?? 0;
  return Rect.fromLTRB(r.left, r.top, r.right - spacing, r.bottom)
      .shift(paragraph.localToGlobal(Offset.zero));
}

void main() {
  setUpAll(loadCaptureFonts);
  for (final merchant in ['十足集团', '十足', '浙江十足商贸集团', '华南RDC']) {
    for (final narrowHeader in [false, true]) {
      testWidgets(
          'first-line glyph anchors $merchant narrowHeader=$narrowHeader',
          (t) async {
        final defaults = DesktopLabelLayout.defaults;
        final layout = narrowHeader
            ? defaults.copyWith(
                elements: {
                  ...defaults.elements,
                  'warehouse': const Rect.fromLTWH(.12, .07, .72, .20)
                },
                letterSpacings: {'warehouse': 1},
              )
            : defaults;
        final batch = DesktopLabelBatch(
            order: DesktopLabelOrder(
                id: 1,
                merchant: merchant,
                waybill: '1717380',
                productCode: '20855',
                boxes: 20),
            showProductCode: true,
            startNumber: 19,
            layout: layout);
        await t.pumpWidget(captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            home: Scaffold(
                body: Center(
                    child: SizedBox(
                        width: 720,
                        child:
                            DesktopLabelPreview(batch: batch, group: 0)))))));
        await t.pumpAndSettle();
        for (var side = 0; side < 2; side++) {
          final first = glyph(t, '浙江洁美花露水库', 0, side: side);
          final last = glyph(t, '浙江洁美花露水库', 7, side: side);
          final merchantFirst = glyph(t, merchant, 0, side: side);
          final merchantLast =
              glyph(t, merchant, merchant.length - 1, side: side);
          final brandFirst = glyph(t, '宁波洁美', 0, side: side);
          final billLast = glyph(t, '1717380', 6, side: side);
          print(
              'ANCHORS narrow=$narrowHeader side=$side header=${first.left},${last.right} merchant=${merchantFirst.left},${merchantLast.right} footer=${brandFirst.left},${billLast.right}');
          expect(merchantFirst.left, closeTo(first.left, .05));
          expect(merchantLast.right, closeTo(last.right, .05));
          expect(brandFirst.left, closeTo(first.left, .05));
          expect(billLast.right, closeTo(last.right, .05));
          final gaps = List.generate(
              merchant.length - 1,
              (i) =>
                  glyph(t, merchant, i + 1, side: side).left -
                  glyph(t, merchant, i, side: side).right);
          for (final gap in gaps) {
            expect(gap, closeTo(gaps.first, .05));
          }
        }
        expect(t.takeException(), isNull);
        await captureDesktopUi(t, 'label-anchor-$merchant-$narrowHeader');
      });
    }
  }
  test('export same sample PDF without a printer', () async {
    final dir = Platform.environment['QRSCAN_UI_CAPTURE_DIR'];
    final batch = DesktopLabelBatch(
        order: const DesktopLabelOrder(
            id: 1,
            merchant: '十足集团',
            waybill: '1717380',
            productCode: '20855',
            boxes: 20),
        showProductCode: true,
        startNumber: 19);
    final bytes = await buildDesktopOrderLabelPdf(batch);
    if (dir != null) {
      await File('$dir/label-sample.pdf').writeAsBytes(bytes);
      final defaults = DesktopLabelLayout.defaults;
      final narrow = DesktopLabelBatch(
          order: batch.order,
          showProductCode: true,
          startNumber: 19,
          layout: defaults.copyWith(elements: {
            ...defaults.elements,
            'warehouse': const Rect.fromLTWH(.12, .07, .72, .20)
          }, letterSpacings: {
            'warehouse': 1
          }));
      await File('$dir/label-narrow.pdf')
          .writeAsBytes(await buildDesktopOrderLabelPdf(narrow));
    }
    print('PDF_BYTES=${bytes.length}');
    expect(bytes.length, greaterThan(1000));
  });
}
