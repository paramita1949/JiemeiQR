// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';

void main() {
  testWidgets('date range is a visible component without opening a menu',
      (t) async {
    t.view.physicalSize = const Size(1000, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    var applied = DateTimeRange(
        start: DateTime(2026, 12, 19), end: DateTime(2026, 12, 19));
    var changes = 0;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: DesktopDateControl(
                    value: applied,
                    onChanged: (r) {
                      applied = r!;
                      changes++;
                    })))));
    await t.pumpAndSettle();
    final visible = find.byType(CalendarDatePicker).evaluate().isNotEmpty;
    final input =
        find.byKey(const ValueKey('desktop-date-start')).evaluate().isNotEmpty;
    final menu = find.byType(MenuAnchor).evaluate().isNotEmpty;
    print(
        'INLINE_DATES visibleCalendar=$visible visibleDates=$input dateMenu=$menu');
    if (input && !menu) {
      await t.enterText(
          find.byKey(const ValueKey('desktop-date-start')), '2026-12-31');
      await t.enterText(
          find.byKey(const ValueKey('desktop-date-end')), '2027-01-02');
      await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
      await t.pumpAndSettle();
      expect(applied.start, DateTime(2026, 12, 31));
      expect(applied.end, DateTime(2027, 1, 2));
      expect(changes, 1);
      await t.enterText(
          find.byKey(const ValueKey('desktop-date-end')), '2026-02-30');
      await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
      await t.pumpAndSettle();
      expect(changes, 1);
      expect(find.textContaining('请输入有效日期'), findsOneWidget);
    }
    await t.pumpWidget(const SizedBox.shrink());
    expect(input && !menu, true);
    expect(t.takeException(), isNull);
  });
}
