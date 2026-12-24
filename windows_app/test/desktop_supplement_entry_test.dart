// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_base_editor.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';

void main() {
  testWidgets('supplement print entry sits before cancel in batch editor',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final id = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '72067',
        name: '六神花露水195ML',
        boxesPerBoard: 40,
        piecesPerBox: 30));
    await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: id,
        actualBatch: 'FCHBLEZ',
        dateBatch: '2029.9.7',
        initialBoxes: 0,
        boxesPerBoard: 40));
    final entry = BaseInfoEntry(
        product: (await db.select(db.products).get()).single,
        batch: (await db.select(db.batches).get()).single,
        currentBoxes: 0);
    await t.binding.setSurfaceSize(const Size(1000, 768));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopBaseEditor(
                database: db,
                task: DesktopTaskContext(),
                entry: entry,
                onSaved: (_, __) {},
                onCancel: () {}))));
    await t.pumpAndSettle();
    final button = find.byTooltip('补码打印');
    print('SUPPLEMENT_ENTRY_COUNT=${button.evaluate().length}');
    expect(button, findsOneWidget);
    expect(t.getRect(button).right,
        lessThanOrEqualTo(t.getRect(find.text('取消')).left));
    expect(t.takeException(), isNull);
    print('SUPPLEMENT_ENTRY_BEFORE_CANCEL=true');
    await t.pumpWidget(const SizedBox());
  });
}
