// ignore_for_file: avoid_print
import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'desktop_monthly_report_test.dart' show seed;
import 'desktop_monthly_alignment_test.dart' show stripController;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

Finder key(String value) => find.byKey(ValueKey(value));

Future<int> mount(WidgetTester t,
    {double width = 1366, double height = 768, double scale = 1}) async {
  t.view.physicalSize = Size(width, height);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  final (batch, _) = await seed(db, rows: 4);
  await (db.update(db.stockMovements)
        ..where(
            (m) => m.batchId.equals(batch + 2) | m.batchId.equals(batch + 3)))
      .write(
          StockMovementsCompanion(movementDate: Value(DateTime(2026, 7, 2))));
  addTearDown(() async {
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await db.close();
  });
  await t.pumpWidget(captureUi(MaterialApp(
      theme: desktopCaptureTheme,
      home: Scaffold(
          body: MediaQuery(
              data: MediaQueryData(
                  size: Size(width, height),
                  textScaler: TextScaler.linear(scale)),
              child: DesktopMonthlyReport(
                  database: db,
                  initialMonth: DateTime(2026, 7),
                  preferenceStore: MemoryDesktopStore(),
                  onOpenOrder: (_) {}))))));
  await t.pumpAndSettle();
  return batch;
}

void assertBlock(WidgetTester t, double scale) {
  final block = t.getRect(key('monthly-day-filter-1'));
  final date = t.getRect(key('monthly-day-1'));
  final weekday = t.getRect(key('monthly-weekday-1'));
  final total = t.getRect(key('monthly-day-total-1'));
  expect(block.contains(date.topLeft), isTrue);
  expect(block.contains(weekday.center), isTrue);
  expect(block.contains(total.center), isTrue);
  expect(block.width, closeTo(112 * scale - 1, .1));
  expect(block.height, closeTo(block.width, .1));
  expect(date.center.dx, closeTo(total.center.dx, .1));
  expect(weekday.top, greaterThan(date.top));
  print('DAY_BLOCK=$block; DATE=$date; WEEKDAY=$weekday; TOTAL=$total');
  expect(t.takeException(), isNull);
}

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('requested day block: date and summary share one square target',
      (t) async {
    await mount(t);
    assertBlock(t, 1);
    await captureDesktopUi(t, 'monthly-date-summary-block');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets(
      'requested day block: date weekday blank and total toggle same filter',
      (t) async {
    final batch = await mount(t);
    for (final target in ['date', 'weekday', 'blank', 'total']) {
      final date = t.getRect(key('monthly-day-1'));
      final weekday = t.getRect(key('monthly-weekday-1'));
      final point = switch (target) {
        'date' => date.center,
        'weekday' => weekday.center,
        'blank' => Offset(date.center.dx - 46, date.center.dy),
        _ => t.getCenter(key('monthly-day-total-1')),
      };
      await t.tapAt(point);
      await t.pumpAndSettle();
      expect(key('monthly-day-filter'), findsOneWidget);
      expect(key('monthly-row-$batch'), findsOneWidget);
      expect(key('monthly-row-${batch + 2}'), findsNothing);
      expect(t.widget<Text>(key('monthly-total')).data, '20 箱');
      await captureDesktopUi(t, 'monthly-date-summary-selected-$target');
      await t.tapAt(point);
      await t.pumpAndSettle();
      expect(key('monthly-day-filter'), findsNothing);
      expect(key('monthly-row-${batch + 2}'), findsOneWidget);
      print('CLICK_$target=4_TO_2_TO_4; MONTH_TOTAL=20箱');
    }
    await t.tap(key('monthly-day-2'));
    await t.pumpAndSettle();
    expect(key('monthly-row-$batch'), findsNothing);
    expect(key('monthly-row-${batch + 2}'), findsOneWidget);
    await t.tap(key('monthly-day-3'));
    await t.pumpAndSettle();
    expect(t.widget<InputChip>(key('monthly-day-filter')).label, isA<Text>());
    expect(find.text('仅看 7.2 · 2 个批号'), findsOneWidget);
    print('SWITCH_DAY=2; EMPTY_DAY_DISABLED=true');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets(
      'requested day block: date drag aligns table while row drag stays independent',
      (t) async {
    final batch = await mount(t);
    final date = key('monthly-day-1');
    final global = stripController(t, date);
    final row = stripController(t, key('monthly-cell-$batch-1'));
    final second = stripController(t, key('monthly-cell-${batch + 1}-1'));
    await t.drag(key('monthly-cell-$batch-1'), const Offset(-170, 0));
    await t.pumpAndSettle();
    expect(row.offset, greaterThan(0));
    expect(global.offset, 0);
    expect(second.offset, 0);
    await t.drag(date, const Offset(-170, 0));
    await t.pumpAndSettle();
    expect(row.offset, global.offset);
    expect(second.offset, global.offset);
    expect(global.offset % 112, closeTo(0, .01));
    expect(key('monthly-day-filter'), findsNothing);
    print(
        'DATE_DRAG_GLOBAL_ALIGNMENT=true; ROW_DRAG_INDEPENDENT=true; DRAG_NOT_CLICK=true');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets('day block matrix $width x $height scale $scale',
            (t) async {
          final batch =
              await mount(t, width: width, height: height, scale: scale);
          assertBlock(t, scale);
          await t.tap(key('monthly-day-1'));
          await t.pumpAndSettle();
          expect(key('monthly-row-${batch + 2}'), findsNothing);
          t.view.physicalSize = Size(width - 48, height);
          await t.pumpAndSettle();
          assertBlock(t, scale);
          expect(key('monthly-day-filter'), findsOneWidget);
          await t.tap(key('monthly-weekday-1'));
          await t.pumpAndSettle();
          expect(key('monthly-day-filter'), findsNothing);
          // A short compact window scrolls the tall table externally as well.
          // Drag the visible portion, not the off-screen list's full center.
          final visibleList = t.getRect(find.byType(ListView)).intersect(
              Rect.fromLTWH(0, 0, width - 48, height));
          for (var i = 0; i < 12 &&
              key('monthly-row-${batch + 2}').evaluate().isEmpty; i++) {
            await t.dragFrom(visibleList.center, const Offset(0, -96));
            await t.pumpAndSettle();
          }
          expect(key('monthly-row-${batch + 2}'), findsOneWidget);
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
        });
      }
    }
  }
}
