import 'desktop_navigation_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  testWidgets('S1 matching workspace roundtrip', (tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final store = MemoryDesktopStore();
    store.documents['workspace'] = '{"schemaVersion":2,"layouts":{}}';
    final prefs = await DesktopPreferences.load(store: store);
    final layout = await DesktopWorkspace.load(store: store);
    await tester.pumpWidget(MaterialApp(
        home: DesktopShell(
      database: db,
      preferences: prefs,
      workspace: layout,
      moduleBuilders: {'inventory': (_) => const Text('S1 inventory task')},
      onPrepareImport: () async {},
      onImportCompleted: ({bool seedIfEmpty = false}) async {},
    )));
    await tester.pumpAndSettle();
    final tabs = ['a', 'b', 'c']
        .where((id) =>
            find.byKey(ValueKey('desktop-workspace-$id')).evaluate().isNotEmpty)
        .length;
    layout.beginEdit();
    layout.remove('inventory');
    await tester.pumpAndSettle();
    if (tabs == 3) {
      await tester.tap(find.byKey(const ValueKey('desktop-workspace-b')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('desktop-workspace-c')));
      await tester.pumpAndSettle();
    }
    await navigateDesktop(tester, 'inventory');
    await tester.pumpAndSettle();
    final retained =
        layout.dirty && find.text('S1 inventory task').evaluate().isNotEmpty;
    final dialogs = find.byType(AlertDialog).evaluate().length;
    // ignore: avoid_print
    print('S1_PROBE tabs=$tabs retained=$retained dialogs=$dialogs');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    prefs.dispose();
    layout.dispose();
    await db.close();
    expect(tabs, 3);
    expect(retained, isTrue);
    expect(dialogs, 0);
  });
}
