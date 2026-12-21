// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'windows_update_test.dart' show release;

void main() {
  testWidgets(
      'sidebar update entry and new release reminder use Windows controller',
      (t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final p = await DesktopPreferences.load(store: MemoryDesktopStore());
    final c = WindowsUpdateController(WindowsUpdateService(
        currentVersion: '4.7.37',
        releaseLoader: () async => [release('4.7.39')]));
    await t.pumpWidget(MaterialApp(
        home: DesktopShell(
            database: db,
            preferences: p,
            updateController: c,
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {})));
    await t.pumpAndSettle();
    await c.check();
    await t.pumpAndSettle();
    expect(find.text('电脑版有新版本 4.7.39'), findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-check-update')), findsOneWidget);
    await t.tap(find.text('查看更新'));
    await t.pumpAndSettle();
    expect(find.text('程序更新'), findsOneWidget);
    expect(find.text('发现新版本 4.7.39'), findsOneWidget);
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 5));
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    c.dispose();
    p.dispose();
    await db.close();
  });
  testWidgets('base code navigation follows finished inventory immediately',
      (t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final p = await DesktopPreferences.load(store: MemoryDesktopStore());
    await t.pumpWidget(MaterialApp(
        home: DesktopShell(
            database: db,
            preferences: p,
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {},
            moduleBuilders: {
          'base': (_) => const Text('成品编码业务'),
          'inventory': (_) => const Text('库存业务')
        })));
    await t.pumpAndSettle();
    final inventory = find.byKey(const ValueKey('desktop-nav-inventory'));
    final base = find.byKey(const ValueKey('desktop-nav-base'));
    final delivery = find.byKey(const ValueKey('desktop-nav-delivery'));
    print(
        'NAV inventory=${t.getCenter(inventory).dy};base=${t.getCenter(base).dy};delivery=${t.getCenter(delivery).dy}');
    expect(t.getCenter(base).dy, greaterThan(t.getCenter(inventory).dy));
    expect(t.getCenter(base).dy, lessThan(t.getCenter(delivery).dy));
    await t.tap(base);
    await t.pumpAndSettle();
    expect(find.text('成品编码业务'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    p.dispose();
    await db.close();
  });
}
