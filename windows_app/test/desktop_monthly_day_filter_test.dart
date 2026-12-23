// ignore_for_file: avoid_print
import 'dart:io';
import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'desktop_monthly_report_test.dart' show seed;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  test('file store concurrent owners serialize same document', () async {
    final root = await Directory.systemTemp.createTemp('monthly-write-race-');
    addTearDown(() => root.delete(recursive: true));
    final first = FileDesktopPreferenceStore(directory: () async => root);
    final second = FileDesktopPreferenceStore(directory: () async => root);
    final errors = <Object>[];
    await Future.wait([
      for (var i = 0; i < 24; i++)
        (i.isEven ? first : second)
            .write('monthly-position', '{"index":$i}')
            .catchError((Object e) {
          errors.add(e);
        })
    ]);
    print(
        'CONCURRENT_WRITES failures=${errors.length} firstError=${errors.firstOrNull}');
    expect(errors, isEmpty);
    await first.write('monthly-position', '{"index":24}');
    expect(await second.read('monthly-position'), '{"index":24}');
    expect(
        await File('${root.path}/desktop/monthly-position.json.tmp').exists(),
        isFalse);
    expect(
        await File('${root.path}/desktop/monthly-position.json.bak').exists(),
        isFalse);
  });
  testWidgets(
      'daily total toggles only shipped batches; compact dates highlight',
      (t) async {
    t.view.physicalSize = const Size(1366, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final (batch, _) = await seed(db, rows: 4);
    await (db.update(db.stockMovements)
          ..where(
              (m) => m.batchId.equals(batch + 2) | m.batchId.equals(batch + 3)))
        .write(
            StockMovementsCompanion(movementDate: Value(DateTime(2026, 7, 2))));
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopMonthlyReport(
                database: db,
                initialMonth: DateTime(2026, 7),
                preferenceStore: MemoryDesktopStore(),
                onOpenOrder: (_) {})))));
    await t.pumpAndSettle();
    final total = find.byKey(const ValueKey('monthly-day-total-1'));
    final before = find
        .byWidgetPredicate((w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('monthly-row-') &&
            w is Column)
        .evaluate()
        .length;
    await t.tap(total);
    await t.pumpAndSettle();
    final after = find
        .byWidgetPredicate((w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('monthly-row-') &&
            w is Column)
        .evaluate()
        .length;
    print('DAY_FILTER rows=$before->$after');
    expect(after, 2);
    expect(before, 4);
    expect(find.byKey(ValueKey('monthly-row-${batch + 2}')), findsNothing);
    expect(t.widget<Text>(find.byKey(const ValueKey('monthly-total'))).data,
        '20 箱 / 240 件');
    await t.tap(total);
    await t.pumpAndSettle();
    expect(find.byKey(ValueKey('monthly-row-${batch + 2}')), findsOneWidget);
    final date = find.byKey(ValueKey('monthly-row-date-$batch-1'));
    final backgrounds = find
        .ancestor(of: date, matching: find.byType(Container))
        .evaluate()
        .map((e) => e.widget as Container)
        .map((w) =>
            w.color ??
            (w.decoration is BoxDecoration
                ? (w.decoration as BoxDecoration).color
                : null));
    expect(backgrounds, contains(const Color(0xfffff3b0)));
    final filled = find.byKey(ValueKey('monthly-cell-$batch-1'));
    print('COMPACT_ROW height=${t.getSize(filled).height}');
    expect(t.getSize(filled).height, 88);
    await t.tap(filled);
    await t.pumpAndSettle();
    expect(find.text('板数'), findsOneWidget);
    expect(find.text('5箱'), findsOneWidget);
    await captureDesktopUi(t, 'monthly-day-filter-compact');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
