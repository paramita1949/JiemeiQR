import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart' show OrderStatus;
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'desktop_data.dart';
import 'desktop_dates.dart';
import 'desktop_order_components.dart';
import 'desktop_status_badge.dart';

class DesktopSourceOrdersDialog extends StatelessWidget {
  const DesktopSourceOrdersDialog(
      {super.key,
      required this.row,
      required this.future,
      this.onOpenBatch,
      this.onClose,
      this.onOpenOrder,
      this.inline = false,
      this.sourceOptions = const [],
      this.onSwitchSource});
  final DesktopPickingRow row;
  final Future<List<OrderRestockWaybillLine>> future;
  final VoidCallback? onOpenBatch;
  final VoidCallback? onClose;
  final ValueChanged<int>? onOpenOrder;
  final bool inline;
  final List<DesktopPickingRow> sourceOptions;
  final ValueChanged<DesktopPickingRow>? onSwitchSource;
  @override
  Widget build(BuildContext context) => FutureBuilder<
          List<OrderRestockWaybillLine>>(
      future: future,
      builder: (context, s) {
        final lines = [...?s.data]..sort((a, b) {
            final n = b.totalBoxes.compareTo(a.totalBoxes);
            return n != 0 ? n : b.orderDate.compareTo(a.orderDate);
          });
        final size = MediaQuery.sizeOf(context);
        final content = SizedBox(
            width: inline ? double.infinity : math.min(580, size.width - 64),
            height: inline
                ? double.infinity
                : math.min(math.min(640, size.height - 80),
                    s.hasData ? 220 + lines.length * 124 : 300),
            child: Column(
                key: const ValueKey('desktop-source-orders'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
                      child: Row(children: [
                        Expanded(
                            child: Text(row.productCode,
                                style: const TextStyle(
                                    fontSize: 22,
                                    fontFamily: 'Consolas',
                                    fontWeight: FontWeight.w700))),
                        if (onSwitchSource != null)
                          PopupMenuButton<DesktopPickingRow>(
                              tooltip: '切换来源批次',
                              onSelected: onSwitchSource,
                              itemBuilder: (_) => [
                                    for (final option in sourceOptions)
                                      PopupMenuItem(
                                          value: option,
                                          child: Text(
                                              '${option.productCode} · ${option.actualBatch} · ${option.dateBatch}'))
                                  ],
                              icon: const Icon(Icons.swap_horiz, size: 20)),
                        IconButton(
                            tooltip: '关闭来源订单',
                            onPressed: onClose ?? () => Navigator.pop(context),
                            icon: const Icon(Icons.close, size: 20))
                      ])),
                  Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Wrap(
                          spacing: 24,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            DesktopBatchIdentity(
                                batch: row.actualBatch,
                                date: row.dateBatch,
                                variants: row.batchCodeVariants),
                            DesktopBoxQuantity(
                                boxes: row.boxes,
                                boxesPerBoard: row.boxesPerBoard,
                                boxesPerLayer: row.boxesPerLayer,
                                pieces: row.pieces),
                            DesktopStockRemainder(
                                actual: row.actualInventoryBoxes,
                                reserved: row.availableAfterReserveBoxes,
                                boxesPerBoard: row.boxesPerBoard,
                                boxesPerLayer: row.boxesPerLayer),
                            if (onOpenBatch != null)
                              TextButton.icon(
                                  onPressed: onOpenBatch,
                                  icon: const Icon(Icons.inventory_2_outlined,
                                      size: 18),
                                  label: const Text('查看库存'))
                          ])),
                  Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: Text('库位：${row.location ?? '未填写'}',
                          style: Theme.of(context).textTheme.bodySmall)),
                  const Divider(height: 1),
                  Expanded(
                      child: s.hasError
                          ? const Center(child: Text('来源订单读取失败，请关闭后重试'))
                          : !s.hasData
                              ? const Center(child: CircularProgressIndicator())
                              : lines.isEmpty
                                  ? const Center(child: Text('当前查询范围内没有来源订单'))
                                  : ListView.separated(
                                      itemCount: lines.length,
                                      separatorBuilder: (_, __) =>
                                          const Divider(height: 1),
                                      itemBuilder: (context, i) {
                                        final l = lines[i];
                                        return ListTile(
                                            isThreeLine: true,
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                                    horizontal: 16,
                                                    vertical: 6),
                                            title: Text(l.waybillNo,
                                                style: const TextStyle(
                                                    fontSize: 20,
                                                    fontFamily: 'Consolas',
                                                    fontWeight:
                                                        FontWeight.w700)),
                                            subtitle: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(l.merchantName,
                                                      style: const TextStyle(
                                                          fontSize: 16)),
                                                  Wrap(
                                                      spacing: 12,
                                                      runSpacing: 4,
                                                      children: [
                                                        Text(desktopDate(
                                                            l.orderDate)),
                                                        Text(
                                                            '${l.batchCount} 个批号'),
                                                        if (l.scannerGun
                                                                ?.isNotEmpty ==
                                                            true)
                                                          Text(l.scannerGun!)
                                                      ]),
                                                  const SizedBox(height: 4),
                                                  DesktopStatusBadge(
                                                      status: l.status ==
                                                              OrderStatus.done
                                                          ? OrderStatus.done
                                                          : l.isFullyPicked
                                                              ? OrderStatus
                                                                  .picked
                                                              : OrderStatus
                                                                  .pending)
                                                ]),
                                            trailing: DesktopBoxQuantity(
                                                key: ValueKey(
                                                    'desktop-source-quantity-${l.orderId}'),
                                                boxes: l.totalBoxes,
                                                boxesPerBoard: l.boxesPerBoard,
                                                boxesPerLayer: l.boxesPerLayer),
                                            onTap: () => onOpenOrder != null
                                                ? onOpenOrder!(l.orderId)
                                                : Navigator.pop(
                                                    context, l.orderId));
                                      }))
                ]));
        return inline
            ? Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: Material(
                        color: Theme.of(context).colorScheme.surface,
                        child: content)))
            : Dialog(child: content);
      });
}
