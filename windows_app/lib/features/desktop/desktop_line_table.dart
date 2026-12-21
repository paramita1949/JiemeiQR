import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';

class DesktopLineTable extends StatelessWidget {
  const DesktopLineTable(
      {super.key,
      required this.detail,
      required this.database,
      required this.selectedBatch,
      required this.busy,
      required this.onSelect,
      required this.onPicked,
      required this.onEdit});
  final OrderDetail detail;
  final AppDatabase database;
  final int? selectedBatch;
  final bool busy;
  final ValueChanged<int> onSelect;
  final void Function(OrderDetailLine, bool) onPicked;
  final ValueChanged<OrderDetailLine> onEdit;
  Widget cell(Widget child, int flex, {bool number = false}) => Expanded(
      flex: flex,
      child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Align(
              alignment: number ? Alignment.centerRight : Alignment.centerLeft,
              child: child)));
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
        container: true,
        label: '商品明细表格',
        child: Column(children: [
          Container(
              height: 36,
              color: colors.surfaceContainerLow,
              child: Row(children: [
                cell(const Text('产品号 / 品名', style: TextStyle(fontSize: 14)), 4),
                cell(
                    const Text('批号 / 日期批号', style: TextStyle(fontSize: 14)), 4),
                cell(const Text('件数', style: TextStyle(fontSize: 14)), 2,
                    number: true),
                cell(const Text('箱数', style: TextStyle(fontSize: 14)), 2,
                    number: true),
                cell(const Text('拣货', style: TextStyle(fontSize: 14)), 2),
                cell(const Text('操作', style: TextStyle(fontSize: 14)), 2)
              ])),
          Expanded(
              child: detail.lines.isEmpty
                  ? const Center(child: Text('暂无产品，请添加商品明细后完成运单。'))
                  : ListView.builder(
                      key: const ValueKey('desktop-detail-rows'),
                      itemExtent: math.max(
                          80,
                          (MediaQuery.textScalerOf(context).scale(14) +
                                      MediaQuery.textScalerOf(context)
                                          .scale(12)) *
                                  1.4 +
                              16),
                      itemCount: detail.lines.length,
                      itemBuilder: (context, i) {
                        final l = detail.lines[i];
                        return Material(
                            color: selectedBatch == l.batch.id
                                ? colors.primaryContainer
                                : colors.surface,
                            child: InkWell(
                                onTap: () => onSelect(l.batch.id),
                                child: Container(
                                    decoration: BoxDecoration(
                                        border: Border(
                                            bottom: BorderSide(
                                                color: colors.outlineVariant))),
                                    child: Row(children: [
                                      cell(
                                          Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(l.product.code,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                        fontFamily: 'Consolas',
                                                        fontSize: 20,
                                                        fontWeight:
                                                            FontWeight.w700)),
                                                Text(l.product.name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                        fontSize: 14,
                                                        color: colors
                                                            .onSurfaceVariant))
                                              ]),
                                          4),
                                      cell(
                                          Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                BatchCodeText(
                                                    database: database,
                                                    productCode: l.product.code,
                                                    dateBatch:
                                                        l.batch.dateBatch,
                                                    batch: l.batch.actualBatch,
                                                    style: const TextStyle(
                                                        fontFamily: 'Consolas',
                                                        fontSize: 18,
                                                        fontWeight:
                                                            FontWeight.w700)),
                                                Text(l.batch.dateBatch,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                        fontSize: 14,
                                                        color: colors
                                                            .onSurfaceVariant))
                                              ]),
                                          4),
                                      cell(
                                          Text(
                                              (l.item.boxes *
                                                      l.item.piecesPerBox)
                                                  .toString(),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis),
                                          2,
                                          number: true),
                                      cell(Text(l.item.boxes.toString()), 2,
                                          number: true),
                                      cell(
                                          Checkbox(
                                              semanticLabel:
                                                  '拣货 ${l.product.name} ${l.batch.actualBatch}',
                                              value: l.item.isPicked,
                                              onChanged: busy ||
                                                      detail.order.status ==
                                                          OrderStatus.done
                                                  ? null
                                                  : (v) =>
                                                      onPicked(l, v ?? false)),
                                          2),
                                      cell(
                                          IconButton(
                                              tooltip: '编辑商品数量',
                                              icon: const Icon(
                                                  Icons.edit_outlined,
                                                  size: 16),
                                              onPressed: busy ||
                                                      detail.order.status ==
                                                              OrderStatus
                                                                  .done &&
                                                          !l.item.isException
                                                  ? null
                                                  : () => onEdit(l)),
                                          2),
                                    ]))));
                      })),
        ]));
  }
}
