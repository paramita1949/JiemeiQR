import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  testWidgets('user creates named tab instead of fixed ABC', (t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final store = MemoryDesktopStore();
    final prefs = await DesktopPreferences.load(store: store);
    await t.pumpWidget(MaterialApp(
        home: DesktopShell(
            database: db,
            preferences: prefs,
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {})));
    await t.pumpAndSettle();
    final initial = find
        .byWidgetPredicate((w) =>
            w is TextButton &&
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('desktop-workspace-'))
        .evaluate()
        .length;
    final add = find.byKey(const ValueKey('desktop-add-workspace'));
    final canCreate = add.evaluate().isNotEmpty;
    if (canCreate) {
      await t.tap(add);
      await t.pumpAndSettle();
      await t.enterText(
          find.byKey(const ValueKey('desktop-workspace-name')), '仓库复核');
      await t.tap(find.widgetWithText(FilledButton, '创建'));
      await t.pumpAndSettle();
    }
    final named = find.text('仓库复核').evaluate().isNotEmpty;
    final nav = find
        .byKey(const ValueKey('desktop-nav-inventory'))
        .evaluate()
        .isNotEmpty;
    // ignore: avoid_print
    print(
        'TABS_PROBE initial=$initial create=$canCreate named=$named sidebar=$nav');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    prefs.dispose();
    await db.close();
    expect(initial, 1);
    expect(canCreate, true);
    expect(named, true);
    expect(nav, true);
  });
}
