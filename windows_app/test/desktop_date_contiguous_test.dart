// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';
import 'desktop_date_range_apply_test.dart' show shell;
import 'desktop_ui_capture.dart';

Finder dateDay(DateTime date) =>
    find.byKey(ValueKey('desktop-date-day-${desktopDate(date)}'));
bool selectedDay(WidgetTester t, DateTime date) => t
    .widget<Semantics>(
        find.byKey(ValueKey('desktop-range-day-${desktopDate(date)}')))
    .properties
    .selected!;

void main() {
  setUpAll(loadCaptureFonts);
  for (final title in ['出库时间 · 按流水日期', '订单日期', '日期范围']) {
    for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets('contiguous range $title width=$width scale=$scale',
            (t) async {
          t.view.physicalSize = Size(width, 768);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          DateTimeRange? applied;
          var calls = 0;
          final initial = DateTimeRange(
              start: DateTime(2026, 6, 4), end: DateTime(2026, 6, 4));
          await t.pumpWidget(shell(
              Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                      width: 320,
                      child: SingleChildScrollView(
                          child: DesktopDatePanel(
                              value: initial,
                              title: title,
                              showInputs: false,
                              showDayNavigation: title == '订单日期',
                              onApply: (r) {
                                applied = r;
                                calls++;
                              })))),
              scale: scale));
          await t.pumpAndSettle();
          await t.tap(dateDay(DateTime(2026, 6, 1)));
          await t.pumpAndSettle();
          await t.tap(dateDay(DateTime(2026, 6, 6)));
          await t.pumpAndSettle();
          expect(calls, 0);
          for (var d = 1; d <= 7; d++) {
            expect(selectedDay(t, DateTime(2026, 6, d)), d <= 6);
          }
          final first = t.getRect(dateDay(DateTime(2026, 6, 1)));
          final next = t.getRect(dateDay(DateTime(2026, 6, 2)));
          expect(first.right, closeTo(next.left, .01));
          expect(first.top, next.top);
          expect(find.byKey(const ValueKey('desktop-date-draft-range')),
              findsNothing);
          expect(find.byType(TextField), findsNothing);
          final calendar = t.getRect(find.byType(DesktopRangeCalendar));
          final apply = find.byKey(const ValueKey('desktop-date-apply'));
          await t.ensureVisible(apply);
          if (title != '订单日期') {
            expect(
                t.getRect(apply).top - calendar.bottom, lessThanOrEqualTo(8));
          }
          if (title == '订单日期') {
            final before =
                find.byKey(const ValueKey('desktop-date-previous-day'));
            final after = find.byKey(const ValueKey('desktop-date-next-day'));
            final month = find.byKey(const ValueKey('desktop-date-month'));
            final monthBack = find.byTooltip('上个月');
            final inHeader = t.getRect(before).top <
                t.getRect(dateDay(DateTime(2026, 6, 1))).top;
            print(
                'dayButtonsInHeader=$inHeader chinese=${find.text('向前').evaluate().isNotEmpty}');
            expect(inHeader, isTrue);
            expect(t.getRect(after).top, t.getRect(before).top);
            if (scale == 1) {
              expect(t.getRect(before).left,
                  greaterThanOrEqualTo(t.getRect(month).right));
              expect(t.getRect(after).right,
                  lessThanOrEqualTo(t.getRect(monthBack).left));
              expect(t.getRect(before).center.dy,
                  closeTo(t.getRect(month).center.dy, 1));
            }
            expect(find.widgetWithText(TextButton, '向前'), findsOneWidget);
            expect(find.widgetWithText(TextButton, '向后'), findsOneWidget);
          }
          print(
              'RANGE_BAND=6;PANEL_WIDTH=320;SCALE=$scale;CALENDAR_HEIGHT=${calendar.height};ACTION_GAP=${t.getRect(apply).top - calendar.bottom}');
          if (width == 1366 && scale == 1) {
            await captureDesktopUi(
                t,
                title == '订单日期'
                    ? 'order-contiguous-1-6'
                    : title == '日期范围'
                        ? 'time-contiguous-1-6'
                        : 'outbound-contiguous-1-6');
          }
          await t.tap(apply);
          await t.pumpAndSettle();
          expect(
              applied,
              DateTimeRange(
                  start: DateTime(2026, 6, 1), end: DateTime(2026, 6, 6)));
          await t.tap(dateDay(DateTime(2026, 6, 3)));
          await t.pumpAndSettle();
          expect(selectedDay(t, DateTime(2026, 6, 3)), isTrue);
          expect(selectedDay(t, DateTime(2026, 6, 1)), isFalse);
          await t.tap(find.byKey(const ValueKey('desktop-date-cancel')));
          await t.pumpAndSettle();
          expect(calls, 1);
          expect(selectedDay(t, DateTime(2026, 6, 4)), isTrue);
          expect(t.takeException(), isNull);
        });
      }
    }
  }
  testWidgets(
      'reverse dates cross week and month; month controls preserve draft',
      (t) async {
    DateTimeRange? applied;
    await t.pumpWidget(shell(Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
            width: 320,
            child: DesktopDatePanel(
                value: DateTimeRange(
                    start: DateTime(2026, 7, 1), end: DateTime(2026, 7, 1)),
                showInputs: false,
                onApply: (r) => applied = r)))));
    await t.pumpAndSettle();
    await t.tap(dateDay(DateTime(2026, 7, 30)));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('下个月'));
    await t.pumpAndSettle();
    await t.tap(dateDay(DateTime(2026, 8, 3)));
    await t.pumpAndSettle();
    for (var d = 1; d <= 4; d++) {
      expect(selectedDay(t, DateTime(2026, 8, d)), d <= 3);
    }
    await t.tap(find.byTooltip('上个月'));
    await t.pumpAndSettle();
    expect(selectedDay(t, DateTime(2026, 7, 30)), isTrue);
    expect(selectedDay(t, DateTime(2026, 7, 31)), isTrue);
    await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
    await t.pumpAndSettle();
    expect(applied,
        DateTimeRange(start: DateTime(2026, 7, 30), end: DateTime(2026, 8, 3)));
    await t.tap(dateDay(DateTime(2026, 7, 10)));
    await t.pumpAndSettle();
    await t.tap(dateDay(DateTime(2026, 7, 2)));
    await t.pumpAndSettle();
    for (var d = 1; d <= 11; d++) {
      expect(selectedDay(t, DateTime(2026, 7, d)), d >= 2 && d <= 10);
    }
    await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
    await t.pumpAndSettle();
    expect(applied,
        DateTimeRange(start: DateTime(2026, 7, 2), end: DateTime(2026, 7, 10)));
    expect(t.takeException(), isNull);
  });
}
