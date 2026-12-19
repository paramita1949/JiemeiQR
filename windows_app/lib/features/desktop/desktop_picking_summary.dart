import 'package:flutter/material.dart';
import 'desktop_data.dart';
import 'desktop_select.dart';
import 'desktop_order_components.dart';

Set<int> desktopLocationFloors(String? location) {
  const digits = {
    '一': 1,
    '二': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9
  };
  final text = location ?? '', result = <int>{};
  for (final m in RegExp(r'(\d+)\s*[楼层]').allMatches(text)) {
    result.add(int.parse(m[1]!));
  }
  for (final m in RegExp(r'([一二三四五六七八九十]+)\s*[楼层]').allMatches(text)) {
    final raw = m[1]!;
    int? n;
    if (raw == '十') {
      n = 10;
    } else if (!raw.contains('十')) {
      n = digits[raw];
    } else {
      final parts = raw.split('十');
      n = (parts.first.isEmpty ? 1 : digits[parts.first] ?? 0) * 10 +
          (parts.last.isEmpty ? 0 : digits[parts.last] ?? 0);
    }
    if (n != null && n > 0) result.add(n);
  }
  return result;
}

class DesktopPickingSummary extends StatefulWidget {
  const DesktopPickingSummary(
      {super.key,
      required this.picked,
      required this.rows,
      required this.onOpenOrders,
      this.loading = false,
      this.failed = false,
      this.merchantOptions = const [],
      this.selectedMerchants = const {},
      this.onMerchantsChanged});
  final bool picked, loading, failed;
  final List<DesktopPickingRow> rows;
  final ValueChanged<DesktopPickingRow> onOpenOrders;
  final List<String> merchantOptions;
  final Set<String> selectedMerchants;
  final ValueChanged<Set<String>>? onMerchantsChanged;
  @override
  State<DesktopPickingSummary> createState() => _DesktopPickingSummaryState();
}

class _DesktopPickingSummaryState extends State<DesktopPickingSummary> {
  int? _floor;
  final _scroll = ScrollController();
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(DesktopPickingSummary old) {
    super.didUpdateWidget(old);
    if (_floor != null &&
        !widget.rows
            .any((r) => desktopLocationFloors(r.location).contains(_floor))) {
      _floor = null;
    }
  }

  Widget cell(Widget child, int flex, {bool number = false}) => Expanded(
      flex: flex,
      child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Align(
              alignment: number ? Alignment.centerRight : Alignment.centerLeft,
              child: child)));
  Widget _compactRows(List<DesktopPickingRow> rows) => ListView.separated(
      controller: _scroll,
      itemCount: rows.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final r = rows[i];
        return InkWell(
            key: ValueKey('desktop-summary-row-${r.key}'),
            onTap: () => widget.onOpenOrders(r),
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                            child: Text(r.productCode,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 22,
                                    fontFamily: 'Consolas',
                                    fontWeight: FontWeight.w700))),
                        Text('${r.orderIds.length} 单',
                            style: const TextStyle(fontSize: 14))
                      ]),
                      Text(r.productName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14)),
                      const SizedBox(height: 8),
                      DesktopBatchIdentity(
                          batch: r.actualBatch,
                          date: r.dateBatch,
                          variants: r.batchCodeVariants),
                      const SizedBox(height: 10),
                      Wrap(spacing: 24, runSpacing: 8, children: [
                        Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('本次拣货',
                                  style: TextStyle(fontSize: 14)),
                              DesktopBoxQuantity(
                                  boxes: r.boxes,
                                  boxesPerBoard: r.boxesPerBoard,
                                  pieces: r.pieces),
                            ]),
                        DesktopStockRemainder(
                            actual: r.actualInventoryBoxes,
                            reserved: r.availableAfterReserveBoxes,
                            boxesPerBoard: r.boxesPerBoard),
                      ]),
                      const SizedBox(height: 8),
                      Text('库位 ${r.location ?? '未填写'}',
                          style: const TextStyle(fontSize: 15)),
                    ])));
      });

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final rows = widget.picked || _floor == null
        ? widget.rows
        : widget.rows
            .where((r) => desktopLocationFloors(r.location).contains(_floor))
            .toList();
    final floors = widget.rows
        .expand((r) => desktopLocationFloors(r.location))
        .toSet()
        .toList()
      ..sort();
    final boxes = rows.fold<int>(0, (n, r) => n + r.boxes),
        pieces = rows.fold<int>(0, (n, r) => n + r.pieces),
        orders = rows.expand((r) => r.orderIds).toSet().length;
    return Column(
        key: ValueKey(
            widget.picked ? 'desktop-picked-board' : 'desktop-unpicked-board'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Wrap(
                  spacing: 20,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('$boxes 箱',
                        key: const ValueKey('desktop-picking-total-boxes'),
                        style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                            color: c.primary)),
                    Text('$pieces 件',
                        key: const ValueKey('desktop-picking-total-pieces'),
                        style:
                            TextStyle(fontSize: 16, color: c.onSurfaceVariant)),
                    Text('$orders 个订单',
                        key: const ValueKey('desktop-picking-order-count'),
                        style:
                            TextStyle(fontSize: 15, color: c.onSurfaceVariant)),
                    if (!widget.picked && floors.length > 1)
                      SizedBox(
                          width: 112,
                          child: DesktopSelect<int>(
                              value: _floor ?? -1,
                              label: '库位楼层',
                              options: {
                                -1: '全部楼层',
                                for (final f in floors) f: '$f楼'
                              },
                              onChanged: (v) =>
                                  setState(() => _floor = v == -1 ? null : v))),
                    if (!widget.picked &&
                        widget.merchantOptions.length > 1 &&
                        widget.onMerchantsChanged != null)
                      DesktopMerchantMenu(
                          options: widget.merchantOptions,
                          selected: widget.selectedMerchants,
                          onChanged: widget.onMerchantsChanged!)
                  ])),
          Expanded(
              child: widget.loading
                  ? const Center(child: CircularProgressIndicator())
                  : widget.failed
                      ? const Center(child: Text('汇总读取失败，请刷新重试'))
                      : rows.isEmpty
                          ? Center(
                              child: Text(widget.picked
                                  ? '当前范围内没有已拣商品'
                                  : '当前范围内没有待拣商品'))
                          : LayoutBuilder(
                              builder: (context, bounds) => bounds.maxWidth <
                                      900
                                  ? _compactRows(rows)
                                  : SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: SizedBox(
                                          width: bounds.maxWidth < 650
                                              ? 650
                                              : bounds.maxWidth,
                                          height: bounds.maxHeight,
                                          child: Column(children: [
                                            Container(
                                                height: 40,
                                                color: c.surfaceContainerLow,
                                                child: Row(children: [
                                                  cell(const Text('成品码 / 品名'),
                                                      4),
                                                  cell(const Text('批号 / 日期批号'),
                                                      4),
                                                  cell(const Text('拣货板数 / 箱数'),
                                                      3,
                                                      number: true),
                                                  cell(const Text('库存余量'), 3),
                                                  cell(const Text('来源'), 2,
                                                      number: true)
                                                ])),
                                            Expanded(
                                                child: ListView.separated(
                                                    controller: _scroll,
                                                    itemCount: rows.length,
                                                    separatorBuilder: (_, __) =>
                                                        Divider(
                                                            height: 1,
                                                            color: c
                                                                .outlineVariant),
                                                    itemBuilder: (context, i) {
                                                      final r = rows[i];
                                                      return Material(
                                                          color: Colors
                                                              .transparent,
                                                          child: InkWell(
                                                              key: ValueKey(
                                                                  'desktop-summary-row-${r.key}'),
                                                              onTap: () => widget
                                                                  .onOpenOrders(
                                                                      r),
                                                              child: SizedBox(
                                                                  height: 112,
                                                                  child: Row(
                                                                      children: [
                                                                        cell(
                                                                            Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                                                                              Text(r.productCode, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 20, fontFamily: 'Consolas', fontWeight: FontWeight.w700)),
                                                                              const SizedBox(height: 4),
                                                                              Text(r.productName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: c.onSurfaceVariant))
                                                                            ]),
                                                                            4),
                                                                        cell(
                                                                            DesktopBatchIdentity(
                                                                                batch: r.actualBatch,
                                                                                date: r.dateBatch,
                                                                                variants: r.batchCodeVariants),
                                                                            4),
                                                                        cell(
                                                                            DesktopBoxQuantity(
                                                                                boxes: r.boxes,
                                                                                boxesPerBoard: r.boxesPerBoard,
                                                                                pieces: r.pieces),
                                                                            3,
                                                                            number: true),
                                                                        cell(
                                                                            Tooltip(
                                                                                message: '库位 ${r.location ?? '未填写'}',
                                                                                child: DesktopStockRemainder(actual: r.actualInventoryBoxes, reserved: r.availableAfterReserveBoxes, boxesPerBoard: r.boxesPerBoard)),
                                                                            3),
                                                                        cell(
                                                                            Row(mainAxisSize: MainAxisSize.min, children: [
                                                                              Text('${r.orderIds.length} 单', style: TextStyle(color: c.primary, fontSize: 15)),
                                                                              const Icon(Icons.chevron_right, size: 18)
                                                                            ]),
                                                                            2,
                                                                            number: true)
                                                                      ]))));
                                                    }))
                                          ]))))),
          Padding(
              padding: const EdgeInsets.all(12),
              child: Text('${rows.length} 个产品批次 · 按运单日期汇总',
                  style: TextStyle(fontSize: 13, color: c.onSurfaceVariant)))
        ]);
  }
}
