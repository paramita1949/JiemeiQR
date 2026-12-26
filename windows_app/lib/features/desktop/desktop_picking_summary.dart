import 'package:flutter/material.dart';
import 'dart:math' as math;
import 'package:qrscan_windows/shared/utils/board_calculator.dart';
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

  Widget _table(BuildContext context, List<DesktopPickingRow> rows) =>
      LayoutBuilder(builder: (context, bounds) {
        final c = Theme.of(context).colorScheme;
        const titles = [
          '产品码',
          '品名',
          '批号',
          '日期批号',
          '拣货板数',
          '拣货箱数',
          '库存余量',
          '来源'
        ];
        final values = <Iterable<String>>[
          rows.map((r) => r.productCode),
          rows.map((r) => r.productName),
          rows.map((r) => r.actualBatch),
          rows.map((r) => r.dateBatch),
          rows.map((r) =>
              r.boxesPerBoard > 0 ? '${r.boxes ~/ r.boxesPerBoard} 板' : '—'),
          rows.map((r) => r.boxesPerLayer == null
              ? '${r.boxes} 箱'
              : BoardCalculator.formatQuantity(
                  boxes: r.boxes,
                  boxesPerBoard: r.boxesPerBoard,
                  boxesPerLayer: r.boxesPerLayer)),
          rows.expand((r) => [
                '实际余量 ${r.boxesPerBoard > 0 && r.actualInventoryBoxes >= 0 ? BoardCalculator.format(boxes: r.actualInventoryBoxes, boxesPerBoard: r.boxesPerBoard, boxesPerLayer: r.boxesPerLayer) : '${r.actualInventoryBoxes}箱'}',
                '扣预占后 ${r.boxesPerBoard > 0 && r.availableAfterReserveBoxes >= 0 ? BoardCalculator.format(boxes: r.availableAfterReserveBoxes, boxesPerBoard: r.boxesPerBoard, boxesPerLayer: r.boxesPerLayer) : '${r.availableAfterReserveBoxes}箱'}',
                if (r.availableAfterReserveBoxes < 0) '库存不足'
              ]),
          rows.map((r) => '${r.orderIds.length} 单'),
        ];
        final widths = [
          for (var i = 0; i < titles.length; i++)
            desktopOrderColumnWidth(context, [titles[i], ...values[i]],
                minimum: 100,
                fontSize: i == 6 ? 18 : 16,
                maximum: i == 1 ? 240 : double.infinity)
        ];
        Widget cell(int i, Widget child) => SizedBox(
            width: widths[i],
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Align(
                    alignment: i == 4 || i == 5
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: child)));
        Widget text(String value) => Tooltip(
            message: value,
            child: Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16)));
        return SingleChildScrollView(
            key: const ValueKey('desktop-summary-horizontal'),
            scrollDirection: Axis.horizontal,
            child: SizedBox(
                width: widths.fold<double>(0, (n, w) => n + w),
                height: bounds.maxHeight,
                child: Column(children: [
                  Container(
                      height: math.max(
                          40, MediaQuery.textScalerOf(context).scale(16) + 20),
                      color: c.surfaceContainerLow,
                      child: Row(children: [
                        for (var i = 0; i < titles.length; i++)
                          cell(i, Text(titles[i]))
                      ])),
                  Expanded(
                      child: ListView.separated(
                          controller: _scroll,
                          itemCount: rows.length,
                          separatorBuilder: (_, __) =>
                              Divider(height: 1, color: c.outlineVariant),
                          itemBuilder: (context, i) {
                            final r = rows[i];
                            return Material(
                                color: i.isOdd
                                    ? c.surfaceContainerLowest
                                    : c.surface,
                                child: InkWell(
                                    key: ValueKey(
                                        'desktop-summary-row-${r.key}'),
                                    onTap: () => widget.onOpenOrders(r),
                                    child: SizedBox(
                                        height: math.max(
                                            88,
                                            MediaQuery.textScalerOf(context)
                                                        .scale(18) *
                                                    4 +
                                                20),
                                        child: Row(children: [
                                          cell(0, text(r.productCode)),
                                          cell(1, text(r.productName)),
                                          cell(
                                              2,
                                              Tooltip(
                                                  message: r.actualBatch,
                                                  child: DesktopBatchIdentity(
                                                      batch: r.actualBatch,
                                                      date: r.dateBatch,
                                                      variants:
                                                          r.batchCodeVariants,
                                                      showDate: false))),
                                          cell(3, text(r.dateBatch)),
                                          cell(
                                              4,
                                              Tooltip(
                                                  message: r.boxesPerBoard > 0
                                                      ? BoardCalculator.format(
                                                          boxes: r.boxes,
                                                          boxesPerBoard:
                                                              r.boxesPerBoard,
                                                          boxesPerLayer:
                                                              r.boxesPerLayer)
                                                      : '板数换算未设置',
                                                  child: Text(r.boxesPerBoard >
                                                          0
                                                      ? '${r.boxes ~/ r.boxesPerBoard} 板'
                                                      : '—'))),
                                          cell(
                                              5,
                                              text(r.boxesPerLayer == null
                                                  ? '${r.boxes} 箱'
                                                  : BoardCalculator
                                                      .formatQuantity(
                                                          boxes: r.boxes,
                                                          boxesPerBoard:
                                                              r.boxesPerBoard,
                                                          boxesPerLayer: r
                                                              .boxesPerLayer))),
                                          cell(
                                              6,
                                              Tooltip(
                                                  message:
                                                      '库位 ${r.location ?? '未填写'}',
                                                  child: DesktopStockRemainder(
                                                      actual: r
                                                          .actualInventoryBoxes,
                                                      reserved: r
                                                          .availableAfterReserveBoxes,
                                                      boxesPerBoard:
                                                          r.boxesPerBoard,
                                                      boxesPerLayer:
                                                          r.boxesPerLayer))),
                                          cell(
                                              7,
                                              TextButton(
                                                  onPressed: () =>
                                                      widget.onOpenOrders(r),
                                                  child: Text(
                                                      '${r.orderIds.length} 单'))),
                                        ]))));
                          }))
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
                          : _table(context, rows)),
          Padding(
              padding: const EdgeInsets.all(12),
              child: Text('${rows.length} 个产品批次 · 按运单日期汇总',
                  style: TextStyle(fontSize: 13, color: c.onSurfaceVariant)))
        ]);
  }
}
