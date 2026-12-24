// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';

void main() {
  testWidgets('same dates observe range highlighting and compact actions',
      (t) async {
    t.view.physicalSize = const Size(1024, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                    width: 320,
                    child: DesktopDatePanel(
                        value: DateTimeRange(
                            start: DateTime(2026, 6, 1),
                            end: DateTime(2026, 6, 6)),
                        showInputs: false,
                        onApply: (_) {}))))));
    await t.pumpAndSettle();
    final selected = find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.selected == true);
    final label = find.byKey(const ValueKey('desktop-date-draft-range'));
    final apply = find.byKey(const ValueKey('desktop-date-apply'));
    print(
        'RANGE=2026-06-01..2026-06-06;SELECTED_SEMANTICS=${selected.evaluate().length};RANGE_TEXT=${label.evaluate().length};APPLY_TOP=${t.getTopLeft(apply).dy}');
    expect(apply, findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
