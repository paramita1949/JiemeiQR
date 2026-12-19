import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  for (final width in [768.0, 1024.0, 1280.0, 1440.0, 1920.0]) {
    testWidgets(
        'left navigation direct click and remaining canvas width $width',
        (t) async {
      t.view.physicalSize = Size(width, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final store = MemoryDesktopStore();
      final prefs = await DesktopPreferences.load(store: store);
      final collection = await DesktopWorkspaceCollection.load(store: store);
      final modules = [
        'orders',
        'inventory',
        'calendar',
        'delivery',
        'qr',
        'base',
        'transfer',
        'ai'
      ];
      await t.pumpWidget(MaterialApp(
          home: DesktopShell(
              database: db,
              preferences: prefs,
              workspaces: collection,
              moduleBuilders: {
                for (final module in modules)
                  module: (_) => Text('direct $module')
              },
              onPrepareImport: () async {},
              onImportCompleted: ({bool seedIfEmpty = false}) async {})));
      await t.pumpAndSettle();
      final expectedNav = width >= 1100 ? 186.0 : 76.0;
      expect(
          t
              .getSize(find.byKey(const ValueKey('desktop-module-navigation')))
              .width,
          expectedNav);
      expect(
          t.getSize(find.byType(DesktopCanvas)).width, width - expectedNav - 1);
      expect(
          find.byKey(const ValueKey('desktop-component-calls')), findsNothing);
      final original =
          collection.active.layout.widgets.map((c) => c.toJson()).toList();
      collection.active.layout.beginEdit();
      collection.active.layout.remove('inventory');
      for (final module in modules) {
        final nav = find.byKey(ValueKey('desktop-nav-$module'));
        await t.ensureVisible(nav);
        await t.tap(nav);
        await t.pumpAndSettle();
        expect(find.text('direct $module'), findsOneWidget);
        expect(find.byType(PopupMenuItem<String>), findsNothing);
        expect(collection.active.layout.dirty, true);
        expect(find.byKey(const ValueKey('desktop-workspace-c')), findsNothing);
      }
      await t.tap(find.byKey(const ValueKey('desktop-return-canvas')));
      await t.pumpAndSettle();
      expect(
          t.getSize(find.byType(DesktopCanvas)).width, width - expectedNav - 1);
      collection.active.layout.cancel();
      await t.pumpAndSettle();
      expect(collection.active.layout.widgets.map((c) => c.toJson()).toList(),
          original);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      collection.dispose();
      prefs.dispose();
      await db.close();
    });
  }
}
