import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'desktop_dates.dart';
import 'package:qrscan_windows/shared/widgets/batch_identity.dart';

class DesktopDailyOrderRow {
  const DesktopDailyOrderRow(
      this.orderId, this.waybill, this.merchant, this.boxes);
  final int? orderId;
  final String waybill, merchant;
  final int boxes;
}

Stream<List<DesktopDailyOrderRow>> watchDesktopDailyOrders(
    AppDatabase db, DateTimeRange range, String code,
    {String? batch, String? dateBatch}) {
  return db
      .customSelect('''
    SELECT m.order_id, o.waybill_no, o.merchant_name, SUM(m.boxes) AS boxes
    FROM stock_movements m
    JOIN batches b ON b.id=m.batch_id JOIN products p ON p.id=b.product_id
    LEFT JOIN orders o ON o.id=m.order_id
    WHERE m.type=? AND m.movement_date>=? AND m.movement_date<? AND p.code=?
      AND (? IS NULL OR b.actual_batch=?) AND (? IS NULL OR b.date_batch=?)
    GROUP BY m.order_id, o.waybill_no, o.merchant_name
    ORDER BY boxes DESC, o.waybill_no
  ''', variables: [
        Variable.withInt(StockMovementType.orderOut.index),
        Variable.withDateTime(desktopDay(range.start)),
        Variable.withDateTime(
            DateTime(range.end.year, range.end.month, range.end.day + 1)),
        Variable.withString(code),
        Variable<String>(batch),
        Variable<String>(batch),
        Variable<String>(dateBatch),
        Variable<String>(dateBatch)
      ], readsFrom: {
        db.stockMovements,
        db.orders,
        db.batches,
        db.products
      })
      .watch()
      .map((rows) => [
            for (final r in rows)
              DesktopDailyOrderRow(
                  r.readNullable<int>('order_id'),
                  r.readNullable<String>('waybill_no') ?? '运单已删除',
                  r.readNullable<String>('merchant_name') ?? '未记录商家',
                  r.read<int>('boxes'))
          ]);
}

class DesktopDailyOrders extends StatelessWidget {
  const DesktopDailyOrders(
      {super.key,
      required this.database,
      required this.range,
      required this.code,
      this.batch,
      this.dateBatch,
      this.onOpenOrder,
      this.onAllBatches});
  final AppDatabase database;
  final DateTimeRange range;
  final String code;
  final String? batch, dateBatch;
  final ValueChanged<int>? onOpenOrder;
  final VoidCallback? onAllBatches;
  @override
  Widget build(BuildContext context) => Card(
      key: const ValueKey('desktop-daily-source-orders'),
      margin: EdgeInsets.zero,
      child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                  child: Text('$code · 出库订单',
                      style: Theme.of(context).textTheme.titleLarge)),
              if (batch != null && onAllBatches != null)
                TextButton(
                    onPressed: onAllBatches,
                    key: const ValueKey('desktop-daily-all-batches'),
                    child: const Text('全部批号'))
            ]),
            const SizedBox(height: 8),
            Text(desktopRangeText(range)),
            if (batch != null)
              BatchCodeText(
                  database: database,
                  productCode: code,
                  dateBatch: dateBatch ?? '',
                  batch: batch!,
                  prefix: '批号 ',
                  suffix: ' / ${dateBatch ?? ''}'),
            const SizedBox(height: 16),
            const Row(children: [
              Expanded(flex: 3, child: Text('运单号')),
              Expanded(flex: 4, child: Text('商家')),
              Expanded(flex: 2, child: Text('箱数', textAlign: TextAlign.right))
            ]),
            const Divider(),
            Expanded(
                child: StreamBuilder<List<DesktopDailyOrderRow>>(
                    stream: watchDesktopDailyOrders(database, range, code,
                        batch: batch, dateBatch: dateBatch),
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return const Center(child: Text('订单来源读取失败，请返回重试'));
                      }
                      if (!snapshot.hasData) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final rows = snapshot.data!;
                      return Column(children: [
                        Expanded(
                            child: rows.isEmpty
                                ? const Center(child: Text('所选日期暂无对应出库订单'))
                                : ListView.builder(
                                    itemCount: rows.length,
                                    itemBuilder: (context, i) {
                                      final row = rows[i];
                                      return Padding(
                                          padding: const EdgeInsets.symmetric(
                                              vertical: 10),
                                          child: Row(children: [
                                            Expanded(
                                                flex: 3,
                                                child: InkWell(
                                                    onTap: row.orderId == null ||
                                                            onOpenOrder == null
                                                        ? null
                                                        : () => onOpenOrder!(
                                                            row.orderId!),
                                                    child: Padding(
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                                vertical: 8),
                                                        child: Text(row.waybill,
                                                            style: TextStyle(
                                                                color: Theme.of(
                                                                        context)
                                                                    .colorScheme
                                                                    .primary,
                                                                fontWeight:
                                                                    FontWeight.w600))))),
                                            Expanded(
                                                flex: 4,
                                                child: Text(row.merchant)),
                                            Expanded(
                                                flex: 2,
                                                child: Text('${row.boxes}',
                                                    textAlign: TextAlign.right,
                                                    style: const TextStyle(
                                                        fontWeight:
                                                            FontWeight.w600)))
                                          ]));
                                    })),
                        const Divider(),
                        Row(children: [
                          Expanded(child: Text('${rows.length} 单 · 合计')),
                          Text('${rows.fold<int>(0, (n, r) => n + r.boxes)} 箱',
                              key: const ValueKey('desktop-daily-source-total'),
                              style: const TextStyle(
                                  fontSize: 20, fontWeight: FontWeight.w700))
                        ])
                      ]);
                    }))
          ])));
}
