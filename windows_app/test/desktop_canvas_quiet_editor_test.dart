// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

Future<DesktopWorkspace> mount(WidgetTester t, MemoryDesktopStore store) async {
  t.view.physicalSize = const Size(1600, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final w = await DesktopWorkspace.load(store: store);
  w.beginEdit();
  await t.pumpWidget(MaterialApp(
      home: Scaffold(
          body: DesktopCanvas(
              workspace: w, componentBuilder: (c) => Text('内容 ${c.id}')))));
  await t.pumpAndSettle();
  addTearDown(() async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    w.dispose();
  });
  return w;
}

MemoryDesktopStore customStore() => MemoryDesktopStore()
  ..documents['workspace'] = jsonEncode({
    'schemaVersion': 2,
    'preset': 'c',
    'canvasWidths': {'c': 1120},
    'layouts': {
      'c': [
        for (final e in {
          'dragged': [24, 160, 280, 240],
          'peer': [400, 440, 280, 240]
        }.entries)
          {
            'id': e.key,
            'type': 'order-trend',
            'span': 4,
            'period': 'week',
            'rect': {
              'x': e.value[0],
              'y': e.value[1],
              'w': e.value[2],
              'h': e.value[3]
            }
          }
      ]
    }
  });

List<String> routineMessages(WidgetTester t) => t
    .widgetList<Text>(find.byType(Text))
    .map((x) => x.data ?? '')
    .where((x) => ['组件库为浮层', '已吸附', '正在自由调整', '未保存', '已添加', '已定位现有', '已移除']
        .any(x.startsWith))
    .toList();

void main() {
  testWidgets(
      'card selection never changes border or elevation before and after lock',
      (t) async {
    final w = await mount(t, customStore());
    void expectPlain(String id) {
      final card = t.widget<Material>(find.byKey(ValueKey('canvas-card-$id')));
      final border = (card.shape! as RoundedRectangleBorder).side;
      final colors =
          Theme.of(t.element(find.byKey(ValueKey('canvas-card-$id'))))
              .colorScheme;
      print('CARD=$id;ELEVATION=${card.elevation};BORDER=${border.width}');
      expect(card.elevation, 0);
      expect(border.width, 1);
      expect(border.color, colors.outlineVariant);
    }

    await t.tap(find.byKey(const ValueKey('canvas-handle-dragged')));
    await t.pumpAndSettle();
    expectPlain('dragged');
    expectPlain('peer');
    await t.tap(find.byKey(const ValueKey('canvas-lock-dragged')));
    await t.pumpAndSettle();
    expect(w.widgets.firstWhere((c) => c.id == 'dragged').positionLocked, true);
    expectPlain('dragged');
    await w.save();
    await t.pumpAndSettle();
    expect(w.editing, false);
    expectPlain('dragged');
    await t.tap(find.byKey(const ValueKey('canvas-handle-peer')));
    await t.pumpAndSettle();
    expectPlain('dragged');
    expectPlain('peer');
    expect(t.takeException(), isNull);
  });

  testWidgets('opening editor has no top tutorial and library toggle works',
      (t) async {
    await mount(t, MemoryDesktopStore());
    print('IDLE_MESSAGES=${routineMessages(t)}');
    expect(routineMessages(t), isEmpty);
    await t.tap(find.byTooltip('收起组件库'));
    await t.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('desktop-component-library')), findsNothing);
    await t.tap(find.byTooltip('收起组件库'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('desktop-component-library')),
        findsOneWidget);
    expect(routineMessages(t), isEmpty);
  });

  testWidgets(
      'adding locating removing components is quiet and save reload works',
      (t) async {
    final store = MemoryDesktopStore();
    final w = await mount(t, store);
    final add = find.byKey(const ValueKey('canvas-add-inventory-change'));
    await t.ensureVisible(add);
    await t.tap(add);
    await t.pumpAndSettle();
    print('ADD_MESSAGES=${routineMessages(t)}');
    expect(w.widgets.where((c) => c.type == 'inventory-change').length, 1);
    expect(routineMessages(t), isEmpty);
    await t.ensureVisible(add);
    await t.tap(add);
    await t.pumpAndSettle();
    expect(w.widgets.where((c) => c.type == 'inventory-change').length, 1);
    expect(routineMessages(t), isEmpty);
    final id = w.widgets.singleWhere((c) => c.type == 'inventory-change').id;
    final remove = find.byKey(ValueKey('canvas-delete-$id'));
    await t.ensureVisible(remove);
    await t.tap(remove);
    await t.pumpAndSettle();
    expect(w.widgets.any((c) => c.id == id), false);
    expect(routineMessages(t), isEmpty);
    w.undo();
    await w.save();
    final reopened = await DesktopWorkspace.load(store: store);
    expect(reopened.widgets.any((c) => c.id == id), true);
    reopened.dispose();
    expect(t.takeException(), isNull);
  });

  testWidgets('pointer snapping keeps alignment without operation messages',
      (t) async {
    final store = customStore();
    final w = await mount(t, store);
    final handle = find.byKey(const ValueKey('canvas-handle-dragged'));
    final origin = t.getCenter(handle);
    final factor =
        t.getSize(find.byType(DragTarget<String>)).width / w.canvasWidth;
    final gesture = await t.startGesture(origin);
    await gesture.moveBy(const Offset(20, 0));
    await t.pump();
    await gesture.moveTo(origin + Offset(373 * factor, 0));
    await t.pump();
    final snapped = w.geometry(w.widgets.firstWhere((c) => c.id == 'dragged'));
    print('DRAG_LEFT=${snapped.left};MESSAGES=${routineMessages(t)}');
    expect(snapped.left, 400);
    expect(routineMessages(t), isEmpty);
    await gesture.up();
    await t.pumpAndSettle();
    expect(routineMessages(t), isEmpty);
    await w.save();
    final reopened = await DesktopWorkspace.load(store: store);
    expect(
        reopened
            .geometry(reopened.widgets.firstWhere((c) => c.id == 'dragged')),
        snapped);
    reopened.dispose();
    expect(t.takeException(), isNull);
  });

  testWidgets('pointer resize is quiet and overlapping drag still rolls back',
      (t) async {
    final w = await mount(t, customStore());
    await t.tap(find.byKey(const ValueKey('canvas-handle-dragged')));
    await t.pumpAndSettle();
    final resize = find.byKey(const ValueKey('canvas-resize-dragged'));
    final before = w.geometry(w.widgets.firstWhere((c) => c.id == 'dragged'));
    final gesture = await t.startGesture(t.getCenter(resize));
    await gesture.moveBy(const Offset(60, 32));
    await t.pump();
    print('RESIZE_MESSAGES=${routineMessages(t)}');
    expect(w.geometry(w.widgets.firstWhere((c) => c.id == 'dragged')).size,
        isNot(before.size));
    expect(routineMessages(t), isEmpty);
    await gesture.up();
    await t.pumpAndSettle();
    expect(routineMessages(t), isEmpty);
    final resized = w.geometry(w.widgets.firstWhere((c) => c.id == 'dragged'));
    final handle = find.byKey(const ValueKey('canvas-handle-dragged'));
    final origin = t.getCenter(handle);
    final factor =
        t.getSize(find.byType(DragTarget<String>)).width / w.canvasWidth;
    final overlap = await t.startGesture(origin);
    await overlap.moveBy(const Offset(20, 0));
    await t.pump();
    await overlap.moveTo(
        origin + Offset((400 - resized.left) * factor, 440 - resized.top));
    await t.pump();
    await overlap.up();
    await t.pumpAndSettle();
    expect(w.geometry(w.widgets.firstWhere((c) => c.id == 'dragged')), resized);
    expect(find.text('发生重叠，已回退；请移动到空白处'), findsOneWidget);
    expect(t.getCenter(find.text('发生重叠，已回退；请移动到空白处')).dy, greaterThan(500));
    expect(t.takeException(), isNull);
  });
}
