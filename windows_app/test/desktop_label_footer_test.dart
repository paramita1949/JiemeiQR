// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final waybill in ['1719034', 'JM202612220001']) {
    testWidgets(
        'actual footer text group center and compact vertical band: WAYBILL',
        (t) async {
      final batch = DesktopLabelBatch(
          order: DesktopLabelOrder(
              id: 7, merchant: '华南RDC', waybill: waybill, boxes: 2));
      await t.pumpWidget(captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          home: Scaffold(
              body: Center(
                  child: SizedBox(
                      width: 700,
                      child: DesktopLabelPreview(batch: batch, group: 0)))))));
      final paper = t.getRect(find.byKey(const ValueKey('label-paper-0')));
      final brand = t.getRect(find.text('宁波洁美').first),
          bill = t.getRect(find.text(waybill).first);
      final merchant = t.getRect(find.text('华南RDC').first),
          number = t.getRect(find.text('1'));
      expect((brand.left + bill.right) / 2, closeTo(paper.center.dx, 1));
      expect(number.center.dx, closeTo(paper.center.dx, 1));
      expect(bill.top - merchant.bottom, lessThan(paper.height * .22));
      expect(number.top - bill.bottom, lessThan(paper.height * .1));
      expect(brand.center.dy, closeTo(bill.center.dy, 1));
      print(
          'FOOTER_ACTUAL_CENTER=true; NUMBER_CENTER=true; COMPACT_VERTICAL=true');
      await captureDesktopUi(t, 'label-compact-footer-$waybill');
    });
  }
}
