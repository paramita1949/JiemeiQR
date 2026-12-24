// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';

void main() {
  testWidgets(
      'one range control replaces two fields and a separate apply button',
      (t) async {
    DateTimeRange? applied;
    var changes = 0;
    await t.pumpWidget(MaterialApp(
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate
        ],
        home: Scaffold(
            body: DesktopDateControl(
                value: null,
                onChanged: (r) {
                  applied = r;
                  changes++;
                }))));
    final single =
        find.byKey(const ValueKey('desktop-date-calendar')).evaluate().length ==
            1;
    final doubleInputs = find.byType(TextField).evaluate().isNotEmpty;
    final externalApply =
        find.byKey(const ValueKey('desktop-date-apply')).evaluate().isNotEmpty;
    print(
        'INLINE_DATES singleControl=$single doubleInputs=$doubleInputs externalApply=$externalApply');
    expect(single, true);
    expect(doubleInputs, false);
    expect(externalApply, false);
    await t.tap(find.byKey(const ValueKey('desktop-date-calendar')));
    await t.pumpAndSettle();
    expect(find.byType(DateRangePickerDialog), findsNothing);
    expect(find.byType(DesktopRangeCalendar), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('desktop-date-preset-近7天')));
    await t.pumpAndSettle();
    expect(changes, 1);
    expect(applied!.duration.inDays, 6);
    await t.pumpWidget(const SizedBox.shrink());
    expect(t.takeException(), isNull);
  });
}
