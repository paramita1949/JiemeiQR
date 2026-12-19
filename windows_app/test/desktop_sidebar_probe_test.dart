import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  testWidgets(
      'left module directly opens without menu and retains canvas draft',
      (t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final store = MemoryDesktopStore();
    final prefs = await DesktopPreferences.load(store: store);
    final layout = await DesktopWorkspace.load(store: store);
    await t.pumpWidget(MaterialApp(
        home: DesktopShell(
            database: db,
            preferences: prefs,
            workspace: layout,
            moduleBuilders: {
              'inventory': (_) => const Text('sidebar inventory called')
            },
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {})));
    await t.pumpAndSettle();
    final nav = find.byKey(const ValueKey('desktop-nav-inventory'));
    final direct = nav.evaluate().isNotEmpty;
    final menu = find
        .byKey(const ValueKey('desktop-component-calls'))
        .evaluate()
        .isNotEmpty;
    final available = t.getSize(find.byType(DesktopCanvas)).width;
    layout.beginEdit();
    layout.remove('inventory');
    await t.pumpAndSettle();
    if (direct) {
      await t.tap(nav);
      await t.pumpAndSettle();
    }
    final called = find.text('sidebar inventory called').evaluate().isNotEmpty;
    final draft = layout.dirty;
    final tabs =
        find.byKey(const ValueKey('desktop-workspace-c')).evaluate().isNotEmpty;
    // ignore: avoid_print
    print(
        'SIDEBAR_PROBE direct=$direct menu=$menu width=$available called=$called draft=$draft tabs=$tabs');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    prefs.dispose();
    layout.dispose();
    await db.close();
    expect(direct, true);
    expect(menu, false);
    expect(called, true);
    expect(draft, true);
    expect(tabs, false);
    expect(available, 1253);
  });
}
