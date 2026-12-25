import 'dart:async';
import 'dart:io';
import 'package:drift/drift.dart' hide Column, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/delivery_plan_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_delivery.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'package:qrscan_windows/features/delivery_plan/delivery_plan_ocr_models.dart';
import 'package:qrscan_windows/features/delivery_plan/delivery_plan_ocr_service.dart';
import 'package:qrscan_windows/features/orders/ocr/ai_config_store.dart';

class _ConfiguredDeliveryModels extends FileAiConfigStore {
  @override
  Future<AiOcrConfig> load() async => AiOcrConfig.fromJson({
        'geminiApiKey': 'fixture-not-a-real-key',
        'modelscopeToken': 'fixture-not-a-real-token',
        'modelscopeModel': 'fixture/vision',
      });
}

class TestOcr implements DeliveryPlanPhotoOcrService {
  TestOcr(this.result);
  final Future<DeliveryPlanOcrDraft> result;
  final started = Completer<void>();
  @override
  Future<DeliveryPlanOcrDraft> recognize(File image,
      {DeliveryPlanOcrProgressCallback? onProgress}) {
    onProgress?.call('测试服务识别中…');
    started.complete();
    return result;
  }
}

void main() {
  late AppDatabase db;
  late DesktopTaskContext task;
  late File image;
  late Directory temp;
  DeliveryPlanOcrDraft draft() => DeliveryPlanOcrDraft(rows: const [
        DeliveryPlanOcrRow(
            productCode: '20148',
            productName: '六神花露水 · 测试品',
            actualBatch: 'JM261218',
            dateBatch: '261218',
            stockTotalBoxes: 100,
            deliveryPlanAvailableBoxes: 70),
        DeliveryPlanOcrRow(
            productCode: 'missing',
            productName: '',
            actualBatch: '',
            dateBatch: '',
            stockTotalBoxes: 0,
            deliveryPlanAvailableBoxes: 0)
      ], warnings: const [
        '复核日期批号，不代表出库单'
      ]);
  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            SystemChannels.platform, (call) async => null);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    task = DesktopTaskContext();
    temp = Directory.systemTemp.createTempSync('native-plan-test-');
    image = File('${temp.path}/source.png')
      ..writeAsBytesSync(img.encodePng(img.Image(width: 48, height: 48)));
    final product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '20148',
        name: '六神花露水 · 测试品',
        piecesPerBox: 12,
        boxesPerBoard: 40));
    await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'JM261218',
        dateBatch: '261218',
        initialBoxes: 100,
        boxesPerBoard: 40,
        location: const Value('一号库 A03')));
  });
  tearDown(() async {
    await db.close();
    await temp.delete(recursive: true);
  });
  Future<void> waitFor(WidgetTester t, bool Function() ready) async {
    for (var i = 0; i < 500 && !ready(); i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    expect(ready(), isTrue, reason: 'Native fixture I/O did not finish');
  }

  Future<void> drainSourceReads(WidgetTester t) async {
    // Capture reads while the source is still in the tree. Once a tab or
    // discard hides it, teardown cannot discover its pending file Future.
    final reads = find
        .byWidgetPredicate((w) => w is FutureBuilder<Uint8List>)
        .evaluate()
        .map((e) => (e.widget as FutureBuilder<Uint8List>).future)
        .whereType<Future<Uint8List>>()
        .toList();
    var drained = reads.isEmpty;
    final pending = Future.wait(reads).whenComplete(() => drained = true);
    await waitFor(t, () => drained);
    await pending;
    await t.pumpAndSettle();
  }

  Future<void> stop(WidgetTester t) async {
    await drainSourceReads(t);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  }

  Future<void> start(WidgetTester t,
      {Size size = const Size(1440, 900),
      double textScale = 1,
      DeliveryPlanPhotoOcrService? ocr,
      Future<Uint8List?> Function()? readClipboardImage,
      Future<Directory> Function()? imageSourceDirectoryProvider,
      FileAiConfigStore configStore = const FileAiConfigStore()}) async {
    await t.binding.setSurfaceSize(size);
    addTearDown(() => t.binding.setSurfaceSize(null));
    addTearDown(() => stop(t));
    await t.pumpWidget(MaterialApp(
        home: MediaQuery(
            data: MediaQueryData(
                size: size, textScaler: TextScaler.linear(textScale)),
            child: Scaffold(
                body: DesktopDeliveryWorkspace(
                    database: db,
                    task: task,
                    imagePicker: (_) async => image,
                    readClipboardImage: readClipboardImage ?? () async => null,
                    configStore: configStore,
                    imageSourceDirectoryProvider: imageSourceDirectoryProvider,
                    ocrService: ocr)))));
    await t.pumpAndSettle();
    await drainSourceReads(t);
  }

  testWidgets(
      'record selection same workspace preserves actual lines warning and stock',
      (t) async {
    final id = await DeliveryPlanDao(db).createRecordFromDraft(draft(),
        sourceImagePath: image.path, createdAt: DateTime(2026, 12, 18));
    await start(t);
    await t.tap(find.byKey(ValueKey('plan-record-$id')));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('30 箱'), findsOneWidget);
    expect(find.textContaining('360 件'), findsOneWidget);
    expect(find.text('复核日期批号，不代表出库单'), findsOneWidget);
    await t.tap(find.byTooltip('复制计划表格'));
    await t.pumpAndSettle();
    expect(find.text('已复制 1 行，可粘贴到表格'), findsOneWidget);
    expect((await db.select(db.batches).get()).single.initialBoxes, 100);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    expect(await db.select(db.orders).get(), isEmpty);
    await stop(t);
  });
  testWidgets(
      'review saves positive rows via DAO exactly once with no stock or order writes',
      (t) async {
    task.drafts['delivery-plan-review'] = DesktopPlanDraft(
        await DeliveryPlanDao(db).draftWithBaseLocations(draft()), image.path);
    await start(t);
    expect(find.text('另有 1 行备货量为 0，按原规则不生成记录'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('plan-save')));
    await t.pumpAndSettle();
    expect(await db.select(db.deliveryPlanRecords).get(), hasLength(1));
    expect(await db.select(db.deliveryPlanItems).get(), hasLength(1));
    expect(task.drafts, isEmpty);
    expect(task.businessSaving, false);
    expect(find.text('计划 #1 已保存 · 订单和库存未改变'), findsOneWidget);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    expect(await db.select(db.orders).get(), isEmpty);
    expect(find.byKey(const ValueKey('plan-save')), findsNothing);
    await stop(t);
  });
  testWidgets('review survives unmount discard has safe confirmation',
      (t) async {
    task.drafts['delivery-plan-review'] = DesktopPlanDraft(draft(), image.path);
    await start(t);
    await stop(t);
    await start(t);
    expect(find.text('待复核'), findsOneWidget);
    await t.tap(find.text('放弃草稿'));
    await t.pumpAndSettle();
    await t.tap(find.text('继续复核'));
    await t.pumpAndSettle();
    expect(task.dirty, true);
    await t.tap(find.text('放弃草稿'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '放弃草稿'));
    await t.pumpAndSettle();
    expect(task.dirty, false);
    expect(await db.select(db.deliveryPlanRecords).get(), isEmpty);
    await stop(t);
  });
  testWidgets('delete cancel then confirm never alters inventory', (t) async {
    final id = await DeliveryPlanDao(db).createRecordFromDraft(draft());
    task.deliveryRecordId = id;
    await start(t);
    await t.tap(find.byTooltip('删除此计划记录'));
    await t.pumpAndSettle();
    await t.tap(find.text('保留记录'));
    await t.pumpAndSettle();
    expect(await db.select(db.deliveryPlanRecords).get(), hasLength(1));
    await t.tap(find.byTooltip('删除此计划记录'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '删除记录'));
    await t.pumpAndSettle();
    expect(await db.select(db.deliveryPlanRecords).get(), isEmpty);
    expect(await db.select(db.deliveryPlanItems).get(), isEmpty);
    expect(await db.select(db.batches).get(), hasLength(1));
    expect(await db.select(db.stockMovements).get(), isEmpty);
    await stop(t);
  });
  testWidgets('record date filter search and selection retained', (t) async {
    final dao = DeliveryPlanDao(db);
    final first = await dao.createRecordFromDraft(draft(),
        createdAt: DateTime(2026, 12, 17));
    final second = await dao.createRecordFromDraft(draft(),
        createdAt: DateTime(2026, 12, 18));
    task.deliveryRange = DateTimeRange(
        start: DateTime(2026, 12, 18), end: DateTime(2026, 12, 18));
    await start(t);
    expect(find.byKey(ValueKey('plan-record-$first')), findsNothing);
    await t.tap(find.byKey(ValueKey('plan-record-$second')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('plan-search')), '#$second');
    await t.pumpAndSettle();
    await stop(t);
    await start(t);
    expect(task.deliveryRecordId, second);
    expect(task.deliveryQuery, '#$second');
    expect(find.text('计划 #$second'), findsOneWidget);
    await stop(t);
  });
  testWidgets('narrow view exposes original source through local view switch',
      (t) async {
    task.drafts['delivery-plan-review'] = DesktopPlanDraft(draft(), image.path);
    await start(t, size: const Size(900, 700));
    expect(t.takeException(), isNull);
    await t.tap(find.text('原图对照'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('desktop-plan-source')), findsOneWidget);
    await drainSourceReads(t);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('desktop-plan-source')),
            matching: find.byType(Image)),
        findsOneWidget);
    await t.tap(find.text('复核明细'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-save')), findsOneWidget);
    await stop(t);
  });
  for (final outcome in [
    'success',
    'cancel',
    'hidden',
    'generation',
    'failure'
  ]) {
    testWidgets('recognition $outcome never auto commits records', (t) async {
      final completer = Completer<DeliveryPlanOcrDraft>();
      final ocr = TestOcr(completer.future);
      await start(t, ocr: ocr);
      await t.tap(find.byKey(const ValueKey('plan-pick-image')));
      await waitFor(
          t,
          () => find
              .byKey(const ValueKey('plan-image-preview-card'))
              .evaluate()
              .isNotEmpty);
      await t.tap(find.byKey(const ValueKey('plan-start-recognition')));
      // Wait through SecurityFiles/image preparation before cancel/unmount or
      // completing an error. An unobserved mock Future error is not OCR failure.
      await waitFor(t, () => ocr.started.isCompleted);
      if (outcome == 'cancel') {
        await t.tap(find.text('取消'));
        await t.pump();
      }
      if (outcome == 'hidden') await stop(t);
      if (outcome == 'generation') task.invalidateDatabase();
      if (outcome == 'failure') {
        completer.completeError(const DeliveryPlanOcrException('测试识别失败'));
      } else {
        completer.complete(draft());
      }
      await t.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await t.pumpAndSettle();
      expect(await db.select(db.deliveryPlanRecords).get(), isEmpty);
      expect(await db.select(db.orders).get(), isEmpty);
      if (outcome == 'success') {
        expect(task.drafts['delivery-plan-review'], isA<DesktopPlanDraft>());
      } else {
        expect(task.drafts, isEmpty);
      }
      if (outcome == 'failure') expect(find.text('测试识别失败'), findsOneWidget);
      await stop(t);
    });
  }
  testWidgets('clipboard image previews and delivery model selection persists',
      (t) async {
    final bytes =
        Uint8List.fromList(img.encodePng(img.Image(width: 48, height: 48)));
    await start(t,
        readClipboardImage: () async => bytes,
        configStore: _ConfiguredDeliveryModels());
    await t.tap(find.byKey(const ValueKey('plan-search')));
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('plan-image-preview-card')), findsOneWidget);
    final model = find.byKey(const ValueKey('delivery-plan-model'));
    await t.tap(model);
    await t.pumpAndSettle();
    await t.tap(find.text('魔搭 · fixture/vision').last);
    await t.pumpAndSettle();
    expect(
        (task.drafts['delivery-plan-model'] as Map)['model'], 'fixture/vision');
    expect(
        find.byKey(const ValueKey('plan-start-recognition')), findsOneWidget);
    await stop(t);
  });
  testWidgets('delivery image model controls fit desktop widths and scaling',
      (t) async {
    for (final (width, scale) in [
      (800.0, 1.0),
      (800.0, 1.5),
      (1024.0, 1.25),
      (1366.0, 1.0),
      (1440.0, 1.5),
      (1920.0, 1.25),
    ]) {
      await start(t, size: Size(width, 768), textScale: scale);
      expect(find.byKey(const ValueKey('plan-paste-image')), findsOneWidget);
      expect(
          find.byKey(const ValueKey('delivery-plan-model')).evaluate().length,
          lessThanOrEqualTo(1));
      expect(t.takeException(), isNull, reason: 'width=$width scale=$scale');
      await stop(t);
    }
  });
  testWidgets('clipboard recognition persists a protected source image',
      (t) async {
    final bytes =
        Uint8List.fromList(img.encodePng(img.Image(width: 48, height: 48)));
    final completer = Completer<DeliveryPlanOcrDraft>();
    final ocr = TestOcr(completer.future);
    await start(t,
        ocr: ocr,
        readClipboardImage: () async => bytes,
        imageSourceDirectoryProvider: () async => temp);
    await t.tap(find.byKey(const ValueKey('plan-paste-image')));
    await waitFor(
        t,
        () => find
            .byKey(const ValueKey('plan-image-preview-card'))
            .evaluate()
            .isNotEmpty);
    await t.tap(find.byKey(const ValueKey('plan-start-recognition')));
    await waitFor(t, () => ocr.started.isCompleted);
    completer.complete(draft());
    await waitFor(t, () => find.text('取消').evaluate().isEmpty);
    final savedDraft = task.drafts['delivery-plan-review'];
    expect(savedDraft, isA<DesktopPlanDraft>(),
        reason: find
            .byType(Text)
            .evaluate()
            .map((element) => (element.widget as Text).data)
            .whereType<String>()
            .join(' | '));
    final saved = savedDraft as DesktopPlanDraft;
    expect(File(saved.imagePath).existsSync(), isTrue);
    expect(saved.imagePath, contains('delivery_plan_sources'));
    await stop(t);
  });
  testWidgets('save failure rolls back record and retains exact review draft',
      (t) async {
    final review = DesktopPlanDraft(
        await DeliveryPlanDao(db).draftWithBaseLocations(draft()), image.path);
    task.drafts['delivery-plan-review'] = review;
    await start(t);
    await db.customStatement('DROP TABLE delivery_plan_items');
    await t.tap(find.byKey(const ValueKey('plan-save')));
    await t.pumpAndSettle();
    expect(task.drafts['delivery-plan-review'], same(review));
    expect(task.businessSaving, false);
    expect(await db.select(db.deliveryPlanRecords).get(), isEmpty);
    expect(find.text('记录保存失败，识别草稿已保留。刷新后可再次保存。'), findsOneWidget);
    await stop(t);
  });
  testWidgets(
      'keyboard search and batch query work without accidental record save',
      (t) async {
    final id = await DeliveryPlanDao(db).createRecordFromDraft(draft());
    await start(t);
    await t.tap(find.byKey(const ValueKey('plan-search')));
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyF);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('plan-search')))
            .focusNode!
            .hasFocus,
        true);
    await t.enterText(find.byKey(const ValueKey('plan-search')), 'JM261218');
    await t.pumpAndSettle();
    expect(find.byKey(ValueKey('plan-record-$id')), findsOneWidget);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyS);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(await db.select(db.deliveryPlanRecords).get(), hasLength(1));
    await stop(t);
  });
}
