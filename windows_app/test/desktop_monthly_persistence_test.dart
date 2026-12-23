// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  testWidgets(
      'real workspace collection remembers June through navigation and restart',
      (t) async {
    final disk = MemoryDesktopStore();
    await disk.write(
        'workspace', jsonEncode({'schemaVersion': 2, 'layouts': {}}));
    var collection = await DesktopWorkspaceCollection.load(store: disk);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      collection.dispose();
      await db.close();
    });
    Widget app() => MaterialApp(
        home: Scaffold(
            body: DesktopMonthlyReport(
                database: db,
                initialMonth: DateTime(2026, 12),
                preferenceStore: collection.active.layout.store,
                preferenceKey: 'monthly-report-monthly',
                onOpenOrder: (_) {})));
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    for (var i = 0; i < 6; i++) {
      await t.tap(find.byKey(const ValueKey('monthly-previous')));
      await t.pumpAndSettle();
    }
    expect(find.text('2026年 6月'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    final raw =
        await collection.active.layout.store.read('monthly-report-monthly');
    print(
        'WORKSPACE_SAVED_MONTH=${raw == null ? "null" : jsonDecode(raw)["month"]}');
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    print('NAVIGATION_JUNE=${find.text("2026年 6月").evaluate().isNotEmpty}');
    expect(find.text('2026年 6月'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    collection.dispose();
    collection = await DesktopWorkspaceCollection.load(store: disk);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    print(
        'COLLECTION_RESTART_JUNE=${find.text("2026年 6月").evaluate().isNotEmpty}');
    expect(find.text('2026年 6月'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  test('month remembered by fresh disk store and fresh workspace collection',
      () async {
    final root = await Directory.systemTemp.createTemp('qrscan-month-memory-');
    addTearDown(() => root.delete(recursive: true));
    var disk = FileDesktopPreferenceStore(directory: () async => root);
    await disk.write('workspace', '{"schemaVersion":2,"layouts":{}}');
    var c = await DesktopWorkspaceCollection.load(store: disk);
    const name = 'monthly-report-monthly';
    const june = '{"month":"2026-06-01T00:00:00.000","positions":{}}';
    await c.active.layout.store.write(name, june);
    c.dispose();
    disk = FileDesktopPreferenceStore(directory: () async => root);
    c = await DesktopWorkspaceCollection.load(store: disk);
    addTearDown(c.dispose);
    final saved = await c.active.layout.store.read(name);
    print('FRESH_DISK_SAVED_MONTH=$saved');
    expect(saved, june);
  });
  test('workspace month documents isolated, clone clean and errors observable',
      () async {
    final store = MemoryDesktopStore()
      ..documents['workspace'] = '{"schemaVersion":2,"layouts":{}}';
    final c = await DesktopWorkspaceCollection.load(store: store);
    addTearDown(c.dispose);
    final a = c.entries.firstWhere((x) => x.id == 'a').layout.store;
    final b = c.entries.firstWhere((x) => x.id == 'b').layout.store;
    const name = 'monthly-report-monthly';
    const june = '{"month":"2026-06-01T00:00:00.000","positions":{}}';
    await a.write(name, june);
    expect(await a.read(name), june);
    expect(await b.read(name), isNull);
    await c.clone('a');
    expect(await c.active.layout.store.read(name), isNull);
    final reload = await DesktopWorkspaceCollection.load(store: store);
    addTearDown(reload.dispose);
    expect(
        await reload.entries
            .firstWhere((x) => x.id == 'a')
            .layout
            .store
            .read(name),
        june);
    store.failWrite = true;
    await expectLater(a.write(name, june), throwsA(isA<FileSystemException>()));
    print(
        'WORKSPACE_ISOLATION=true;CLONE_CLEAN=true;RESTART_PERSISTED=true;WRITE_ERROR_OBSERVABLE=true');
  });
}
