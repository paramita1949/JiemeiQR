// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_daily_report.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  final day = DateTime(2026, 12, 19);
  late AppDatabase db;
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });
  tearDown(() => db.close());
  Future<int> batch(
      {String code = '20148',
      String actual = 'FBZAFEZ',
      String date = '2029.8.25'}) async {
    final existing = await (db.select(db.products)
          ..where((p) => p.code.equals(code)))
        .getSingleOrNull();
    final p = existing?.id ??
        await db.into(db.products).insert(ProductsCompanion.insert(
            code: code, name: '六神花露水', piecesPerBox: 30, boxesPerBoard: 70));
    return db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: actual,
        dateBatch: date,
        initialBoxes: 600,
        boxesPerBoard: 70));
  }

  Future<int> out(int batch, int boxes,
          {DateTime? at,
          StockMovementType type = StockMovementType.orderOut}) =>
      db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: batch, boxes: boxes, movementDate: at ?? day, type: type));
  test(
      'daily merges product actual/date batch across physical records and excludes other days/types',
      () async {
    final b1 = await batch(), b2 = await batch();
    await out(b1, 20);
    await out(b2, 30, at: DateTime(2026, 12, 19, 23, 59, 59));
    await out(b1, 99, at: DateTime(2026, 12, 20));
    await out(b1, 88, at: DateTime(2026, 12, 18, 23, 59, 59));
    await out(b1, 77, type: StockMovementType.transferOut);
    final rows = await watchDesktopDailyReport(db, day).first;
    expect(rows.length, 1);
    expect(rows.single.productCode, '20148');
    expect(rows.single.boxes, 50);
    print(
        'DAILY_PARITY rows=1 boxes=50 midnightExcluded=true transferExcluded=true');
  });
  test(
      'daily keeps distinct date batches and refreshes after removing an outbound movement',
      () async {
    final b1 = await batch(), b2 = await batch(date: '2029.8.26');
    final movement = await out(b1, 20);
    await out(b2, 30);
    final rows = await watchDesktopDailyReport(db, day).first;
    expect(rows.map((r) => r.boxes), [30, 20]);
    await (db.delete(db.stockMovements)..where((m) => m.id.equals(movement)))
        .go();
    expect((await watchDesktopDailyReport(db, day).first).single.boxes, 30);
  });
  test(
      'spreadsheet copy has three columns and includes every row and leading-zero product IDs',
      () {
    final rows = List.generate(
        12,
        (i) => DesktopDailyReportRow(
            productCode: '0020148',
            productName: '商品',
            actualBatch: 'B$i',
            dateBatch: '2029.8.25',
            boxes: i + 1));
    final text = desktopDailyReportText(day, rows), lines = text.split('\n');
    expect(lines.length, 14);
    expect(lines.every((l) => l.split('\t').length == 3), true);
    expect(lines[1].startsWith('0020148\t'), true);
    expect(lines.last, '合计\t\t78');
    expect(lines.first, contains('2026-12-19'));
  });
  test(
      'exact former default upgrades in memory without resetting custom layouts',
      () async {
    const rects = {
      'summary': [24, 24, 1072, 128],
      'order-workbench': [24, 176, 688, 328],
      'time-tools': [736, 176, 360, 568],
      'month-total': [736, 768, 360, 256],
      'order-trend': [24, 1048, 1072, 256],
      'flow-trend': [24, 528, 688, 240]
    };
    final old = [
      for (final e in rects.entries)
        {
          'id': e.key,
          'type': e.key,
          'span': 4,
          'period': 'week',
          'rect': {
            'x': e.value[0],
            'y': e.value[1],
            'w': e.value[2],
            'h': e.value[3]
          }
        }
    ];
    final store = MemoryDesktopStore();
    store.documents['workspace'] = jsonEncode({
      'schemaVersion': 2,
      'preset': 'c',
      'layouts': {'c': old}
    });
    final pristine = store.documents['workspace'];
    final upgraded = await DesktopWorkspace.load(store: store);
    expect(upgraded.widgets.any((c) => c.type == 'daily-report'), true);
    expect(
        upgraded
            .geometry(
                upgraded.widgets.firstWhere((c) => c.type == 'order-workbench'))
            .width,
        520);
    expect(store.documents['workspace'], pristine);
    upgraded.dispose();
    old[1]['title'] = '发货复核';
    store.documents['workspace'] = jsonEncode({
      'schemaVersion': 2,
      'preset': 'c',
      'layouts': {'c': old}
    });
    final custom = await DesktopWorkspace.load(store: store);
    expect(custom.widgets.any((c) => c.type == 'daily-report'), false);
    expect(custom.widgets.firstWhere((c) => c.type == 'order-workbench').title,
        '发货复核');
    expect(
        custom
            .geometry(
                custom.widgets.firstWhere((c) => c.type == 'order-workbench'))
            .width,
        688);
    custom.dispose();
  });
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
  for (final width in [1024.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.5]) {
      testWidgets(
          'compact overview real daily and single-order tile width=$width text=$scale',
          (t) async {
        t.view.physicalSize = Size(width, 1000);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final layout = await DesktopWorkspace.load(store: MemoryDesktopStore());
        final appearance =
            await DesktopPreferences.load(store: MemoryDesktopStore());
        final task = DesktopTaskContext()..dailyReportDate = day;
        final b = await batch();
        await out(b, 409);
        final order = await db.into(db.orders).insert(OrdersCompanion.insert(
            waybillNo: '1710038',
            merchantName: '申禾日化',
            orderDate: day,
            createdAt: Value(day)));
        task.selectedOrderId = order;
        final capture = GlobalKey();
        int? opened;
        await t.pumpWidget(RepaintBoundary(
            key: capture,
            child: MaterialApp(
                locale: const Locale('zh', 'CN'),
                supportedLocales: const [Locale('zh', 'CN')],
                localizationsDelegates: const [
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate
                ],
                theme: appearance.theme,
                builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(scale)),
                    child: child!),
                home: Scaffold(
                    body: DesktopDashboard(
                        database: db,
                        workspace: layout,
                        taskContext: task,
                        onNewOrder: () {},
                        onOpenModule: (_) {
                          opened = task.selectedOrderId;
                        })))));
        for (var i = 0; i < 3; i++) {
          await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 60)));
          await t.pumpAndSettle();
        }
        expect(
            find.byKey(const ValueKey('desktop-daily-report')), findsOneWidget);
        expect(find.text('订单速览'), findsOneWidget);
        expect(find.text('订单工作台'), findsNothing);
        expect(find.text('20148'), findsOneWidget);
        expect(find.text('409 箱'), findsOneWidget);
        final tile = t
            .getSize(find.byKey(const ValueKey('canvas-card-order-workbench')));
        expect(tile.height, 304);
        expect(tile.width, closeTo((width - 32) * 520 / 1120, .1));
        final copied = <String>[];
        t.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
        await t.tap(find.byKey(const ValueKey('desktop-daily-copy')));
        await t.pumpAndSettle();
        expect(copied.single, contains('20148\tFBZAFEZ / 2029.8.25\t409'));
        await t.tap(find.byKey(ValueKey('desktop-preview-order-$order')));
        await t.pumpAndSettle();
        expect(opened, order);
        expect(t.takeException(), isNull);
        await t.pump(const Duration(seconds: 5));
        if (Platform.environment['COMPACT_CAPTURE'] == '1' &&
            scale == 1 &&
            width == 1440) {
          await t.runAsync(() async {
            final image = await (capture.currentContext!.findRenderObject()
                    as RenderRepaintBoundary)
                .toImage(pixelRatio: 1);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            final file = File(
                'D:/img/QRSCAN/artifacts/windows-separation-20261219/screenshots/compact-overview-1440.png');
            file.parent.createSync(recursive: true);
            file.writeAsBytesSync(data!.buffer.asUint8List());
            image.dispose();
          });
        }
        print(
            'COMPACT_UI width=$width text=$scale orderTile=$tile copiedAll=true opened=$opened');
        t.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        layout.dispose();
        appearance.dispose();
      });
    }
  }
}
