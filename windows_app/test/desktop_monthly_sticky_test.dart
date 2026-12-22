// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'desktop_monthly_report_test.dart' as monthly;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('one shared horizontal bar instead of a scrollbar on every row',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await monthly.seed(db, rows: 45);
    t.view.physicalSize = const Size(1366, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopMonthlyReport(
                database: db,
                initialMonth: DateTime(2026, 7),
                onOpenOrder: (_) {})))));
    await t.pumpAndSettle();
    expect(find.byType(Scrollbar), findsOneWidget);
    final header = find.byKey(const ValueKey('monthly-day-1'));
    final before = t.getRect(header);
    await t.drag(find.byType(ListView), const Offset(0, -500));
    await t.pumpAndSettle();
    expect(t.getRect(header), before);
    await captureDesktopUi(t, 'monthly-one-bar-scrolled');
    print('HORIZONTAL_BARS=1; INTERNAL_VERTICAL_HEADER_FIXED=true');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await db.close();
  });
  testWidgets(
      'tall workspace monthly panel keeps toolbar headers and totals visible',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await monthly.seed(db, rows: 100);
    final model = await DesktopWorkspace.load(store: MemoryDesktopStore());
    model.beginEdit();
    for (final c in model.widgets.toList()) {
      model.remove(c.id);
    }
    final id = model.addAt('monthly-report')!;
    model.place(id, const Rect.fromLTWH(24, 24, 900, 2200),
        allowCollision: true);
    await model.save();
    final original = model.geometry(model.widgets.single);
    t.view.physicalSize = const Size(1366, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopCanvas(
                workspace: model,
                compactCards: true,
                componentBuilder: (_) => DesktopMonthlyReport(
                    database: db,
                    initialMonth: DateTime(2026, 7),
                    onOpenOrder: (_) {}))))));
    await t.pumpAndSettle();
    final outer = t
        .widget<SingleChildScrollView>(find
            .byWidgetPredicate((w) =>
                w is SingleChildScrollView &&
                w.scrollDirection == Axis.vertical)
            .first)
        .controller!;
    for (final offset in [400.0, 1000.0]) {
      outer.jumpTo(offset);
      await t.pumpAndSettle();
      final header = find.byKey(const ValueKey('monthly-day-1'));
      expect(find.byKey(const ValueKey('monthly-month')).hitTestable(),
          findsOneWidget);
      expect(header.hitTestable(), findsOneWidget);
      expect(find.text('每日合计').hitTestable(), findsOneWidget);
      expect(t.getRect(header).top, greaterThanOrEqualTo(0));
      expect(t.getRect(header).bottom, lessThan(300));
      expect(model.geometry(model.widgets.single), original);
      final before = t.getRect(header);
      await t.drag(find.byType(ListView), const Offset(0, -400));
      await t.pumpAndSettle();
      expect(t.getRect(header), before);
      expect(t.takeException(), isNull);
      print(
          'OUTER_OFFSET=$offset; HEADER=${t.getRect(header)}; SAVED_GEOMETRY_UNCHANGED=true');
    }
    await captureDesktopUi(t, 'monthly-workspace-pinned');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await db.close();
    model.dispose();
  });
}
