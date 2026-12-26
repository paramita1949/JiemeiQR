import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_picking_summary.dart';

void main() {
  for (final quantity in [56, 57]) {
    for (final width in [800.0, 1440.0]) {
      for (final scale in [1.0, 1.5]) {
        testWidgets('picking preparation $quantity at $width scale $scale',
            (t) async {
          t.view.physicalSize = Size(width, 800);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          final products = ProductDao(db);
          final p = await products.createProduct(
              code: '72067',
              name: '点数产品',
              boxesPerBoard: 40,
              piecesPerBox: 12,
              boxesPerLayer: const Value(8));
          final b = await products.createBatch(
              productId: p,
              actualBatch: 'B',
              dateBatch: '2026.12.26',
              initialBoxes: 100);
          final orders = OrderDao(db);
          final o = await orders.createOrder(
              waybillNo: 'PICKING-$quantity',
              merchantName: '拣货客户',
              orderDate: DateTime(2026, 12, 26));
          await orders.addOrderItem(
              orderId: o,
              productId: p,
              batchId: b,
              boxes: quantity,
              boxesPerBoard: 40,
              piecesPerBox: 12);
          final rows =
              await DesktopData(db).watchPickingSummary(picked: false).first;
          expect(rows.single.boxesPerLayer, 8);
          expect(rows.single.actualInventoryBoxes, 100);
          expect(rows.single.availableAfterReserveBoxes, 100 - quantity);
          await t.pumpWidget(MaterialApp(
              builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!),
              home: Scaffold(
                  body: DesktopPickingSummary(
                      picked: false, rows: rows, onOpenOrders: (_) {}))));
          await t.pumpAndSettle();
          final preparation =
              quantity == 56 ? '56箱＝1板＋16箱（2层）' : '57箱＝1板＋17箱（2层+1箱）';
          expect(find.text(preparation), findsOneWidget);
          await t.ensureVisible(find.text(preparation));
          await t.pumpAndSettle();
          expect(t.getRect(find.text(preparation)).right,
              lessThanOrEqualTo(width));
          expect(find.text('实际余量 2板＋20箱（2层+4箱）'), findsOneWidget);
          expect(find.text(quantity == 56 ? '扣预占后 1板＋4箱' : '扣预占后 1板＋3箱'),
              findsOneWidget);
          expect(t.takeException(), isNull);
          final remaining = 100 - quantity;
          // ignore: avoid_print
          print(
              'PICKING_UI=$preparation|WIDTH=$width|SCALE=$scale|PHYSICAL=100|REMAINING=$remaining');
          await t.pumpWidget(const SizedBox.shrink());
          await t.pumpAndSettle();
          await db.close();
        });
      }
    }
  }
}
