import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';
import 'package:qrscan_windows/features/desktop/desktop_select.dart';

Widget host(Widget body) => MaterialApp(
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate
    ],
    home: Scaffold(body: body));
void main() {
  testWidgets(
      'date shortcut applies immediately; calendar is a real range dialog',
      (t) async {
    DateTimeRange? selected;
    await t.pumpWidget(
        host(DesktopDateControl(value: null, onChanged: (r) => selected = r)));
    await t.tap(find.byKey(const ValueKey('desktop-date-calendar')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('desktop-date-preset-今天')));
    await t.pumpAndSettle();
    expect(selected!.start, desktopDay(DateTime.now()));
    expect(selected!.end, selected!.start);
    await t.tap(find.byKey(const ValueKey('desktop-date-calendar')));
    await t.pumpAndSettle();
    expect(find.byType(DateRangePickerDialog), findsNothing);
    expect(find.byType(DesktopRangeCalendar), findsOneWidget);
    expect(find.byType(DropdownButton<DateTime>), findsNothing);
    await t.ensureVisible(find.text('取消'));
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(find.byType(DateRangePickerDialog), findsNothing);
    expect(find.byKey(const ValueKey('desktop-date-start')), findsNothing);
    expect(find.byKey(const ValueKey('desktop-date-apply')), findsNothing);
    expect(selected!.start, desktopDay(DateTime.now()));
    await t.pumpWidget(const SizedBox.shrink());
    expect(t.takeException(), isNull);
  });
  testWidgets('anchored menu fits the viewport and selects an explicit value',
      (t) async {
    t.view.physicalSize = const Size(700, 500);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    var selected = 'a';
    await t.pumpWidget(host(Align(
        alignment: Alignment.bottomRight,
        child: SizedBox(
            width: 180,
            child: DesktopSelect<String>(
                value: selected,
                options: const {'a': '创建时间 · 最新', 'b': '创建时间 · 最早'},
                label: '订单排序',
                onChanged: (v) => selected = v)))));
    await t.tap(find.byType(OutlinedButton));
    await t.pumpAndSettle();
    final item = find.widgetWithText(MenuItemButton, '创建时间 · 最早');
    expect(item, findsOneWidget);
    final box = t.getRect(item);
    expect(box.left, greaterThanOrEqualTo(0));
    expect(box.right, lessThanOrEqualTo(700));
    expect(box.bottom, lessThanOrEqualTo(500));
    await t.tap(item);
    await t.pumpAndSettle();
    expect(selected, 'b');
    expect(find.byType(MenuItemButton), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    expect(t.takeException(), isNull);
  });
}
