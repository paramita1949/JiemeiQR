// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas_model.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  Future<DesktopWorkspace> mount(WidgetTester t,
      {void Function()? count}) async {
    t.view.physicalSize = const Size(1920, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final w = await DesktopWorkspace.load(store: MemoryDesktopStore());
    w.beginEdit();
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopCanvas(
                workspace: w,
                compactCards: true,
                componentBuilder: (c) {
                  count?.call();
                  return Text('内容 ${c.type}');
                }))));
    await t.pumpAndSettle();
    return w;
  }

  Future<void> unmount(WidgetTester t, DesktopWorkspace w) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    w.dispose();
  }

  testWidgets(
      'right visible canvas can receive an order tile beyond legacy 1120',
      (t) async {
    final w = await mount(t);
    final c = w.widgets.firstWhere((c) => c.type == 'order-workbench');
    final r = w.geometry(c);
    expect(w.place(c.id, Rect.fromLTWH(r.left, r.top, 344, 272)), true);
    await t.pumpAndSettle();
    final handle = find.byKey(ValueKey('canvas-handle-${c.id}'));
    final gesture = await t.startGesture(t.getCenter(handle));
    await gesture.moveBy(const Offset(1250, 620));
    await t.pump();
    await gesture.up();
    await t.pumpAndSettle();
    final x = w.geometry(w.widgets.firstWhere((x) => x.id == c.id)).left;
    print('CANVAS_RIGHT left=$x');
    final displayed = t.getRect(find.byKey(ValueKey('canvas-card-${c.id}')));
    expect(displayed.left, greaterThan(1120));
    expect(displayed.right, lessThanOrEqualTo(1904));
    expect(t.takeException(), isNull);
    await unmount(t, w);
  });
  test('legacy rectangles enlarged by minimums never hide the next card header',
      () async {
    final store = MemoryDesktopStore();
    store.documents['workspace'] = jsonEncode({
      'schemaVersion': 2,
      'preset': 'c',
      'layouts': {
        'c': [
          {
            'id': 'summary',
            'type': 'summary',
            'rect': {'x': 24, 'y': 24, 'w': 1072, 'h': 128}
          },
          {
            'id': 'order-workbench',
            'type': 'order-workbench',
            'rect': {'x': 24, 'y': 176, 'w': 688, 'h': 328}
          },
        ]
      }
    });
    final original = store.documents['workspace'];
    final w = await DesktopWorkspace.load(store: store);
    final overlap = DesktopGeometry.overlaps(
        w.geometry(w.widgets[0]), w.geometry(w.widgets[1]));
    print('CANVAS_LEGACY overlap=$overlap');
    expect(overlap, false);
    expect(store.documents['workspace'], original);
    expect(w.widgets[1].id, 'order-workbench');
    w.dispose();
  });
  test('title-only editing is not rejected because an existing layout overlaps',
      () async {
    final w = await DesktopWorkspace.load(store: MemoryDesktopStore());
    w.beginEdit();
    final c = w.widgets.firstWhere((x) => x.type == 'order-workbench');
    w.place(c.id, w.geometry(w.widgets.first), allowCollision: true);
    final before = w.geometry(w.widgets.firstWhere((x) => x.id == c.id));
    final ok = w.configure(c.id, title: '订单复核', period: 'week');
    print('CANVAS_RENAME ok=$ok');
    expect(ok, true);
    expect(w.widgets.firstWhere((x) => x.id == c.id).title, '订单复核');
    expect(w.geometry(w.widgets.firstWhere((x) => x.id == c.id)), before);
    w.dispose();
  });
  testWidgets(
      'adding an existing single-instance component locates it honestly',
      (t) async {
    final w = await mount(t);
    await t.tap(find.byKey(const ValueKey('canvas-add-order-workbench')));
    await t.pumpAndSettle();
    final located = find.textContaining('已定位').evaluate().isNotEmpty;
    print('CANVAS_DUPLICATE located=$located');
    expect(located, false);
    expect(w.selectedComponentId, 'order-workbench');
    expect(w.widgets.where((x) => x.type == 'order-workbench').length, 1);
    await unmount(t, w);
  });
  testWidgets('new components appear in the available work area, not far below',
      (t) async {
    final w = await mount(t);
    await t.tap(find.byKey(const ValueKey('canvas-add-inventory-change')));
    await t.pumpAndSettle();
    final c = w.widgets.firstWhere((x) => x.type == 'inventory-change');
    final f = find.byKey(ValueKey('canvas-handle-${c.id}'));
    final visible = f.hitTestable().evaluate().isNotEmpty;
    final top = t.getTopLeft(f).dy;
    print('CANVAS_ADD visible=$visible top=$top');
    expect(visible, true);
    expect(top, lessThan(1000));
    await unmount(t, w);
  });
  testWidgets('selection and layout changes do not rebuild every business body',
      (t) async {
    var builds = 0;
    final w = await mount(t, count: () => builds++);
    final before = builds;
    final c = w.widgets.firstWhere((x) => x.type == 'order-workbench');
    await t.tap(find.byKey(ValueKey('canvas-handle-${c.id}')));
    await t.pumpAndSettle();
    w.togglePositionLock(c.id);
    await t.pumpAndSettle();
    print('CANVAS_BODY before=$before after=$builds');
    expect(builds, before);
    await unmount(t, w);
  });
}
