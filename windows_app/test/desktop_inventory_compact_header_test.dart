// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('compact header adjacency and content widths $width $scale',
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
        await db.into(db.batches).insert(BatchesCompanion.insert(
            productId: p,
            actualBatch: 'FAIAAEZ',
            dateBatch: '2029.1.8',
            initialBoxes: 100,
            boxesPerBoard: 40));
        await t.pumpWidget(captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            debugShowCheckedModeBanner: false,
            builder: (ctx, w) => MediaQuery(
                data: MediaQuery.of(ctx)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: w!),
            home: Scaffold(body: DesktopInventory(database: db)))));
        await t.pumpAndSettle();
        expect(find.byIcon(Icons.check), findsNothing);
        expect(find.byType(ChoiceChip), findsNothing);
        final label = find.descendant(
            of: find.byKey(const ValueKey('inventory-header-name')),
            matching: find.text('品名'));
        final filter = find.byKey(const ValueKey('inventory-filter-name'));
        final gap = t.getRect(filter).left - t.getRect(label).right;
        expect(gap, lessThanOrEqualTo(4));
        expect(gap, greaterThanOrEqualTo(0));
        expect(find.byKey(const ValueKey('inventory-column-menu-name')),
            findsNothing);
        final reserved = t
            .getSize(find.byKey(const ValueKey('inventory-header-reserved')))
            .width;
        expect(reserved, lessThan(100 * scale));
        final name = t
            .getSize(find.byKey(const ValueKey('inventory-header-name')))
            .width;
        final batch = t
            .getSize(find.byKey(const ValueKey('inventory-header-batch')))
            .width;
        expect(name, greaterThan(reserved));
        expect(batch, lessThan(150 * scale));
        expect(
            t
                .getSize(find.byKey(const ValueKey('inventory-cell-name-1')))
                .width,
            name);
        await t.tap(find.byKey(const ValueKey('inventory-filter-code')));
        await t.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        await t.tap(find.text('取消'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        print(
            'COMPACT_HEADER width=$width text=$scale gap=$gap name=$name batch=$batch reserved=$reserved menuArrowRemoved=true');
        if (width == 1920 && scale == 1) {
          await captureDesktopUi(t, 'inventory-compact-auto-width');
        }
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        await db.close();
      });
    }
  }
}
