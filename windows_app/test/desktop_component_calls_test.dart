import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_navigation_helper.dart';

void main() {
  test('all business registrations add persist reload as layout only',
      () async {
    final store = MemoryDesktopStore();
    final collection = await DesktopWorkspaceCollection.load(store: store);
    final w = collection.active.layout;
    w.beginEdit();
    for (final type in desktopComponentModules.keys) {
      w.addAt(type);
    }
    await w.save();
    final reloaded = await DesktopWorkspaceCollection.load(store: store);
    for (final type in desktopComponentModules.keys) {
      expect(reloaded.active.layout.widgets.any((c) => c.type == type), true);
    }
    expect(reloaded.active.task.module, 'home');
    reloaded.dispose();
    collection.dispose();
  });
  testWidgets(
      'UI add calendar component invokes existing builder and returns to full canvas',
      (t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final store = MemoryDesktopStore();
    final prefs = await DesktopPreferences.load(store: store);
    final collection = await DesktopWorkspaceCollection.load(store: store);
    await t.pumpWidget(MaterialApp(
        home: DesktopShell(
            database: db,
            preferences: prefs,
            workspaces: collection,
            moduleBuilders: {
              for (final module in desktopComponentModules.values)
                module: (_) => Text('called $module')
            },
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {})));
    await t.pumpAndSettle();
    expect(t.getSize(find.byType(DesktopCanvas)).width, 1253);
    await t.tap(find.byKey(const ValueKey('desktop-edit-components')));
    await t.pumpAndSettle();
    final add = find.byKey(const ValueKey('canvas-add-calendar'));
    final library = find.descendant(
        of: find.byKey(const ValueKey('desktop-component-library')),
        matching: find.byType(Scrollable));
    expect(library, findsOneWidget);
    // A touch drag on a Draggable card starts component dragging; desktop users
    // scroll this library with the mouse wheel instead.
    for (var i = 0; i < 16 && add.hitTestable().evaluate().isEmpty; i++) {
      await t.sendEventToBinding(PointerScrollEvent(
          position: t.getCenter(library), scrollDelta: const Offset(0, 240)));
      await t.pumpAndSettle();
    }
    expect(add, findsOneWidget);
    await t.ensureVisible(add);
    await t.pumpAndSettle();
    await t.tap(add);
    await t.pumpAndSettle();
    expect(collection.active.layout.widgets.any((c) => c.type == 'calendar'),
        true);
    await t.tap(find.byKey(const ValueKey('desktop-lock-layout')));
    await t.pumpAndSettle();
    final open = find.byKey(const ValueKey('desktop-component-open-calendar'));
    await t.ensureVisible(open);
    await t.tap(open);
    await t.pumpAndSettle();
    expect(find.text('called calendar'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('desktop-return-canvas')));
    await t.pumpAndSettle();
    expect(t.getSize(find.byType(DesktopCanvas)).width, 1253);
    for (final module in desktopComponentModules.values) {
      await navigateDesktop(t, module);
      await t.pumpAndSettle();
      expect(find.text('called $module'), findsOneWidget);
      expect(find.byType(DesktopCanvas), findsNothing);
    }
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    collection.dispose();
    prefs.dispose();
    await db.close();
  });
}
