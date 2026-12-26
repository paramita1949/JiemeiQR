import 'package:flutter/material.dart';
import 'desktop_data.dart';
import 'desktop_dates.dart';
import 'desktop_status_badge.dart';

class DesktopInlineSourceOrders extends StatelessWidget {
  const DesktopInlineSourceOrders(
      {super.key, required this.row, this.onOpenOrder, this.onOpenBatch});

  final DesktopPickingRow row;
  final ValueChanged<int>? onOpenOrder;
  final VoidCallback? onOpenBatch;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('来源订单 · 库位：${row.location ?? '未填写'}',
                    style: Theme.of(context).textTheme.labelLarge),
                if (onOpenBatch != null)
                  TextButton(onPressed: onOpenBatch, child: const Text('查看库存')),
              ]),
          for (final source in row.sources) ...[
            const Divider(height: 1),
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              onTap: onOpenOrder == null
                  ? null
                  : () => onOpenOrder!(source.orderId),
              title: Wrap(spacing: 12, runSpacing: 4, children: [
                Text(source.waybill,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(source.merchant),
                Text('${source.boxes} 箱',
                    key: ValueKey('desktop-source-quantity-${source.orderId}')),
              ]),
              subtitle: Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(desktopDate(source.date)),
                    if (source.scannerGun?.trim().isNotEmpty == true)
                      Text('扫码枪 ${source.scannerGun}'),
                    DesktopStatusBadge(status: source.status),
                  ]),
            ),
          ],
          if (row.sources.isEmpty) const Text('当前查询范围内没有来源订单'),
        ]),
      ),
    );
  }
}
