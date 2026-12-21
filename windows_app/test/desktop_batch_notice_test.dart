// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'package:qrscan_windows/shared/widgets/desktop_notice.dart';

void main() {
  test('batch diff groups character positions, unequal lengths and duplicates',
      () {
    expect(batchDifferenceIndexes('ABCD', ['ABCD', 'ABED']), {2});
    expect(batchDifferenceIndexes('ABCD', ['ABCD', 'ABCD']), isEmpty);
    expect(batchDifferenceIndexes('ABCD', ['ABCD', 'AB']), {2, 3});
  });
  testWidgets(
      'global batch difference survives filtering and excludes other dates',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'P', name: '品', boxesPerBoard: 40, piecesPerBox: 12));
    for (final e in [('ABCD', 'D'), ('ABED', 'D'), ('XXXX', 'other')]) {
      await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: p,
          actualBatch: e.$1,
          dateBatch: e.$2,
          initialBoxes: 10,
          boxesPerBoard: 40));
    }
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: BatchCodeText(
                database: db,
                productCode: 'P',
                batch: 'ABCD',
                dateBatch: 'D'))));
    await t.pumpAndSettle();
    final span = t.widget<Text>(find.byType(Text)).textSpan! as TextSpan;
    final children = span.children!.cast<TextSpan>().toList();
    expect(children[2].style!.color, const Color(0xFFDC2626));
    expect(children[0].style, isNull);
    print(
        'BATCH_GLOBAL visible=ABCD peerOutsideFilter=ABED redPosition=2 otherDateIgnored=true');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await db.close();
  });
  testWidgets('desktop notice is top-right compact and action/close work',
      (t) async {
    var acted = 0;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (c) => TextButton(
                    onPressed: () => DesktopNotice.of(c).showSnackBar(SnackBar(
                        content: const Text('已保存'),
                        action: SnackBarAction(
                            label: '查看', onPressed: () => acted++))),
                    child: const Text('操作'))))));
    await t.tap(find.text('操作'));
    await t.pumpAndSettle();
    final notice = find.byKey(const ValueKey('desktop-notice'));
    expect(notice, findsOneWidget);
    expect(t.getSize(notice).width, lessThanOrEqualTo(340));
    expect(t.getTopLeft(notice).dy, lessThan(40));
    expect(find.byType(SnackBar), findsNothing);
    await t.tap(find.text('查看'));
    await t.pumpAndSettle();
    expect(acted, 1);
    expect(notice, findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
}
