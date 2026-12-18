import 'package:flutter/material.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/stock_dao.dart';

/// High-density desktop ledger: fixed toolbar/header/summary, one row viewport.
class DesktopInventory extends StatefulWidget {
  const DesktopInventory({super.key, required this.database});
  final AppDatabase database;
  @override
  State<DesktopInventory> createState() => _DesktopInventoryState();
}

class _DesktopInventoryState extends State<DesktopInventory> {
  late Future<List<InventoryDetailRow>> _rows;
  final _search = TextEditingController();
  String _query = '';
  @override
  void initState() {
    super.initState();
    _rows = StockDao(widget.database).inventoryDetailRows();
  }

  @override
  void didUpdateWidget(DesktopInventory old) {
    super.didUpdateWidget(old);
    if (old.database != widget.database) {
      _rows = StockDao(widget.database).inventoryDetailRows();
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Widget cell(Widget child, int flex, {bool number = false}) => Expanded(
      flex: flex,
      child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Align(
              alignment: number ? Alignment.centerRight : Alignment.centerLeft,
              child: child)));
  void _details(InventoryDetailRow r) => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
              title: Text('${r.product.name} / ${r.batch.actualBatch}'),
              content: SizedBox(
                  width: 420,
                  child: Text(
                      '总数 ${r.totalPieces}\n实物 ${r.currentBoxes} 箱 / 占用 ${r.reservedBoxes} 箱 / 冻结 ${r.frozenBoxes} 箱\n库位：${r.batch.location ?? '未填写'}\n基础资料备注：${r.batch.remark ?? '无'}')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('关闭'))
              ]));
  @override
  Widget build(BuildContext context) => FutureBuilder<List<InventoryDetailRow>>(
      future: _rows,
      builder: (context, s) {
        final colors = Theme.of(context).colorScheme,
            all = s.data ?? <InventoryDetailRow>[];
        final rows = all
            .where((r) => [
                  r.product.code,
                  r.product.name,
                  r.batch.actualBatch,
                  r.batch.dateBatch,
                  r.batch.location ?? '',
                  r.batch.remark ?? ''
                ].join(' ').contains(_query))
            .toList();
        return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    const Icon(Icons.inventory_2_outlined),
                    const SizedBox(width: 12),
                    const Expanded(
                        child: Text('库存台账',
                            style: TextStyle(
                                fontSize: 20, fontWeight: FontWeight.w600))),
                    SizedBox(
                        width: 280,
                        child: TextField(
                            controller: _search,
                            onChanged: (v) => setState(() => _query = v.trim()),
                            decoration: const InputDecoration(
                                labelText: '产品、批号、库位',
                                prefixIcon: Icon(Icons.search)))),
                    IconButton(
                        tooltip: '刷新库存',
                        onPressed: () => setState(() {
                              _rows = StockDao(widget.database)
                                  .inventoryDetailRows();
                            }),
                        icon: const Icon(Icons.refresh))
                  ]),
                  const SizedBox(height: 12),
                  Container(
                      padding: const EdgeInsets.all(12),
                      color: colors.surfaceContainerLow,
                      child: Row(children: [
                        Text(
                            '总库存 ${all.fold<int>(0, (n, r) => n + r.totalPieces)} 件',
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w600)),
                        const Spacer(),
                        Text('${rows.length} 个批号 · 总数包含占用和冻结',
                            style: const TextStyle(fontSize: 12))
                      ])),
                  const SizedBox(height: 12),
                  Container(
                      height: 40,
                      color: colors.surfaceContainerLow,
                      child: Row(children: [
                        cell(const Text('商品 / 批号'), 5),
                        cell(const Text('总数'), 2, number: true),
                        cell(const Text('实物箱'), 2, number: true),
                        cell(const Text('占用 / 冻结'), 3, number: true),
                        cell(const Text('可用箱'), 2, number: true),
                        cell(const Text('库位 / 备注'), 4)
                      ])),
                  Expanded(
                      child: s.hasError
                          ? Center(
                              child: TextButton(
                                  onPressed: () => setState(() => _rows =
                                      StockDao(widget.database)
                                          .inventoryDetailRows()),
                                  child: const Text('库存读取失败，重试')))
                          : !s.hasData
                              ? const Center(child: CircularProgressIndicator())
                              : rows.isEmpty
                                  ? const Center(child: Text('没有匹配的库存'))
                                  : ListView.builder(
                                      key: const ValueKey(
                                          'desktop-inventory-rows'),
                                      itemExtent: 64,
                                      itemCount: rows.length,
                                      itemBuilder: (context, i) {
                                        final r = rows[i];
                                        return Material(
                                            color: colors.surface,
                                            child: InkWell(
                                                onTap: () => _details(r),
                                                child: Container(
                                                    decoration: BoxDecoration(
                                                        border: Border(
                                                            bottom: BorderSide(
                                                                color: colors
                                                                    .outlineVariant))),
                                                    child: Row(children: [
                                                      cell(
                                                          Tooltip(
                                                              message:
                                                                  '${r.product.name} / ${r.batch.actualBatch}',
                                                              child: Column(
                                                                  mainAxisAlignment:
                                                                      MainAxisAlignment
                                                                          .center,
                                                                  crossAxisAlignment:
                                                                      CrossAxisAlignment
                                                                          .start,
                                                                  children: [
                                                                    Text(
                                                                        r.product
                                                                            .name,
                                                                        maxLines:
                                                                            1,
                                                                        overflow:
                                                                            TextOverflow.ellipsis),
                                                                    Text(
                                                                        '${r.batch.actualBatch} / ${r.batch.dateBatch}',
                                                                        maxLines:
                                                                            1,
                                                                        overflow:
                                                                            TextOverflow
                                                                                .ellipsis,
                                                                        style: const TextStyle(
                                                                            fontSize:
                                                                                12))
                                                                  ])),
                                                          5),
                                                      cell(
                                                          Text(
                                                              r.totalPieces
                                                                  .toString(),
                                                              style: TextStyle(
                                                                  color: colors
                                                                      .primary,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w600)),
                                                          2,
                                                          number: true),
                                                      cell(
                                                          Text(r.currentBoxes
                                                              .toString()),
                                                          2,
                                                          number: true),
                                                      cell(
                                                          Text(
                                                              '${r.reservedBoxes} / ${r.frozenBoxes}'),
                                                          3,
                                                          number: true),
                                                      cell(
                                                          Text(r.availableBoxes
                                                              .toString()),
                                                          2,
                                                          number: true),
                                                      cell(
                                                          Tooltip(
                                                              message: r.batch
                                                                      .remark ??
                                                                  '无备注',
                                                              child: Column(
                                                                  mainAxisAlignment:
                                                                      MainAxisAlignment
                                                                          .center,
                                                                  crossAxisAlignment:
                                                                      CrossAxisAlignment
                                                                          .start,
                                                                  children: [
                                                                    Text(
                                                                        r.batch.location ??
                                                                            '未填写',
                                                                        maxLines:
                                                                            1,
                                                                        overflow:
                                                                            TextOverflow.ellipsis),
                                                                    Text(
                                                                        r.batch.remark ??
                                                                            '无备注',
                                                                        maxLines:
                                                                            1,
                                                                        overflow:
                                                                            TextOverflow
                                                                                .ellipsis,
                                                                        style: const TextStyle(
                                                                            fontSize:
                                                                                12))
                                                                  ])),
                                                          4),
                                                    ]))));
                                      })),
                  const SizedBox(height: 8),
                  const Text('点击行查看完整资料；备注在基础资料中编辑。',
                      style: TextStyle(fontSize: 12)),
                ]));
      });
}
