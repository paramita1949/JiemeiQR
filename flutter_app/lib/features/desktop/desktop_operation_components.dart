import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/stock_dao.dart';

/// Read-only operational cards. No sample values or inferred financial figures.
class DesktopOperationalComponent extends StatefulWidget {
  const DesktopOperationalComponent(
      {super.key,
      required this.database,
      required this.type,
      required this.onOpenOrders,
      required this.onOpenInventory});
  final AppDatabase database;
  final String type;
  final VoidCallback onOpenOrders, onOpenInventory;
  @override
  State<DesktopOperationalComponent> createState() =>
      _DesktopOperationalComponentState();
}

class _DesktopOperationalComponentState
    extends State<DesktopOperationalComponent> {
  late Future<List<(String, int)>> _future;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(DesktopOperationalComponent old) {
    super.didUpdateWidget(old);
    if (old.database != widget.database || old.type != widget.type) _load();
  }

  void _load() {
    _future = () async {
      if (widget.type == 'order-status') {
        final rows = await widget.database.select(widget.database.orders).get();
        return [
          ('待拣货', rows.where((r) => r.status == OrderStatus.pending).length),
          ('已拣货', rows.where((r) => r.status == OrderStatus.picked).length),
          ('已出库', rows.where((r) => r.status == OrderStatus.done).length)
        ];
      }
      final rows = await StockDao(widget.database).inventoryDetailRows();
      final values = <String, int>{};
      for (final r in rows) {
        values.update(
            '${r.product.code} · ${r.product.name}', (n) => n + r.totalPieces,
            ifAbsent: () => r.totalPieces);
      }
      final list = values.entries.map((e) => (e.key, e.value)).toList()
        ..sort((a, b) => b.$2.compareTo(a.$2));
      return list.take(6).toList();
    }();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<(String, int)>>(
      future: _future,
      builder: (context, s) {
        if (s.hasError) {
          return const Padding(
              padding: EdgeInsets.all(16), child: Text('统计读取失败，重新进入工作台后重试。'));
        }
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final rows = s.data!;
        final max = rows.fold<int>(1, (n, r) => math.max(n, r.$2));
        return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                      widget.type == 'order-status'
                          ? '全库运单状态 · 按单数'
                          : '产品实物库存排名 · 件数含占用冻结',
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 12),
                  if (rows.isEmpty) const Text('暂无数据，录入业务后自动显示'),
                  for (final r in rows) ...[
                    Row(children: [
                      Expanded(
                          child: Text(r.$1,
                              maxLines: 1, overflow: TextOverflow.ellipsis)),
                      const SizedBox(width: 12),
                      Text(
                          '${r.$2} ${widget.type == 'order-status' ? '单' : '件'}')
                    ]),
                    const SizedBox(height: 6),
                    Semantics(
                        label: '${r.$1} ${r.$2}',
                        child: LinearProgressIndicator(
                            value: r.$2 / max,
                            minHeight: 6,
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .surfaceContainerLow)),
                    const SizedBox(height: 12)
                  ],
                  Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                          onPressed: widget.type == 'order-status'
                              ? widget.onOpenOrders
                              : widget.onOpenInventory,
                          icon: const Icon(Icons.arrow_forward, size: 18),
                          label: const Text('打开关联工作区'))),
                ]));
      });
}
