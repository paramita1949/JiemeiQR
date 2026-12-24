import 'desktop_ui_capture.dart';
// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets(
      'desktop range dialog uses a fixed calendar and exact date inputs',
      (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    DateTimeRange? applied;
    var calls = 0;
    var basis = true;
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate
        ],
        home: Scaffold(
            body: DesktopDateControl(
                value: DateTimeRange(
                    start: DateTime(2026, 8, 1), end: DateTime(2026, 8, 31)),
                createdDate: true,
                onDateBasisChanged: (v) => basis = v,
                onChanged: (v) {
                  applied = v;
                  calls++;
                })))));
    await t.tap(find.byKey(const ValueKey('desktop-date-calendar')));
    await t.pumpAndSettle();
    print(
        'FIXED_CALENDARS=${find.byType(DesktopRangeCalendar).evaluate().length};SCROLLING_RANGE_DIALOGS=${find.byType(DateRangePickerDialog).evaluate().length}');
    await captureDesktopUi(t, 'date-panel');
    expect(find.byType(DateRangePickerDialog), findsNothing);
    expect(find.byType(DesktopRangeCalendar), findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-date-start')), findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-date-end')), findsOneWidget);
    await t.tap(find.text('运单日期'));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('desktop-date-start')), '2026-08-10');
    await t.enterText(
        find.byKey(const ValueKey('desktop-date-end')), '2026-08-09');
    await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
    await t.pumpAndSettle();
    expect(find.text('开始日期不能晚于结束日期'), findsOneWidget);
    expect(calls, 0);
    await t.enterText(
        find.byKey(const ValueKey('desktop-date-end')), '2026-09-09');
    await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
    await t.pumpAndSettle();
    expect(applied!.start, DateTime(2026, 8, 10));
    expect(applied!.end, DateTime(2026, 9, 9));
    expect(calls, 1);
    expect(basis, false);
    expect(t.takeException(), isNull);
  });

  testWidgets('cancel does not apply basis or dates and presets apply once',
      (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    var changes = 0, basisChanges = 0;
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        debugShowCheckedModeBanner: false,
        home: Scaffold(
            body: DesktopDateControl(
                value: null,
                createdDate: true,
                onDateBasisChanged: (_) => basisChanges++,
                onChanged: (_) => changes++)))));
    await t.tap(find.byKey(const ValueKey('desktop-date-calendar')));
    await t.pumpAndSettle();
    await t.tap(find.text('运单日期'));
    await t.pumpAndSettle();
    expect(find.text('取消').hitTestable(), findsOneWidget);
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(changes, 0);
    expect(basisChanges, 0);
    await t.tap(find.byKey(const ValueKey('desktop-date-calendar')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('desktop-date-preset-近7天')));
    await t.pumpAndSettle();
    expect(changes, 1);
    expect(basisChanges, 1);
    expect(find.byType(Dialog), findsNothing);
    expect(t.takeException(), isNull);
  });
}
