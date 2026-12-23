// ignore_for_file: avoid_print
import 'package:drift/drift.dart' hide Column, Table, isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'desktop_monthly_alignment_test.dart' show stripController;
import 'desktop_monthly_report_test.dart' show seed;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

Finder key(String value) => find.byKey(ValueKey(value));
void main() {
  setUpAll(loadCaptureFonts);
  Future<(int, MemoryDesktopStore)> mount(WidgetTester t,
      {double width = 1366, double height = 768, double scale = 1}) async {
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await db.close();
    });
    final (id, order) = await seed(db, rows: 2);
    await db.update(db.stockMovements).write(
        StockMovementsCompanion(movementDate: Value(DateTime(2026, 8, 2))));
    for (final entry in [(10, 120), (31, 203)]) {
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: id,
          orderId: Value(order),
          type: StockMovementType.orderOut,
          boxes: entry.$2,
          movementDate: DateTime(2026, 8, entry.$1)));
    }
    final store = MemoryDesktopStore();
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: MediaQuery(
            data: MediaQueryData(
                size: Size(width, height),
                textScaler: TextScaler.linear(scale)),
            child: Scaffold(
                body: DesktopMonthlyReport(
                    database: db,
                    initialMonth: DateTime(2026, 8),
                    preferenceStore: store,
                    onOpenOrder: (_) {}))))));
    await t.pumpAndSettle();
    return (id, store);
  }

  testWidgets('filled column has divider; empty column has no border or text',
      (t) async {
    final (id, _) = await mount(t);
    BoxBorder? border(int day) {
      final separator = find
          .ancestor(
              of: key('monthly-cell-$id-$day'),
              matching: key('monthly-column-separator-${day - 1}'))
          .first;
      return (t.widget<Container>(separator).decoration as BoxDecoration)
          .border;
    }

    print('FILLED_BORDER=${border(2)};EMPTY_BORDER=${border(1)}');
    expect(border(2), isNotNull);
    expect((border(2)! as Border).right.width, 1);
    expect(border(1), isNull);
    expect(
        find.descendant(
            of: key('monthly-cell-$id-1'), matching: find.byType(Text)),
        findsNothing);
    final date = t.widget<Container>(key('monthly-date-highlight-$id-2'));
    expect(date.color, const Color(0xfffff3b0));
    expect(t.getSize(key('monthly-cell-$id-2')).height, 88);
    final bar = t.widget<Scrollbar>(find.byWidgetPredicate((w) =>
        w is Scrollbar &&
        w.scrollbarOrientation == ScrollbarOrientation.bottom));
    print(
        'ROW_HEIGHT=88;DATE_HEIGHT=${date.constraints?.maxHeight};THUMB=${bar.thickness}');
    expect(bar.thickness, 20);
    await captureDesktopUi(t, 'monthly-filled-dividers');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets(
      'month identity packs 8.2 8.10 8.31 and collapse restores saved offset',
      (t) async {
    final (id, store) = await mount(t);
    final global = stripController(t, key('monthly-day-total-2'));
    final row = stripController(t, key('monthly-cell-$id-2'));
    row.jumpTo(112);
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpAndSettle();
    final saved = Map<String, String>.of(store.documents);
    await t.tap(key('monthly-identity-$id'));
    await t.pumpAndSettle();
    final first = t.getRect(key('monthly-cell-$id-2'));
    final second = t.getRect(key('monthly-cell-$id-10'));
    final last = t.getRect(key('monthly-cell-$id-31'));
    print(
        'PACKED=8.2,8.10,8.31;X=${first.left},${second.left},${last.left};GLOBAL=${global.offset}');
    expect(first.left, closeTo(264, .01));
    expect(second.left - first.left, closeTo(112, .01));
    expect(last.left - second.left, closeTo(112, .01));
    expect(key('monthly-cell-$id-1'), findsNothing);
    expect(key('monthly-cell-$id-30'), findsNothing);
    expect(key('monthly-cell-${id + 1}-1'), findsOneWidget);
    expect(key('monthly-details-$id'), findsOneWidget);
    expect(find.text('5板+3箱'), findsOneWidget);
    expect(find.text('3板'), findsOneWidget);
    expect(global.offset, 0);
    expect(store.documents, saved);
    await captureDesktopUi(t, 'monthly-packed-month-details');
    await t.tap(key('monthly-cell-$id-31'));
    await t.pumpAndSettle();
    expect(find.text('8.31 订单来源'), findsOneWidget);
    expect(find.text('5板+3箱'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(Table), matching: find.text('203 箱 / 2436 件')),
        findsOneWidget);
    await t.ensureVisible(find.text('收起'));
    await t.tap(find.text('收起'));
    await t.pumpAndSettle();
    expect(stripController(t, key('monthly-cell-$id-2')).offset, 112);
    expect(global.offset, 0);
    expect(key('monthly-cell-$id-1'), findsOneWidget);
    print('RESTORE_ROW=112;GLOBAL=0;MONTH_TOTAL_UNCHANGED=true');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0, 519.0, 521.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('packed layout width $width scale $scale', (t) async {
        final (id, _) = await mount(t, width: width, height: 600, scale: scale);
        await t.ensureVisible(key('monthly-identity-$id'));
        await t.pumpAndSettle();
        await t.tap(key('monthly-identity-$id'));
        await t.pumpAndSettle();
        final first = t.getRect(key('monthly-cell-$id-2'));
        final second = t.getRect(key('monthly-cell-$id-10'));
        expect(second.left - first.left, closeTo(112 * scale, .01));
        expect(first.height, closeTo(88 * scale, .01));
        expect(t.getSize(key('monthly-details-$id')).width,
            lessThanOrEqualTo(720));
        expect(t.takeException(), isNull);
        await t.ensureVisible(find.text('收起'));
        await t.pumpAndSettle();
        await t.tap(find.text('收起'));
        await t.pumpAndSettle();
        expect(key('monthly-cell-$id-1'), findsOneWidget);
        print(
            'PACKED_LAYOUT width=$width scale=$scale cell=${first.size} overflow=false');
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      });
    }
  }
}
