import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_components.dart';
import 'package:qrscan_windows/features/desktop/desktop_picking_summary.dart';
import 'package:qrscan_windows/features/desktop/desktop_select.dart';

void main() {
  test('floor identity accepts the mobile Arabic and Chinese forms', () {
    expect(desktopLocationFloors('二楼 A03 / 12层'), {2, 12});
    expect(desktopLocationFloors('十一楼'), {11});
    expect(desktopLocationFloors('仓库 A03'), isEmpty);
  });
  testWidgets(
      'floor selection filters real row totals without extra permanent buttons',
      (t) async {
    final rows = [
      for (final f in [2, 3])
        DesktopPickingRow(
            productCode: 'P-$f',
            productName: '产品',
            batchId: f,
            actualBatch: 'B-$f',
            dateBatch: '261219',
            boxes: f,
            pieces: f * 10,
            orderIds: [f],
            location: '$f楼',
            boxesPerBoard: 40)
    ];
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopPickingSummary(
                picked: false, rows: rows, onOpenOrders: (_) {}))));
    expect(
        t
            .widget<Text>(
                find.byKey(const ValueKey('desktop-picking-total-boxes')))
            .data,
        '5 箱');
    await t.tap(find.byType(DesktopSelect<int>));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(MenuItemButton, '3楼'));
    await t.pumpAndSettle();
    expect(
        t
            .widget<Text>(
                find.byKey(const ValueKey('desktop-picking-total-boxes')))
            .data,
        '3 箱');
    expect(find.byKey(const ValueKey('desktop-summary-row-P-2|B-2|261219')),
        findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
  testWidgets('merchant menu is multi-select and fits its own trigger',
      (t) async {
    var selected = <String>{};
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatefulBuilder(
                builder: (context, update) => Align(
                    alignment: Alignment.bottomRight,
                    child: DesktopMerchantMenu(
                        options: const ['华凯日用', '华南RDC'],
                        selected: selected,
                        onChanged: (v) => update(() => selected = v)))))));
    await t.tap(find.widgetWithText(TextButton, '商家'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(MenuItemButton, '华凯日用'));
    await t.pumpAndSettle();
    expect(selected, {'华凯日用'});
    await t.tap(find.widgetWithText(MenuItemButton, '华南RDC'));
    await t.pumpAndSettle();
    expect(selected, {'华凯日用', '华南RDC'});
    await t.tap(find.widgetWithText(MenuItemButton, '全部商家'));
    await t.pumpAndSettle();
    expect(selected, isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
}
