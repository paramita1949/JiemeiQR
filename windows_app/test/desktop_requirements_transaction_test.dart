import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';

void main() {
  test('transaction 500 groups', () {
    final batch = DesktopLabelBatch(
        order: const DesktopLabelOrder(
            id: 7, merchant: '华南RDC', waybill: '1717734', boxes: 2000),
        groups: 500);
    expect(batch.groups, 500);
    expect(batch.labelCount, 1000);
    expect(batch.groupAt(499), (999, 1000));
    // ignore: avoid_print
    print('GROUPS=500;LABELS=1000;LAST=(999,1000)');
  });
  test('500 groups generate a complete physical PDF batch', () async {
    final batch = DesktopLabelBatch(
        order: const DesktopLabelOrder(
            id: 7, merchant: '华南RDC', waybill: '1717734', boxes: 2000),
        groups: 500);
    final pdf = await buildDesktopOrderLabelPdf(batch);
    final pages =
        RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(pdf)).length;
    expect(pages, 500);
    final dir = Platform.environment['QRSCAN_LABEL_ARTIFACT_DIR'];
    if (dir != null) {
      await File('$dir/labels-500-groups.pdf').writeAsBytes(pdf);
    }
    // ignore: avoid_print
    print('PDF_PAGES=$pages;GROUPS=500;LABELS=1000;BYTES=${pdf.length}');
  });
}
