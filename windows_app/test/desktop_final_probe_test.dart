// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  testWidgets('native QR new order global search final desktop behavior',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory()),
        store = MemoryDesktopStore();
    final prefs = await DesktopPreferences.load(store: store),
        c = await DesktopWorkspaceCollection.load(store: store);
    await t.binding.setSurfaceSize(const Size(1600, 1000));
    await t.pumpWidget(MaterialApp(
        home: DesktopShell(
            database: db,
            preferences: prefs,
            workspaces: c,
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {})));
    await t.pumpAndSettle();
    final search = find
        .byKey(const ValueKey('desktop-global-search'))
        .evaluate()
        .isNotEmpty;
    await t.tap(find.byKey(const ValueKey('desktop-nav-qr')));
    await t.pumpAndSettle();
    final qr =
        find.byKey(const ValueKey('desktop-qr-preview')).evaluate().isNotEmpty;
    await t.tap(find.byKey(const ValueKey('desktop-nav-orders')));
    await t.pumpAndSettle();
    await t.tap(find.text('新建订单'));
    await t.pumpAndSettle();
    final create =
        find.byKey(const ValueKey('desktop-new-order')).evaluate().isNotEmpty;
    final modal = find.byType(AlertDialog).evaluate().isNotEmpty;
    print(
        'FINAL_DESKTOP_PROBE qr=$qr create=$create globalSearch=$search modal=$modal');
    await t.pumpWidget(const SizedBox());
    c.dispose();
    prefs.dispose();
    await db.close();
    await t.binding.setSurfaceSize(null);
    expect(qr && create && search && !modal, true);
  });
}
