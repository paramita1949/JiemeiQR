// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_stocktake.dart';
import 'package:qrscan_windows/data/daos/stocktake_dao.dart';

void main() {
  testWidgets(
      'native stocktake floor counts statuses history never change stock',
      (t) async {
    t.view.physicalSize = const Size(1040, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '20148', name: '测试品', boxesPerBoard: 40, piecesPerBox: 12));
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'ABCD',
        dateBatch: '2029.9.25',
        initialBoxes: 100,
        boxesPerBoard: 40,
        hasShipped: const Value(true)));
    await t.pumpWidget(
        MaterialApp(home: Scaffold(body: DesktopStocktake(database: db))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('stocktake-create')));
    await t.pumpAndSettle();
    expect((await db.select(db.stocktakeItems).get()).length, 1);
    await t.enterText(find.byKey(const ValueKey('stocktake-boards-1')), '2');
    await t.enterText(find.byKey(const ValueKey('stocktake-boxes-1')), '5');
    await t.tap(find.text('已盘'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const ValueKey('stocktake-save')));
    await t.tap(find.byKey(const ValueKey('stocktake-save')));
    await t.pumpAndSettle();
    final item = (await db.select(db.stocktakeItems).get()).single;
    expect(item.status, 1);
    final stats =
        await StocktakeDao(db).loadFloorStatsForSession(item.sessionId);
    expect(jsonDecode(stats[item.id]!)['entries'][0]['boards'], 2);
    expect((await db.select(db.batches).get()).single.initialBoxes, 100);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    await t.tap(find.byKey(const ValueKey('stocktake-complete')));
    await t.pumpAndSettle();
    await t.tap(find.text('确认'));
    await t.pumpAndSettle();
    expect((await db.select(db.stocktakeSessions).get()).single.status, 1);
    await t.tap(find.text('继续修改'));
    await t.pumpAndSettle();
    expect((await db.select(db.stocktakeSessions).get()).single.status, 0);
    print(
        'STOCKTAKE boards=2 boxes=5 counted=85 status=checked reopened=true stock100 unchanged batch=$b');
    await t.pump(const Duration(seconds: 5));
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await db.close();
  });
}
