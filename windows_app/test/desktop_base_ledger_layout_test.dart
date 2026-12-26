import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

Finder keyed(String value) => find.byKey(ValueKey(value));

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('base ledger columns and editor drag survive restart', (t) async {
    t.view.physicalSize = const Size(1600, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '72067', name: '六神花露水', boxesPerBoard: 40, piecesPerBox: 30));
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'FCKBPEZ',
        dateBatch: '2029.9.10',
        initialBoxes: 3480,
        boxesPerBoard: 40,
        location: const Value('4楼-C-A 4楼-过道')));
    final store = MemoryDesktopStore();
    final prefs = await DesktopPreferences.load(store: store);
    addTearDown(prefs.dispose);
    Widget app() => captureUi(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: prefs.theme,
        home: DesktopShell(
            database: db,
            preferences: prefs,
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {})));
    Future<void> mount() async {
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      await t.tap(keyed('desktop-nav-base'));
      await t.pumpAndSettle();
      await t.tap(keyed('base-batch-$b'));
      await t.pumpAndSettle();
    }

    await mount();
    final editor = keyed('desktop-base-editor');
    final handle = keyed('base-editor-splitter');
    final initial = t.getSize(editor).width;
    // ignore: avoid_print
    print(
        'initial=$initial grouped=${find.text('产品 / 批号 / 日期批号').evaluate().isNotEmpty} handle=${handle.evaluate().isNotEmpty}');
    expect(initial, inInclusiveRange(400, 460));
    expect(find.text('产品 / 批号 / 日期批号'), findsNothing);
    for (final column in [
      'code',
      'batch',
      'date',
      'location',
      'initial',
      'current'
    ]) {
      final header = keyed('base-ledger-heading-$column');
      final cell = keyed('base-ledger-$column-$b');
      expect(header, findsOneWidget);
      expect(cell, findsOneWidget);
      expect(t.getRect(header).left, closeTo(t.getRect(cell).left, 0.01));
      expect(t.getRect(header).width, closeTo(t.getRect(cell).width, 0.01));
    }
    final locationHeader = t.getRect(keyed('base-ledger-heading-location'));
    final currentHeader = t.getRect(keyed('base-ledger-heading-current'));
    // ignore: avoid_print
    print(
        'locationAtEnd=${locationHeader.left >= currentHeader.right} locationX=${locationHeader.left} currentX=${currentHeader.left}');
    expect(locationHeader.left, closeTo(currentHeader.right, .01));
    final qty = find.descendant(
        of: keyed('base-ledger-initial-$b'), matching: find.text('3480'));
    final code = find.descendant(
        of: keyed('base-ledger-code-$b'), matching: find.text('72067'));
    expect(t.widget<Text>(qty).style?.fontSize,
        t.widget<Text>(code).style?.fontSize);
    expect(t.widget<Text>(qty).style?.fontSize, 16);
    final newProduct = keyed('base-new-product');
    final newBatch = keyed('base-new-batch');
    expect(
        find.descendant(
            of: keyed('base-product-catalog'), matching: newProduct),
        findsOneWidget);
    expect(find.descendant(of: keyed('base-ledger-panel'), matching: newBatch),
        findsOneWidget);
    await captureDesktopUi(t, 'ledger-default');
    final location = keyed('base-location');
    await t.ensureVisible(location);
    await t.enterText(location, '保留草稿');
    await t.drag(handle, const Offset(-120, 0));
    await t.pumpAndSettle();
    final expanded = t.getSize(editor).width;
    expect(expanded, greaterThan(initial + 90));
    expect(t.widget<TextField>(location).controller!.text, '保留草稿');
    await t.drag(handle, const Offset(50, 0));
    await t.pumpAndSettle();
    final saved = t.getSize(editor).width;
    expect(saved, lessThan(expanded - 25));
    expect(store.documents['base_editor_layout'], isNotNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await mount();
    expect(t.getSize(editor).width, closeTo(saved, 1));
    t.view.physicalSize = const Size(800, 768);
    await t.pumpAndSettle();
    expect(t.getSize(editor).width, lessThan(saved));
    expect(t.takeException(), isNull);
    t.view.physicalSize = const Size(1600, 900);
    await t.pumpAndSettle();
    expect(t.getSize(editor).width, closeTo(saved, 1));
    await t.tap(newProduct);
    await t.pumpAndSettle();
    expect(t.widget<TextField>(keyed('base-code')).controller!.text, '');
    expect(t.widget<TextButton>(newBatch).onPressed, isNull);
    await t.tap(keyed('base-product-$p'));
    await t.pumpAndSettle();
    await t.tap(newBatch);
    await t.pumpAndSettle();
    expect(t.widget<TextField>(keyed('base-code')).controller!.text, '72067');
    expect(t.widget<TextField>(keyed('base-batch')).controller!.text, '');
    // ignore: avoid_print
    print('fixed size 16, default=$initial expanded=$expanded restored=$saved');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
}
