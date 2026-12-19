// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';

void main() {
  setUpAll(() async {
    for (final e in [
      ('Microsoft YaHei UI', 'C:/Windows/Fonts/msyh.ttc'),
      ('Consolas', 'C:/Windows/Fonts/consola.ttf'),
      (
        'MaterialIcons',
        'C:/tools/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'
      )
    ]) {
      await (FontLoader(e.$1)
            ..addFont(File(e.$2).readAsBytes().then(ByteData.sublistView)))
          .load();
    }
  });
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 3; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pumpAndSettle();
    }
  }

  Widget app(AppDatabase db, DesktopWorkspace w, DesktopPreferences theme,
          GlobalKey capture) =>
      RepaintBoundary(
          key: capture,
          child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme.theme,
              locale: const Locale('zh', 'CN'),
              supportedLocales: const [Locale('zh', 'CN')],
              localizationsDelegates: const [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate
              ],
              home: Scaffold(
                  body: DesktopDashboard(
                      database: db,
                      workspace: w,
                      onNewOrder: () {},
                      onOpenModule: (_) {}))));
  testWidgets(
      'legacy editor pencil, right-side drag, save and reopen preserve the same order component',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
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
          {
            'id': 'inventory',
            'type': 'inventory',
            'rect': {'x': 900, 'y': 540, 'w': 280, 'h': 240}
          },
        ]
      }
    });
    final pristine = store.documents['workspace'];
    final w = await DesktopWorkspace.load(store: store);
    final theme = await DesktopPreferences.load(store: MemoryDesktopStore());
    w.beginEdit();
    final capture = GlobalKey();
    await t.pumpWidget(app(db, w, theme, capture));
    await settle(t);
    final edit = find.byKey(const ValueKey('canvas-edit-order-workbench'));
    await t.ensureVisible(edit);
    expect(edit.hitTestable(), findsOneWidget);
    await t.tap(edit);
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, '组件标题'), '发货订单');
    await t.tap(find.text('应用修改'));
    await settle(t);
    expect(
        w.widgets.firstWhere((c) => c.id == 'order-workbench').title, '发货订单');
    expect(store.documents['workspace'], pristine);
    final c = w.widgets.firstWhere((c) => c.id == 'order-workbench'),
        r = w.geometry(c);
    expect(w.place(c.id, Rect.fromLTWH(r.left, r.top, 344, 272)), true);
    await t.pumpAndSettle();
    final handle = find.byKey(const ValueKey('canvas-handle-order-workbench'));
    await t.ensureVisible(handle);
    await t.drag(handle, const Offset(1250, 100));
    await t.pumpAndSettle();
    final moved =
        w.geometry(w.widgets.firstWhere((c) => c.id == 'order-workbench'));
    expect(moved.left, greaterThan(1120));
    if (Platform.environment['CANVAS_CAPTURE'] == '1') {
      await t.runAsync(() async {
        final image = await (capture.currentContext!.findRenderObject()
                as RenderRepaintBoundary)
            .toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final f = File(
            'D:/img/QRSCAN/artifacts/windows-separation-20261219/screenshots/canvas-repaired-editor-1920.png');
        f.parent.createSync(recursive: true);
        f.writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }
    await w.save();
    await t.pumpAndSettle();
    final restored = await DesktopWorkspace.load(store: store);
    final saved = restored.widgets.firstWhere((c) => c.id == 'order-workbench');
    expect(saved.title, '发货订单');
    expect(restored.geometry(saved), moved);
    expect(t.takeException(), isNull);
    print(
        'CANVAS_EDITOR pencil=true left=${moved.left} savedTitle=${saved.title} reopened=true');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    restored.dispose();
    w.dispose();
    theme.dispose();
    await db.close();
  });
  testWidgets('cached layout content still refreshes when the database changes',
      (t) async {
    t.view.physicalSize = const Size(1440, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final w = await DesktopWorkspace.load(store: MemoryDesktopStore());
    final theme = await DesktopPreferences.load(store: MemoryDesktopStore());
    w.beginEdit();
    await t.pumpWidget(app(db, w, theme, GlobalKey()));
    await settle(t);
    final metric =
        find.byKey(const ValueKey('desktop-overview-value-new-orders'));
    expect(t.widget<Text>(metric).data, '0 单');
    await t.runAsync(() => db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'LIVE-CANVAS',
        merchantName: '商家',
        orderDate: DateTime.now())));
    await settle(t);
    expect(t.widget<Text>(metric).data, '1 单');
    expect(t.takeException(), isNull);
    print('CANVAS_CACHE liveDatabaseRefresh=1');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    w.dispose();
    theme.dispose();
    await db.close();
  });
}
