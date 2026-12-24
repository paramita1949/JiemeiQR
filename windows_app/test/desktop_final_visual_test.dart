import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' hide Column, isNull;
import 'package:drift/native.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/delivery_plan_dao.dart';
import 'package:qrscan_windows/features/delivery_plan/delivery_plan_ocr_models.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/features/orders/ocr/ai_config_screen.dart';
import 'package:qrscan_windows/features/transfer/lan_transfer_screen.dart';
import 'package:qrscan_windows/features/transfer/cloud_backup_service.dart';
import 'package:qrscan_windows/features/transfer/backup_service.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_final_workflows_test.dart' show NativeConfigStore;

class VisualBackup extends BackupService {
  VisualBackup() : super(databaseFileName: 'fixture.sqlite');
  @override
  Future<BackupSchedule> getBackupSchedule() async => BackupSchedule.daily;
  @override
  Future<BackupResult?> runAutoBackupIfDue() async => null;
  @override
  Future<List<BackupSnapshot>> listLocalBackups() async => [
        for (var i = 0; i < 8; i++)
          BackupSnapshot(
              fileName: '洁美数据-202612${18 - i}.sqlite',
              filePath: 'fixture-$i.sqlite',
              createdAt: DateTime(2026, 12, 18 - i),
              sizeBytes: 93316,
              reason: BackupReason.manual)
      ];
}

class VisualCloud extends CloudBackupService {
  VisualCloud() : super(api: SupabaseCloudBackupApi());
  @override
  Future<CloudBackupSession?> loadSavedSession() async => null;
  @override
  Future<List<CloudBackupRemoteBackup>> listBackups(
          {required CloudBackupSession session, int limit = 5}) async =>
      [
        for (var i = 0; i < 3; i++)
          CloudBackupRemoteBackup(
              objectPath: 'history/fixture-$i.jiemei',
              fileName: '洁美云端-202612${18 - i}.jiemei',
              createdAt: DateTime(2026, 12, 18 - i, 10, 30),
              sizeBytes: 93316)
      ];
}

void main() {
  setUpAll(() async {
    for (final entry in [
      ('Microsoft YaHei UI', 'C:/Windows/Fonts/msyh.ttc'),
      (
        'MaterialIcons',
        'C:/tools/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'
      )
    ]) {
      final loader = FontLoader(entry.$1)
        ..addFont(File(entry.$2).readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });
  testWidgets('all native modules light dark and viewport fixture screenshots',
      (t) async {
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory()),
        store = MemoryDesktopStore();
    final prefs = await DesktopPreferences.load(store: store),
        c = await DesktopWorkspaceCollection.load(store: store);
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'LS-195',
        name: '六神花露水 · 195ml',
        boxesPerBoard: 40,
        piecesPerBox: 12));
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'JM261218',
        dateBatch: '261218',
        initialBoxes: 180,
        boxesPerBoard: 40,
        location: const Value('一号库 · A03'),
        remark: const Value('测试数据，非云端历史')));
    for (var i = 0; i < 8; i++) {
      final o = await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: 'JM-20261218-00$i',
          merchantName: i.isEven ? '华东日化门店' : '城市便利仓',
          orderDate: DateTime(2026, 12, 11 + i),
          isUrgent: Value(i == 0),
          status:
              Value(i % 3 == 0 ? OrderStatus.picked : OrderStatus.pending)));
      await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
          orderId: o,
          productId: p,
          batchId: b,
          boxes: 3 + i,
          boxesPerBoard: 40,
          piecesPerBox: 12,
          isPicked: Value(i % 3 == 0)));
    }
    final draft = DeliveryPlanOcrDraft(rows: const [
      DeliveryPlanOcrRow(
          productCode: 'LS-195',
          productName: '六神花露水 · 195ml',
          actualBatch: 'JM261218',
          dateBatch: '261218',
          stockTotalBoxes: 180,
          deliveryPlanAvailableBoxes: 90)
    ], warnings: const [
      '测试样本；保存计划不会出库'
    ]);
    final plan = await DeliveryPlanDao(db).createRecordFromDraft(draft);
    c.active.task.deliveryRecordId = plan;
    c.active.task.baseBatchId = b;
    c.active.task.selectedOrderId = 1;
    c.active.task.inventorySelectedBatch = b;
    final key = GlobalKey();
    final conf = NativeConfigStore();
    Widget app() => RepaintBoundary(
        key: key,
        child: MaterialApp(
            debugShowCheckedModeBanner: false,
            home: DesktopShell(
                database: db,
                preferences: prefs,
                workspaces: c,
                moduleBuilders: {
                  'ai': (_) => AiConfigScreen(desktop: true, configStore: conf),
                  'transfer': (_) => LanTransferScreen(
                      desktop: true,
                      backupService: VisualBackup(),
                      cloudBackupService: VisualCloud(),
                      initialCloudSession: const CloudBackupSession(
                          email: 'fixture@example.invalid',
                          role: CloudBackupRole.admin,
                          accessToken: 'fixture'))
                },
                onPrepareImport: () async {},
                onImportCompleted: ({bool seedIfEmpty = false}) async {})));
    Future<void> capture(String name) async {
      expect(t.takeException(), isNull, reason: name);
      if (Platform.environment['FINAL_DESKTOP_CAPTURE'] == '1') {
        await t.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject() as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File(
              'D:/img/QRSCAN/artifacts/windows-preparation-20261217-235247/windows-product/final-desktop/screenshots/$name.png');
          file.parent.createSync(recursive: true);
          file.writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
    }

    for (final dark in [false, true]) {
      await prefs.setAppearance(
          choice: dark ? DesktopThemeChoice.dark : DesktopThemeChoice.blue);
      for (final module in [
        'home',
        'orders',
        'inventory',
        'calendar',
        'base',
        'delivery',
        'qr',
        'ai',
        'transfer',
        'new-order'
      ]) {
        c.active.task.module = module;
        await t.pumpWidget(app());
        await t.pumpAndSettle();
        if (module == 'qr') {
          await t.enterText(find.byKey(const ValueKey('qr-count')), '3');
          await t.enterText(
              find.byKey(const ValueKey('qr-raw')), '00P0000000001BATCH01ZZ');
          await t.tap(find.byKey(const ValueKey('qr-accept')));
          await t.pumpAndSettle();
        }
        if (module == 'new-order') {
          await t.enterText(
              find.byKey(const ValueKey('new-order-number')), 'JM-NEW-001');
          await t.enterText(
              find.descendant(
                  of: find.byKey(const ValueKey('new-order-merchant')),
                  matching: find.byType(TextField)),
              '华南测试门店');
          await t.pumpAndSettle();
        }
        await capture('$module-${dark ? 'dark' : 'light'}');
      }
    }
    t.view.physicalSize = const Size(1280, 800);
    final draftsBeforeResize = Map<String, Object?>.of(c.active.task.drafts);
    for (final module in [
      'home',
      'orders',
      'qr',
      'ai',
      'transfer',
      'new-order'
    ]) {
      c.active.task.module = module;
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      await capture('$module-1280');
      if (module == 'orders') {
        final primary = find.byKey(
            const ValueKey('desktop-order-primary-panel'));
        expect(primary, findsOneWidget);
        if (t.getSize(primary).width < 500) {
          expect(find.byKey(const ValueKey('desktop-order-content-scroll')),
              findsOneWidget);
        }
        for (final tooltip in ['编辑订单', '打印订单标签', '标签属性设置',
          '扫码定位产品', '删除订单', '刷新当前运单']) {
          final action = find.byTooltip(tooltip);
          expect(action, findsOneWidget);
          await t.ensureVisible(action);
          expect(action.hitTestable(), findsOneWidget);
        }
        expect(c.active.task.drafts, draftsBeforeResize);
        expect(t.takeException(), isNull);
      }
    }
    await t.pumpWidget(const SizedBox());
    c.dispose();
    prefs.dispose();
    await db.close();
  });
}
