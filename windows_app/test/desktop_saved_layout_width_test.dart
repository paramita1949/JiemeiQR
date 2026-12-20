// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

String observedLayout() => jsonEncode({
      'schemaVersion': 3,
      'activeId': 'c',
      'workspaces': [
        {
          'id': 'c',
          'title': '工作台',
          'layout': {
            'schemaVersion': 2,
            'preset': 'c',
            'layouts': {
              'c': [
                for (final e in {
                  'summary': [24, 24, 344, 272],
                  'order-workbench': [392, 24, 344, 272],
                  'daily-report': [760, 24, 336, 272],
                  'order-trend': [24, 320, 520, 240],
                  'month-total': [24, 584, 344, 240],
                  'flow-trend': [568, 320, 528, 240],
                }.entries)
                  {
                    'id': e.key,
                    'type': e.key,
                    'span': e.key == 'summary'
                        ? 12
                        : e.key == 'order-workbench'
                            ? 8
                            : 4,
                    'period': 'week',
                    'rect': {
                      'x': e.value[0],
                      'y': e.value[1],
                      'w': e.value[2],
                      'h': e.value[3]
                    }
                  },
                {
                  'id': 'date-range-1797685687614458',
                  'type': 'date-range',
                  'span': 4,
                  'period': 'week',
                  'rect': {'x': 1181, 'y': 0, 'w': 320, 'h': 560}
                },
              ]
            }
          }
        },
      ]
    });

void main() {
  test(
      'saved factory core plus a user date widget upgrades without discarding it',
      () async {
    final store = MemoryDesktopStore()
      ..documents['workspaces'] = observedLayout();
    final before = store.documents['workspaces'];
    final c = await DesktopWorkspaceCollection.load(store: store);
    final types = c.active.layout.widgets.map((w) => w.type).toList();
    print('SAVED_LAYOUT_TYPES=$types');
    expect(
        types,
        containsAll(
            ['inventory', 'pending-orders', 'picked-orders', 'date-range']));
    expect(types, isNot(contains('summary')));
    final date =
        c.active.layout.widgets.singleWhere((w) => w.type == 'date-range');
    expect(date.id, 'date-range-1797685687614458');
    expect(date.rect, const Rect.fromLTWH(1181, 0, 320, 560));
    expect(store.documents['workspaces'], before);
    c.active.layout.beginEdit();
    await c.active.layout.save();
    final reopened = await DesktopWorkspaceCollection.load(store: store);
    expect(reopened.active.layout.widgets.map((w) => w.toJson()).toList(),
        c.active.layout.widgets.map((w) => w.toJson()).toList());
    expect(reopened.active.layout.canvasWidth, 1501);
    reopened.dispose();
    c.dispose();
  });

  test('a customized core is not silently reset during upgrade', () async {
    final data = jsonDecode(observedLayout()) as Map<String, dynamic>;
    final core = data['workspaces'][0]['layout']['layouts']['c'] as List;
    core[1]['title'] = '我的发货复核';
    core[1]['locked'] = true;
    core[1]['rect']['x'] = 400;
    final store = MemoryDesktopStore()
      ..documents['workspaces'] = jsonEncode(data);
    final c = await DesktopWorkspaceCollection.load(store: store);
    final order =
        c.active.layout.widgets.singleWhere((w) => w.type == 'order-workbench');
    expect(order.title, '我的发货复核');
    expect(order.positionLocked, true);
    expect(order.rect!.left, 400);
    expect(c.active.layout.widgets.any((w) => w.type == 'summary'), true);
    c.dispose();
  });

  for (final width in [1440.0, 1920.0, 2560.0]) {
    testWidgets('default components use the available canvas width $width',
        (t) async {
      t.view.physicalSize = Size(width, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final store = MemoryDesktopStore();
      final w = await DesktopWorkspace.load(store: store);
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: DesktopCanvas(
                  workspace: w,
                  compactCards: true,
                  componentBuilder: (_) => const Text('业务内容')))));
      await t.pumpAndSettle();
      final board = t.getRect(find.byType(DragTarget<String>));
      final card = find.byKey(const ValueKey('canvas-card-flow-trend'));
      final before = t.getRect(card);
      print('RIGHT_FREE_WIDTH=${board.right - before.right};VIEWPORT=$width');
      expect(board.right - before.right, lessThanOrEqualTo(56));
      w.beginEdit();
      await t.pumpAndSettle();
      expect(t.getRect(card), before);
      await w.save();
      await t.pumpAndSettle();
      expect(t.getRect(card), before);
      final reloaded = await DesktopWorkspace.load(store: store);
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: DesktopCanvas(
                  workspace: reloaded,
                  compactCards: true,
                  componentBuilder: (_) => const Text('业务内容')))));
      await t.pumpAndSettle();
      expect(t.getRect(card), before);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      w.dispose();
      reloaded.dispose();
    });
  }

  testWidgets(
      'saved core with a date component has no invisible right reservation',
      (t) async {
    t.view.physicalSize = const Size(1920, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final store = MemoryDesktopStore()
      ..documents['workspaces'] = observedLayout();
    final c = await DesktopWorkspaceCollection.load(store: store);
    final w = c.active.layout;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopCanvas(
                workspace: w,
                compactCards: true,
                componentBuilder: (_) => const Text('业务内容')))));
    await t.pumpAndSettle();
    final board = t.getRect(find.byType(DragTarget<String>));
    final right = t.getRect(
        find.byKey(const ValueKey('canvas-card-date-range-1797685687614458')));
    print('SAVED_RIGHT_FREE_WIDTH=${board.right - right.right}');
    expect(board.right - right.right, lessThanOrEqualTo(32));
    w.beginEdit();
    final id = w.addAt('inventory-change', position: const Offset(1240, 800))!;
    await t.pumpAndSettle();
    final tile = w.widgets.singleWhere((c) => c.id == id);
    expect(
        w.place(
            id,
            Rect.fromLTWH(w.canvasWidth - tile.rect!.width, 800,
                tile.rect!.width, tile.rect!.height)),
        true);
    await t.pumpAndSettle();
    final added = find.byKey(ValueKey('canvas-card-$id'));
    expect(t.getRect(added).right, closeTo(board.right, .1));
    await w.save();
    await t.pumpAndSettle();
    expect(t.getRect(added).right, closeTo(board.right, .1));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    c.dispose();
  });
}
