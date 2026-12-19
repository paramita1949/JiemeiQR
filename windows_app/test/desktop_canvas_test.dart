import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas_model.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  test('geometry snaps raw edges before grid at three view scales', () {
    for (final scale in [.5, 1.0, 1.25]) {
      const peer = Rect.fromLTWH(400, 400, 280, 240);
      final r = DesktopGeometry.snap(
          Rect.fromLTWH(400 - 5 / scale, 24, 280, 240), 'order-trend', [peer],
          scale: scale);
      expect(r.rect.left, 400);
      expect(r.x, isNotNull);
      final skip = DesktopGeometry.snap(
          const Rect.fromLTWH(397, 24, 280, 240), 'order-trend', [peer],
          bypass: true);
      expect(skip.rect.left, 397);
    }
  });
  test('geometry clamp and vacant allocate without overlaps', () {
    final r = DesktopGeometry.clamp(
        const Rect.fromLTWH(2000, -8, 900, 12), 'order-trend');
    expect(r.right, lessThanOrEqualTo(1120));
    expect(r.top, 0);
    expect(r.height, greaterThanOrEqualTo(240));
    final next = DesktopGeometry.vacant(const Rect.fromLTWH(24, 24, 360, 328),
        'order-trend', [const Rect.fromLTWH(0, 0, 1120, 1200)]);
    expect(next.top, greaterThanOrEqualTo(1224));
  });
  test('logical position lock history and reload independent of order',
      () async {
    final store = MemoryDesktopStore(),
        w = await DesktopWorkspace.load(store: MemoryDesktopStore());
    w.dispose();
    final model = await DesktopWorkspace.load(store: store);
    model.beginEdit();
    final c = model.widgets.firstWhere((c) => c.type == 'order-trend'),
        before = List.of(model.widgets),
        rect = model.geometry(c);
    expect(model.place(c.id, rect.shift(const Offset(8, 8))), true);
    model.remember(before);
    expect(model.geometry(model.widgets.firstWhere((x) => x.id == c.id)).top,
        rect.top + 8);
    model.undo();
    expect(model.geometry(model.widgets.firstWhere((x) => x.id == c.id)), rect);
    model.redo();
    model.togglePositionLock(c.id);
    expect(model.place(c.id, rect), false);
    final locked = model.widgets.firstWhere((x) => x.id == c.id);
    model.remove(c.id);
    expect(model.widgets.contains(locked), false);
    model.undo();
    expect(model.widgets.contains(locked), true);
    await model.save();
    expect(model.layoutLocked, true);
    final loaded = await DesktopWorkspace.load(store: store);
    expect(loaded.widgets.firstWhere((x) => x.id == c.id).positionLocked, true);
    expect(loaded.geometry(loaded.widgets.firstWhere((x) => x.id == c.id)).top,
        rect.top + 8);
    expect(jsonDecode(store.documents['workspace']!)['schemaVersion'], 2);
    model.dispose();
    loaded.dispose();
  });
  test('v1 migration preserves old bytes and unknown opaque config', () async {
    final store = MemoryDesktopStore();
    final old = jsonEncode({
      'schemaVersion': 1,
      'preset': 'c',
      'layouts': {
        'c': [
          {
            'id': 'unknown',
            'type': 'future',
            'span': 4,
            'payload': {'x': 7}
          }
        ]
      }
    });
    store.documents['workspace'] = old;
    final model = await DesktopWorkspace.load(store: store);
    model.beginEdit();
    await model.save();
    expect(store.documents['workspace-v1'], old);
    expect(model.widgets.single.toJson()['payload'], {'x': 7});
    expect(model.widgets.single.rect, isNotNull);
    model.dispose();
  });
  test('failed lock save retains draft old JSON and per-card lock', () async {
    final store = MemoryDesktopStore(),
        model = await DesktopWorkspace.load(store: MemoryDesktopStore());
    model.dispose();
    final w = await DesktopWorkspace.load(store: store);
    w.beginEdit();
    w.togglePositionLock(w.widgets.first.id);
    store.failWrite = true;
    await expectLater(w.save(), throwsA(isA<Exception>()));
    expect(w.editing, true);
    expect(w.widgets.first.positionLocked, true);
    expect(store.documents, isEmpty);
    w.dispose();
  });
  testWidgets(
      'native pointer moves coordinates, lock disables, body remains real',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = await DesktopWorkspace.load(store: MemoryDesktopStore());
    model.beginEdit();
    final c = model.widgets.firstWhere((c) => c.type == 'order-trend'),
        r = model.geometry(c),
        ids = model.widgets.map((c) => c.id).toList();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopCanvas(
                workspace: model,
                componentBuilder: (c) => Text('真实内容 ${c.type}')))));
    expect(find.text('真实内容 order-trend'), findsOneWidget);
    expect(find.textContaining('布局编辑预览'), findsNothing);
    final handle = find.byKey(ValueKey('canvas-handle-${c.id}'));
    await tester.ensureVisible(handle);
    // Cross the pointer slop, moving left rather than into the adjacent tile.
    await tester.drag(handle, const Offset(-40, 0));
    await tester.pumpAndSettle();
    expect(model.geometry(model.widgets.firstWhere((x) => x.id == c.id)),
        isNot(r));
    expect(model.widgets.map((c) => c.id), ids);
    await tester.tap(find.byKey(ValueKey('canvas-lock-${c.id}')));
    await tester.pumpAndSettle();
    final locked =
        model.geometry(model.widgets.firstWhere((x) => x.id == c.id));
    await tester.drag(handle, const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(
        model.geometry(model.widgets.firstWhere((x) => x.id == c.id)), locked);
    await tester.tap(find.byKey(ValueKey('canvas-edit-${c.id}')));
    await tester.pumpAndSettle();
    expect(find.text('编辑组件'), findsOneWidget);
    expect(find.text('组件标题'), findsOneWidget);
    expect(find.text('X'), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    model.dispose();
  });
  testWidgets('click add extends canvas and duplicate business is refused',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = await DesktopWorkspace.load(store: MemoryDesktopStore());
    model.beginEdit();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopCanvas(
                workspace: model, componentBuilder: (c) => Text(c.title)))));
    final add = find.byKey(const ValueKey('canvas-add-inventory-change'));
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(model.widgets.where((c) => c.type == 'inventory-change').length, 1);
    expect(model.widgets.last.type, 'inventory-change');
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(model.widgets.where((c) => c.type == 'inventory-change').length, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    model.dispose();
  });
}
