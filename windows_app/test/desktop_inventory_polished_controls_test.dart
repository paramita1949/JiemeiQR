// ignore_for_file: avoid_print
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final dark in [false, true]) {
    for (final width in [800.0, 1920.0]) {
      testWidgets('polished no-check controls dark=$dark width=$width',
          (t) async {
        t.view.physicalSize = Size(width, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final p = await db.into(db.products).insert(ProductsCompanion.insert(
            code: '19723',
            name: '195ml上海花露水',
            boxesPerBoard: 40,
            piecesPerBox: 30));
        for (var i = 0; i < 2; i++) {
          await db.into(db.batches).insert(BatchesCompanion.insert(
              productId: p,
              actualBatch: 'FAIAAEZ-$i',
              dateBatch: '2029.1.8',
              initialBoxes: 100,
              boxesPerBoard: 40,
              receivedAt: Value(DateTime(2026 + i, 1, 1)),
              location: Value(i == 0 ? '1楼-A' : '4楼-E')));
        }
        await t.pumpWidget(captureUi(MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: dark ? DesktopPreferences().darkTheme : desktopCaptureTheme,
            home: Scaffold(body: DesktopInventory(database: db)))));
        await t.pumpAndSettle();
        expect(find.byIcon(Icons.check), findsNothing);
        expect(find.byType(ChoiceChip), findsNothing);
        final year = find.byKey(const ValueKey('inventory-year-2026'));
        await t.tap(year);
        await t.pumpAndSettle();
        expect(t.widget<InventoryFacet>(year).selected, true);
        expect(find.byKey(const ValueKey('desktop-inventory-2')), findsNothing);
        final rect = t.getRect(year);
        await t.tap(year);
        await t.pumpAndSettle();
        expect(t.getRect(year), rect);
        await t.ensureVisible(
            find.byKey(const ValueKey('inventory-filter-location')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('inventory-filter-location')));
        await t.pumpAndSettle();
        expect(find.byType(CheckboxListTile), findsNothing);
        expect(find.byType(Checkbox), findsNothing);
        expect(find.text('已选 2 / 2'), findsOneWidget);
        await t.tap(find.text('清空选择'));
        await t.pumpAndSettle();
        await t.tap(find.descendant(
            of: find.byType(AlertDialog), matching: find.text('4楼-E')));
        await t.pumpAndSettle();
        expect(find.text('已选 1 / 2'), findsOneWidget);
        expect(find.text('已选'), findsOneWidget);
        await t.tap(find.text('应用'));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('desktop-inventory-1')), findsNothing);
        expect(
            find.byKey(const ValueKey('desktop-inventory-2')), findsOneWidget);
        await t.tap(find.text('清除列筛选'));
        await t.pumpAndSettle();
        expect(
            find.byKey(const ValueKey('desktop-inventory-1')), findsOneWidget);
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
        expect(t.takeException(), isNull);
        print(
            'POLISHED_CONTROL dark=$dark width=$width noChecks=true stablePills=true selectedSemantics=true filteredRows=true keyboardFocus=true');
        FocusManager.instance.primaryFocus?.unfocus();
        await t.pumpAndSettle();
        if (width == 1920) {
          await captureDesktopUi(
              t, 'inventory-polished-${dark ? "dark" : "light"}');
        }
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        await db.close();
      });
    }
  }
  testWidgets('facet keyboard activation and reduced motion have stable bounds',
      (t) async {
    var selected = false;
    await t.pumpWidget(MaterialApp(
        theme: desktopCaptureTheme,
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!),
        home: Scaffold(
            body: StatefulBuilder(
                builder: (context, update) => Center(
                    child: InventoryFacet(
                        key: const ValueKey('test-facet'),
                        label: const Text('2026'),
                        selected: selected,
                        onSelected: (v) => update(() => selected = v)))))));
    await t.pumpAndSettle();
    final facet = find.byKey(const ValueKey('test-facet'));
    final bounds = t.getRect(facet);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(selected, true);
    expect(t.getRect(facet), bounds);
    final animation =
        find.descendant(of: facet, matching: find.byType(AnimatedContainer));
    expect(t.widget<AnimatedContainer>(animation).duration, Duration.zero);
    expect(find.byIcon(Icons.check), findsNothing);
    expect(t.takeException(), isNull);
    print(
        'FACET_ACCESSIBILITY keyboardEnter=true reducedMotionZero=true boundsStable=true noChecks=true');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
}
