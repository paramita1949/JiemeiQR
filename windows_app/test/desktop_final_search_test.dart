import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_search.dart';

void main() {
  testWidgets(
      'global search literal input selects exact order and inventory without mutation',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'X%01', name: '关联产品', boxesPerBoard: 40, piecesPerBox: 12));
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'BATCH01',
        dateBatch: '261218',
        initialBoxes: 20,
        boxesPerBoard: 40));
    final o = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'SEARCH-01',
        merchantName: '目标商家',
        orderDate: DateTime(2026, 12, 18)));
    expect((await desktopSearch(db, '目标商家')).single.id, o);
    expect((await desktopSearch(db, 'X%01')).single.id, b);
    expect(await desktopSearch(db, '%'), hasLength(1));
    await t.binding.setSurfaceSize(const Size(1200, 800));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (c) => TextButton(
                    onPressed: () => showDialog<DesktopSearchHit>(
                        context: c,
                        builder: (_) => DesktopSearchDialog(database: db)),
                    child: const Text('搜索'))))));
    await t.tap(find.text('搜索'));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('desktop-global-search-input')), 'SEARCH-01');
    await t.pumpAndSettle();
    expect(find.byKey(ValueKey('desktop-search-orders-$o')), findsOneWidget);
    await t.tap(find.byKey(ValueKey('desktop-search-orders-$o')));
    await t.pumpAndSettle();
    expect(find.byType(DesktopSearchDialog), findsNothing);
    expect(await db.select(db.orders).get(), hasLength(1));
    await t.pumpWidget(const SizedBox());
    await t.binding.setSurfaceSize(null);
    await db.close();
  });
}
