import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  testWidgets('whole content canvas calls existing module components',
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
              'calendar': (_) => const Text('existing calendar called')
            },
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {})));
    await t.pumpAndSettle();
    final canvasWidth = t.getSize(find.byType(DesktopCanvas)).width;
    final left = t.getTopLeft(find.byType(DesktopCanvas)).dx;
    final registered = desktopWidgetTitles.containsKey('calendar');
    layout.beginEdit();
    layout.addAt('calendar');
    await t.pumpAndSettle();
    final added = layout.widgets.any((c) => c.type == 'calendar');
    await layout.save();
    await t.pumpAndSettle();
    final open = find.byKey(const ValueKey('desktop-component-open-calendar'));
    if (open.evaluate().isNotEmpty) {
      await t.ensureVisible(open);
      await t.tap(open);
      await t.pumpAndSettle();
    }
    final called = find.text('existing calendar called').evaluate().isNotEmpty;
    // ignore: avoid_print
    print(
        'COMPONENT_PROBE width=$canvasWidth left=$left registered=$registered added=$added called=$called');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    prefs.dispose();
    layout.dispose();
    await db.close();
    expect(canvasWidth, 1253);
    expect(left, 187);
    expect(registered, true);
    expect(added, true);
    expect(called, true);
  });
}
