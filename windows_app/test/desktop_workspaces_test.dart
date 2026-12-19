import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  late MemoryDesktopStore store;
  late DesktopWorkspaceCollection collection;
  setUp(() async {
    store = MemoryDesktopStore();
    store.documents['workspace'] = '{"schemaVersion":2,"layouts":{}}';
    collection = await DesktopWorkspaceCollection.load(store: store);
  });
  tearDown(() => collection.dispose());
  test('AC01 stable A B C and C initially active', () {
    expect(collection.entries.map((e) => e.id), ['a', 'b', 'c']);
    expect(collection.activeId, 'c');
    expect(collection.active.task.module, 'home');
  });
  test('AC02 tab switching retains each draft geometry history and task', () {
    collection.select('a');
    final a = collection.active;
    a.layout.beginEdit();
    a.layout.remove('inventory');
    a.task.open('orders');
    a.task.orderQuery = '历史商家';
    a.task.selectedOrderId = 18;
    collection.select('b');
    final b = collection.active;
    b.layout.beginEdit();
    b.layout.remove('order-trend');
    b.task.orderQuery = '另一个商家';
    collection.select('a');
    expect(collection.active, same(a));
    expect(a.layout.widgets.any((c) => c.id == 'inventory'), false);
    expect(a.layout.canUndo, true);
    expect(b.layout.dirty, true);
    expect(a.task.selectedOrderId, 18);
    expect(a.task.orderQuery, '历史商家');
    a.layout.undo();
    expect(a.layout.widgets.any((c) => c.id == 'inventory'), true);
    expect(b.layout.widgets.any((c) => c.id == 'order-trend'), false);
  });
  test('saving A excludes B draft but does not clear its history', () async {
    collection.select('b');
    final b = collection.active;
    b.layout.beginEdit();
    b.layout.remove('inventory');
    collection.select('a');
    final a = collection.active;
    a.layout.beginEdit();
    a.layout.remove('order-trend');
    await a.layout.save();
    expect(a.layout.editing, false);
    expect(b.layout.dirty, true);
    expect(b.layout.canUndo, true);
    final loaded = await DesktopWorkspaceCollection.load(store: store);
    expect(
        loaded.entries
            .firstWhere((e) => e.id == 'a')
            .layout
            .widgets
            .any((e) => e.id == 'order-trend'),
        false);
    expect(
        loaded.entries
            .firstWhere((e) => e.id == 'b')
            .layout
            .widgets
            .any((e) => e.id == 'inventory'),
        true);
    loaded.dispose();
  });
  test('AC03 rename reorder stable identity close checks hidden dirty tasks',
      () async {
    final b = collection.entries[1];
    b.task.drafts['order'] = {'boxes': 9};
    await collection.rename('b', '补货观察');
    await collection.reorder('b', -1);
    expect(collection.entries.first, same(b));
    expect(b.id, 'b');
    expect(b.title, '补货观察');
    expect(await collection.close('b'), false);
    expect(await collection.close('b', discardConfirmed: true), true);
    await collection.close('a');
    expect(await collection.close('c'), false);
  });
  test('clone copies displayed layout but never session or drafts', () async {
    final source = collection.active;
    source.layout.beginEdit();
    source.layout.remove('inventory');
    source.task.orderQuery = 'PRIVATE';
    source.task.selectedOrderId = 42;
    source.task.drafts['TOKEN'] = 'NOT A LAYOUT FIELD';
    source.task.open('orders');
    await collection.clone('c');
    expect(collection.active.id, isNot('c'));
    expect(collection.active.layout.widgets.any((e) => e.id == 'inventory'),
        false);
    expect(collection.active.task.orderQuery, '');
    expect(collection.active.task.selectedOrderId, null);
    expect(collection.active.task.drafts, isEmpty);
    expect(collection.active.task.module, 'home');
    expect(store.documents['workspaces'], isNot(contains('PRIVATE')));
    expect(store.documents['workspaces'], isNot(contains('TOKEN')));
    expect(source.layout.dirty, true);
  });
  test(
      'AC05 save failure retains draft and stored bytes and rename failure retains title',
      () async {
    await collection.rename('c', '主工作台');
    final original = store.documents['workspaces'];
    collection.active.layout.beginEdit();
    collection.active.layout.remove('inventory');
    store.failWrite = true;
    await expectLater(
        collection.active.layout.save(), throwsA(isA<FileSystemException>()));
    expect(collection.active.layout.dirty, true);
    expect(collection.active.layout.saving, false);
    expect(store.documents['workspaces'], original);
    await expectLater(
        collection.rename('c', '错误成功'), throwsA(isA<FileSystemException>()));
    expect(collection.active.title, '主工作台');
    await expectLater(
        collection.close('a'), throwsA(isA<FileSystemException>()));
    expect(collection.entries.length, 3);
  });
  test('AC04 position lock blocks geometry but explicit remove supports undo',
      () {
    final w = collection.active.layout;
    w.beginEdit();
    final card = w.widgets.first;
    w.togglePositionLock(card.id);
    final locked = w.widgets.first;
    expect(w.place(card.id, const Rect.fromLTWH(24, 24, 1000, 200)), false);
    w.remove(card.id);
    expect(w.widgets.any((e) => e.id == card.id), false);
    w.undo();
    expect(w.widgets.first.toJson(), locked.toJson());
  });
  test('AC07 chart instances and tabs retain independent period title geometry',
      () async {
    final c = collection.active.layout;
    c.beginEdit();
    c.addAt('order-trend');
    final charts = c.widgets.where((e) => e.type == 'order-trend').toList();
    c.configure(charts.first.id, title: '周订单', period: 'week');
    c.configure(charts.last.id, title: '月订单', period: 'month');
    await c.save();
    collection.select('b');
    final b = collection.active.layout;
    b.beginEdit();
    b.configure('order-trend', title: 'B趋势', period: 'month');
    collection.select('c');
    expect(c.widgets.firstWhere((e) => e.id == charts.first.id).period, 'week');
    expect(c.widgets.firstWhere((e) => e.id == charts.last.id).period, 'month');
    expect(b.widgets.firstWhere((e) => e.id == 'order-trend').title, 'B趋势');
  });
  for (final version in [1, 2]) {
    test(
        'AC08 migrate schema version $version preserves raw and unknown config',
        () async {
      collection.dispose();
      final raw = jsonEncode({
        'schemaVersion': version,
        'preset': 'a',
        'vendor': {'keep': 7},
        'layouts': {
          'a': [
            {
              'type': 'future',
              'id': 'unknown-a',
              'raw': {'x': 8}
            }
          ],
          'c': [
            {
              'type': 'order-trend',
              'id': 'custom-c',
              'period': 'month',
              'custom': true
            }
          ]
        }
      });
      store.documents['workspace'] = raw;
      collection = await DesktopWorkspaceCollection.load(store: store);
      expect(collection.activeId, 'c');
      expect(collection.entries.first.layout.widgets.single.id, 'unknown-a');
      expect(collection.active.layout.widgets.single.id, 'custom-c');
      expect(collection.entries[1].layout.widgets.length, greaterThan(1));
      collection.active.layout.beginEdit();
      await collection.active.layout.save();
      expect(store.documents['workspaces-before-s1'], raw);
      expect(store.documents['workspace'], raw);
      final reloaded = await DesktopWorkspaceCollection.load(store: store);
      expect(
          reloaded.entries.first.layout.widgets.single.extra['raw'], {'x': 8});
      expect(reloaded.active.layout.savedDocument['vendor'], {'keep': 7});
      reloaded.dispose();
    });
  }
  test('AC08 corrupt collection is backed up exactly before replacement',
      () async {
    collection.dispose();
    store.documents['workspaces'] = '{invalid UTF8中文';
    collection = await DesktopWorkspaceCollection.load(store: store);
    expect(collection.warning, isNotNull);
    await collection.rename('c', '修复布局');
    expect(store.documents['workspaces-before-s1'], '{invalid UTF8中文');
    expect(jsonDecode(store.documents['workspaces']!)['schemaVersion'], 3);
  });
  for (final name in ['workspace', 'workspaces']) {
    test('AC08 future $name never overwritten', () async {
      collection.dispose();
      final raw = jsonEncode({'schemaVersion': 99, 'opaque': 'future'});
      store.documents[name] = raw;
      collection = await DesktopWorkspaceCollection.load(store: store);
      expect(collection.locked, true);
      await expectLater(collection.rename('c', 'overwrite'), throwsStateError);
      collection.active.layout.beginEdit();
      collection.active.layout.remove('inventory');
      await expectLater(collection.active.layout.save(), throwsStateError);
      expect(store.documents[name], raw);
      expect(store.documents['workspaces'], name == 'workspaces' ? raw : null);
    });
  }
  test('database invalidation clears all stale selections not layout or query',
      () {
    for (final e in collection.entries) {
      e.task.selectedOrderId = 123;
      e.task.orderQuery = 'keep query';
      e.task.orderOffset = 50;
      e.layout.beginEdit();
      e.layout.remove('inventory');
    }
    collection.invalidateDatabase();
    for (final e in collection.entries) {
      expect(e.task.selectedOrderId, null);
      expect(e.task.orderOffset, 0);
      expect(e.task.orderQuery, 'keep query');
      expect(e.layout.dirty, true);
      expect(e.task.databaseGeneration, 1);
    }
  });
}
