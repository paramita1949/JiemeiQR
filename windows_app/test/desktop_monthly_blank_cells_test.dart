// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'desktop_monthly_report_test.dart' show seed;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  Future<int> mount(WidgetTester t) async {
    t.view.physicalSize = const Size(1366, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final (id, _) = await seed(db, rows: 3);
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopMonthlyReport(
                database: db,
                initialMonth: DateTime(2026, 7),
                onOpenOrder: (_) {})))));
    await t.pumpAndSettle();
    return id;
  }

  testWidgets('zero dates are truly blank without row dates or column borders',
      (t) async {
    final id = await mount(t);
    final empty = find.byKey(ValueKey('monthly-cell-$id-2'));
    expect(empty, findsOneWidget);
    final dates = find.descendant(of: empty, matching: find.byType(Text));
    final separator = find
        .ancestor(
            of: empty,
            matching: find.byWidgetPredicate((w) =>
                w is Container &&
                w.key == const ValueKey('monthly-column-separator-1')))
        .first;
    final border =
        (t.widget<Container>(separator).decoration as BoxDecoration?)?.border;
    print('BLANK textCount=${dates.evaluate().length} border=$border');
    expect(dates, findsNothing);
    expect(border, isNull);
    expect(t.widget<InkWell>(empty).onTap, isNull);
    expect(find.byKey(ValueKey('monthly-row-date-$id-2')), findsNothing);
    expect(find.byKey(ValueKey('monthly-row-date-$id-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('monthly-day-2')), findsOneWidget);
    expect(find.byKey(ValueKey('monthly-row-total-$id')), findsOneWidget);
    final filled =
        t.widget<Container>(find.byKey(ValueKey('monthly-filled-$id-1')));
    expect((filled.decoration as BoxDecoration).color, const Color(0xfffff3b0));
    await captureDesktopUi(t, 'monthly-blank-dates');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets('bottom scrollbar is thick and drag target moves the month',
      (t) async {
    await mount(t);
    final barFinder = find.byWidgetPredicate((w) =>
        w is Scrollbar &&
        w.scrollbarOrientation == ScrollbarOrientation.bottom);
    final bar = t.widget<Scrollbar>(barFinder);
    final box = t.getRect(barFinder);
    print('BAR thickness=${bar.thickness} height=${box.height}');
    expect(bar.thickness ?? 0, greaterThanOrEqualTo(14));
    expect(box.height, greaterThanOrEqualTo(28));
    final raw = find
        .descendant(
            of: barFinder,
            matching: find.byWidgetPredicate((w) => w is RawScrollbar))
        .first;
    final paint = t.widget<CustomPaint>(find
        .descendant(
            of: raw,
            matching: find.byWidgetPredicate((w) =>
                w is CustomPaint && w.foregroundPainter is ScrollbarPainter))
        .first);
    final painter = paint.foregroundPainter! as ScrollbarPainter;
    Offset? hit;
    for (double y = box.height - 1; y >= 0; y--) {
      if (painter.hitTestOnlyThumbInteractive(
          Offset(24, y), PointerDeviceKind.mouse)) {
        hit = Offset(box.left + 24, box.top + y);
        break;
      }
    }
    expect(hit, isNotNull);
    final drag = await t.startGesture(hit!, kind: PointerDeviceKind.mouse);
    await drag.moveBy(const Offset(100, 0));
    await t.pump();
    await drag.up();
    await t.pumpAndSettle();
    print('BAR offset=${bar.controller!.offset}');
    expect(bar.controller!.offset, greaterThan(0));
    expect(bar.controller!.offset % 112, closeTo(0, .01));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
