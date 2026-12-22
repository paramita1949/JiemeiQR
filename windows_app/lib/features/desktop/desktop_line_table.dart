import 'package:flutter/gestures.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'desktop_order_components.dart';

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

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final lines = detail.lines;
    const titles = ['产品码', '品名', '批号', '日期批号', '件数', '箱数', '扫码', '拣货', '操作'];
    final values = <Iterable<String>>[
      lines.map((l) => l.product.code),
      lines.map((l) => l.product.name),
      lines.map((l) => l.batch.actualBatch),
      lines.map((l) => l.batch.dateBatch),
      lines.map((l) => '${l.item.boxes * l.item.piecesPerBox}'),
      lines.map((l) => '${l.item.boxes}'),
      ['TS'],
      ['拣货'],
      ['操作']
    ];
    final widths = [
      for (var i = 0; i < titles.length; i++)
        desktopOrderColumnWidth(context, [titles[i], ...values[i]],
            minimum: i >= 4 ? 72 : 100, maximum: i == 1 ? 240 : double.infinity)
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
    Widget text(String value, {bool strong = false}) => Tooltip(
        message: value,
        child: Text(value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 16,
                fontWeight: strong ? FontWeight.w700 : FontWeight.normal)));
    return Semantics(
        container: true,
        label: '商品明细表格',
        child: LayoutBuilder(
            builder: (context, bounds) => _LineScrollView(
                key: const ValueKey('desktop-line-scroll-container'),
                child: SizedBox(
                    width: widths.fold<double>(0, (n, w) => n + w),
                    height: bounds.maxHeight,
                    child: Column(children: [
                      Container(
                          height: math.max(40,
                              MediaQuery.textScalerOf(context).scale(16) + 20),
                          color: colors.surfaceContainerLow,
                          child: Row(children: [
                            for (var i = 0; i < titles.length; i++)
                              cell(i, Text(titles[i]))
                          ])),
                      Expanded(
                          child: lines.isEmpty
                              ? const Center(child: Text('暂无产品，请添加商品明细后完成运单。'))
                              : ListView.builder(
                                  key: const ValueKey('desktop-detail-rows'),
                                  itemExtent: math.max(
                                      64,
                                      MediaQuery.textScalerOf(context)
                                              .scale(16) +
                                          32),
                                  itemCount: lines.length,
                                  itemBuilder: (context, i) {
                                    final l = lines[i];
                                    return Material(
                                        color: selectedBatch == l.batch.id
                                            ? colors.primaryContainer
                                            : i.isOdd
                                                ? colors.surfaceContainerLowest
                                                : colors.surface,
                                        child: InkWell(
                                            key: ValueKey(
                                                'desktop-order-line-${l.item.id}'),
                                            onTap: () => onSelect(l.batch.id),
                                            child: Container(
                                                decoration: BoxDecoration(
                                                    border: Border(
                                                        bottom: BorderSide(
                                                            color: colors
                                                                .outlineVariant))),
                                                child: Row(children: [
                                                  cell(
                                                      0,
                                                      text(l.product.code,
                                                          strong: true)),
                                                  cell(1, text(l.product.name)),
                                                  cell(
                                                      2,
                                                      Tooltip(
                                                          message: l.batch
                                                              .actualBatch,
                                                          child: BatchCodeText(
                                                              database:
                                                                  database,
                                                              productCode: l
                                                                  .product.code,
                                                              dateBatch: l.batch
                                                                  .dateBatch,
                                                              batch: l.batch
                                                                  .actualBatch,
                                                              style: const TextStyle(
                                                                  fontSize: 16,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w700)))),
                                                  cell(3,
                                                      text(l.batch.dateBatch)),
                                                  cell(
                                                      4,
                                                      text(
                                                          '${l.item.boxes * l.item.piecesPerBox}')),
                                                  cell(5,
                                                      text('${l.item.boxes}')),
                                                  // TS is the persisted requirement, never a completion indicator.
                                                  cell(
                                                      6,
                                                      l.batch.tsRequired
                                                          ? const Tooltip(
                                                              message: '需要扫码',
                                                              child: Text('TS'))
                                                          : const Text('—')),
                                                  cell(
                                                      7,
                                                      Checkbox(
                                                          semanticLabel:
                                                              '拣货 ${l.product.name} ${l.batch.actualBatch}',
                                                          value:
                                                              l.item.isPicked,
                                                          onChanged: busy ||
                                                                  detail.order
                                                                          .status ==
                                                                      OrderStatus
                                                                          .done
                                                              ? null
                                                              : (v) => onPicked(
                                                                  l,
                                                                  v ?? false))),
                                                  cell(
                                                      8,
                                                      IconButton(
                                                          tooltip: '编辑商品数量',
                                                          icon: const Icon(
                                                              Icons
                                                                  .edit_outlined,
                                                              size: 18),
                                                          onPressed: busy ||
                                                                  detail.order.status ==
                                                                          OrderStatus
                                                                              .done &&
                                                                      !l.item
                                                                          .isException
                                                              ? null
                                                              : () =>
                                                                  onEdit(l))),
                                                ]))));
                                  }))
                    ])))));
  }
}

class _LineScrollView extends StatefulWidget {
  const _LineScrollView({super.key, required this.child});
  final Widget child;
  @override
  State<_LineScrollView> createState() => _LineScrollViewState();
}

class _LineScrollViewState extends State<_LineScrollView> {
  final controller = ScrollController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
          scrollbars: false,
          dragDevices: {
            PointerDeviceKind.mouse,
            PointerDeviceKind.touch,
            PointerDeviceKind.trackpad
          }),
      child: Scrollbar(
          controller: controller,
          thumbVisibility: true,
          trackVisibility: true,
          scrollbarOrientation: ScrollbarOrientation.bottom,
          child: SingleChildScrollView(
              key: const ValueKey('desktop-line-horizontal'),
              controller: controller,
              scrollDirection: Axis.horizontal,
              child: widget.child)));
}
