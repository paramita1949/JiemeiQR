// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printing/printing.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'desktop_monthly_report_test.dart' as monthly;
import 'desktop_order_labels_test.dart' show fixture;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final check in ['date', 'zero', 'yellow', 'bar', 'detail']) {
    testWidgets('monthly requested $check', (t) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final id = (await monthly.seed(db, rows: 2)).$1;
      await t.pumpWidget(captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          home: Scaffold(
              body: DesktopMonthlyReport(
                  database: db,
                  initialMonth: DateTime(2026, 7),
                  onOpenOrder: (_) {})))));
      await t.pumpAndSettle();
      try {
        if (check == 'date') {
          final date = find.byKey(ValueKey('monthly-row-date-$id-1'));
          expect(date, findsOneWidget);
          final before = t.getTopLeft(date).dx;
          final cell = find.byKey(ValueKey('monthly-cell-$id-1'));
          final x = t.getTopLeft(cell).dx;
          await t.drag(cell, const Offset(-220, 0));
          await t.pumpAndSettle();
          expect(t.getTopLeft(date).dx - before,
              closeTo(t.getTopLeft(cell).dx - x, 1));
          expect(t.getTopLeft(date).dx, lessThan(before));
        }
        if (check == 'zero') {
          final total = find.byKey(const ValueKey('monthly-day-total-2'));
          expect(t.widget<Text>(total).data, '');
        }
        if (check == 'yellow') {
          final box =
              t.widget<Container>(find.byKey(ValueKey('monthly-filled-$id-1')));
          expect(
              (box.decoration as BoxDecoration).color, const Color(0xfffff3b0));
        }
        if (check == 'bar') expect(find.byType(Scrollbar), findsWidgets);
        if (check == 'detail') {
          await t.tap(find.byKey(ValueKey('monthly-identity-$id')));
          await t.pumpAndSettle();
          expect(t.widget<Table>(find.byType(Table)).children.first.key,
              ValueKey('monthly-source-header-$id'));
        }
        print('OBSERVED_MONTHLY_$check=PASS');
      } finally {
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        await db.close();
      }
    });
  }
  testWidgets('centered concise summary and properties', (t) async {
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: fixture(1000),
                services: DesktopLabelServices(
                    layoutStore: MemoryDesktopStore(),
                    listPrinters: () async => [],
                    readResume: (_) async => null,
                    saveResume: (_, __) async {}))))));
    await t.pumpAndSettle();
    expect(find.text('箱数 1000    组数 500'), findsOneWidget);
    expect(find.byKey(const ValueKey('label-properties')), findsOneWidget);
    expect(find.byKey(const ValueKey('label-column-gap')), findsNothing);
    print('OBSERVED_SUMMARY=PASS');
  });
  testWidgets('printer persists across dialog recreation', (t) async {
    final store = MemoryDesktopStore();
    const printer =
        Printer(url: 'fixture://hanin', name: '汉印', isAvailable: true);
    Widget app() => MaterialApp(
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: fixture(5),
                services: DesktopLabelServices(
                    layoutStore: store,
                    listPrinters: () async => [printer],
                    readResume: (_) async => null,
                    saveResume: (_, __) async {}))));
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    t
        .widget<DropdownButtonFormField<Printer>>(
            find.byKey(const ValueKey('label-printers')))
        .onChanged!(printer);
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    expect(
        t
            .widget<DropdownButtonFormField<Printer>>(
                find.byKey(const ValueKey('label-printers')))
            .initialValue
            ?.url,
        printer.url);
    print('OBSERVED_PRINTER_REOPEN=PASS');
  });
}
