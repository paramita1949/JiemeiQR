// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'desktop_monthly_report_test.dart' show seed;
import 'desktop_monthly_alignment_test.dart' show stripController;

Finder key(String value) => find.byKey(ValueKey(value));
void main() {
  Future<int> mount(WidgetTester t) async {
    t.view.physicalSize = const Size(1366, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final id = (await seed(db, rows: 20)).$1;
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await db.close();
    });
    await t.pumpWidget(MaterialApp(
        theme: ThemeData(platform: TargetPlatform.windows),
        home: Scaffold(
            body: DesktopMonthlyReport(
                database: db,
                initialMonth: DateTime(2026, 7),
                onOpenOrder: (_) {}))));
    await t.pumpAndSettle();
    return id;
  }

  for (final source in ['summary', 'thumb']) {
    testWidgets('$source continuous drag has no linked ballistic feedback',
        (t) async {
      final id = await mount(t);
      final summary = stripController(t, key('monthly-day-total-1'));
      final header = stripController(t, key('monthly-day-1'));
      final row = stripController(t, key('monthly-cell-$id-1'));
      final scrollbar = t.widget<Scrollbar>(find.byWidgetPredicate((w) =>
          w is Scrollbar &&
          w.scrollbarOrientation == ScrollbarOrientation.bottom));
      final bar = scrollbar.controller!;
      final active = source == 'summary' ? summary : bar;
      final rect = t.getRect(find.byWidgetPredicate((w) =>
          w is Scrollbar &&
          w.scrollbarOrientation == ScrollbarOrientation.bottom));
      final raw = find
          .descendant(
              of: find.byWidgetPredicate((w) =>
                  w is Scrollbar &&
                  w.scrollbarOrientation == ScrollbarOrientation.bottom),
              matching: find.byWidgetPredicate((w) => w is RawScrollbar))
          .first;
      final paint = t.widget<CustomPaint>(find
          .descendant(
              of: raw,
              matching: find.byWidgetPredicate((w) =>
                  w is CustomPaint && w.foregroundPainter is ScrollbarPainter))
          .first);
      final painter = paint.foregroundPainter! as ScrollbarPainter;
      var thumb = Offset.zero;
      for (var y = rect.height - 1; y >= 0; y--) {
        if (painter.hitTestOnlyThumbInteractive(
            Offset(24, y), PointerDeviceKind.mouse)) {
          thumb = Offset(rect.left + 24, rect.top + y);
          break;
        }
      }
      print('THUMB_HIT=$thumb;RECT=$rect');
      final point =
          source == 'summary' ? t.getCenter(key('monthly-day-total-3')) : thumb;
      if (source == 'thumb') expect(thumb, isNot(Offset.zero));
      final gesture =
          await t.startGesture(point, kind: PointerDeviceKind.mouse);
      await gesture.moveBy(Offset(source == 'summary' ? -24 : 24, 0));
      await t.pump();
      final moving = <double>[];
      var drift = 0.0;
      var driverLost = false;
      for (var i = 0; i < 12; i++) {
        await gesture.moveBy(Offset(source == 'summary' ? -9 : 3, 0));
        await t.pump(const Duration(milliseconds: 16));
        final before = active.offset;
        await t.pump(const Duration(milliseconds: 16));
        await t.pump(const Duration(milliseconds: 16));
        drift = (active.offset - before).abs() > drift
            ? (active.offset - before).abs()
            : drift;
        moving.add(active.offset);
        if (source == 'summary' && !active.position.isScrollingNotifier.value) {
          driverLost = true;
        }
      }
      print(
          'SOURCE=$source;OFFSET=${active.offset};MAX_HELD_DRIFT=$drift;DRIVER_LOST=$driverLost;POSITIONS=$moving');
      await gesture.up();
      await t.pumpAndSettle();
      print(
          'SOURCE=$source;FINAL=${active.offset};HEADER=${header.offset};ROW=${row.offset};BAR=${bar.offset}');
      expect(moving.last, greaterThan(moving.first + 40));
      expect(drift, lessThan(.01));
      expect(driverLost, isFalse);
      expect(header.offset, closeTo(active.offset, .01));
      expect(row.offset, closeTo(active.offset, .01));
      expect(bar.offset, closeTo(active.offset, .01));
      expect(active.offset % 112, closeTo(0, .01));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });
  }
  testWidgets('single product remains independent and smooth while held',
      (t) async {
    final id = await mount(t);
    final row = stripController(t, key('monthly-cell-$id-1'));
    final summary = stripController(t, key('monthly-day-total-1'));
    final gesture = await t.startGesture(t.getCenter(key('monthly-cell-$id-3')),
        kind: PointerDeviceKind.mouse);
    await gesture.moveBy(const Offset(-24, 0));
    await t.pump();
    for (var i = 0; i < 12; i++) {
      await gesture.moveBy(const Offset(-9, 0));
      await t.pump(const Duration(milliseconds: 16));
    }
    final before = row.offset;
    await t.pump(const Duration(milliseconds: 160));
    print(
        'SINGLE_HELD=${row.offset};DRIFT=${row.offset - before};GLOBAL=${summary.offset}');
    expect(row.offset, closeTo(before, .01));
    expect(row.offset, greaterThan(80));
    expect(summary.offset, 0);
    await gesture.up();
    await t.pumpAndSettle();
    expect(row.offset % 112, closeTo(0, .01));
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
