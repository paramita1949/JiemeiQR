import 'desktop_navigation_helper.dart';
import 'dart:io';
import 'package:flutter/services.dart';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  setUpAll(() async {
    if (Platform.environment['S1_CAPTURE'] == '1') {
      final loader = FontLoader('Microsoft YaHei UI');
      loader.addFont(File('C:/Windows/Fonts/msyh.ttc')
          .readAsBytes()
          .then(ByteData.sublistView));
      await loader.load();
      final icons = FontLoader('MaterialIcons');
      icons.addFont(File(
              'C:/tools/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf')
          .readAsBytes()
          .then(ByteData.sublistView));
      await icons.load();
    }
  });
  late AppDatabase db;
  late DesktopWorkspaceCollection collection;
  late DesktopPreferences preferences;
  late MemoryDesktopStore store;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    store = MemoryDesktopStore();
    store.documents['workspace'] = '{"schemaVersion":2,"layouts":{}}';
    collection = await DesktopWorkspaceCollection.load(store: store);
    preferences = await DesktopPreferences.load(store: store);
    for (var i = 0; i < 5; i++) {
      await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: 'history-00$i',
          merchantName: '历史测试商家$i',
          orderDate: DateTime(2026, 12, 18 - i)));
    }
  });
  tearDown(() async {
    collection.dispose();
    preferences.dispose();
    await db.close();
  });
  Widget app({Key? capture}) => MaterialApp(
      home: RepaintBoundary(
          key: capture,
          child: DesktopShell(
            database: db,
            preferences: preferences,
            workspaces: collection,
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {},
          )));
  void size(WidgetTester t, Size value) {
    t.view.physicalSize = value;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
  }

  testWidgets(
      'AC06 real order expansion query selection tab roundtrip and return',
      (t) async {
    size(t, const Size(1440, 900));
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('desktop-workspace-a')));
    await t.pumpAndSettle();
    await t.tap(find.text('查看全部'));
    await t.pumpAndSettle();
    expect(collection.active.task.returnOrigin, 'order-workbench');
    await t.enterText(find.byType(TextField).first, 'history');
    await t.pumpAndSettle();
    final ids = (await db.select(db.orders).get()).map((o) => o.id).toList();
    await t.tap(find.byKey(ValueKey('desktop-order-${ids[2]}')));
    await t.pumpAndSettle();
    await navigateDesktop(t, 'home');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('desktop-workspace-b')));
    await t.pumpAndSettle();
    expect(collection.active.task.module, 'home');
    expect(find.byType(DesktopOrderDetail), findsNothing);
    await navigateDesktop(t, 'orders');
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'B-only');
    await t.pumpAndSettle();
    await navigateDesktop(t, 'home');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('desktop-workspace-a')));
    await t.pumpAndSettle();
    await navigateDesktop(t, 'orders');
    await t.pumpAndSettle();
    expect(t.widget<TextField>(find.byType(TextField).first).controller!.text,
        'history');
    expect(
        t.widget<DesktopOrderDetail>(find.byType(DesktopOrderDetail)).orderId,
        ids[2]);
    expect(collection.entries[1].task.orderQuery, 'B-only');
    await t.tap(find.byKey(const ValueKey('desktop-return-canvas')));
    await t.pumpAndSettle();
    expect(collection.activeId, 'a');
    expect(collection.active.layout.selectedComponentId, 'order-workbench');
    await t.tap(find.text('查看全部'));
    await t.pumpAndSettle();
    expect(
        t.widget<DesktopOrderDetail>(find.byType(DesktopOrderDetail)).orderId,
        ids[2]);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
  testWidgets(
      'AC03 UI refuses dirty close without confirmation and rename keeps id',
      (t) async {
    size(t, const Size(1440, 900));
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    final c = collection.active;
    c.layout.beginEdit();
    c.layout.remove('inventory');
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('工作台 工作台 3 操作'));
    await t.pumpAndSettle();
    await t.tap(find.text('关闭工作台'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await t.tap(find.text('保留'));
    await t.pumpAndSettle();
    expect(collection.active, same(c));
    expect(c.layout.dirty, true);
    await t.tap(find.byTooltip('工作台 工作台 3 操作'));
    await t.pumpAndSettle();
    await t.tap(find.text('重命名'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField), '业务总览');
    await t.tap(find.widgetWithText(FilledButton, '保存'));
    await t.pumpAndSettle();
    expect(c.id, 'c');
    expect(c.title, '业务总览');
    expect(c.layout.dirty, true);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
  testWidgets('AC05 actual lock UI reports failure and retains draft',
      (t) async {
    size(t, const Size(1440, 900));
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('desktop-edit-components')));
    await t.pumpAndSettle();
    collection.active.layout.remove('inventory');
    store.failWrite = true;
    await t.tap(find.byKey(const ValueKey('desktop-lock-layout')));
    await t.pumpAndSettle();
    expect(collection.active.layout.dirty, true);
    expect(find.textContaining('保存失败'), findsOneWidget);
    expect(collection.active.layout.saving, false);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
  for (final width in [1280.0, 1440.0, 1920.0]) {
    testWidgets('S1 console native fixture layout width $width', (t) async {
      size(t, Size(width, 900));
      final key = GlobalKey();
      await t.pumpWidget(app(capture: key));
      await t.pumpAndSettle();
      for (final id in ['a', 'b', 'c']) {
        expect(find.byKey(ValueKey('desktop-workspace-$id')), findsOneWidget);
      }
      expect(find.text('我的画布'), findsNothing);
      expect(t.takeException(), isNull);
      if (width == 1440 && Platform.environment['S1_CAPTURE'] == '1') {
        await t.runAsync(() async {
          final render =
              key.currentContext!.findRenderObject() as RenderRepaintBoundary;
          final img = await render.toImage(pixelRatio: 1);
          final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
          final file = File(
              '../artifacts/windows-preparation-20261217-235247/windows-product/console-s1/console-fixture.png');
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          img.dispose();
        });
      }
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    });
  }
}
