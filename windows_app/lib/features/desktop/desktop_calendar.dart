import 'package:qrscan_windows/shared/widgets/desktop_notice.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'desktop_dates.dart';
import 'desktop_workspaces.dart';
import 'desktop_order_detail.dart';
import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'dart:math' as math;

class DesktopOutboundRow {
  DesktopOutboundRow(
      this.orderId,
      this.batchId,
      this.date,
      this.waybill,
      this.merchant,
      this.product,
      this.productCode,
      this.actualBatch,
      this.dateBatch,
      this.boxes);
  final int? orderId;
  final int batchId, boxes;
  final DateTime date;
  final String waybill, merchant, product, productCode, actualBatch, dateBatch;
}

Future<List<DesktopOutboundRow>> desktopOutboundRows(
    AppDatabase db, DateTimeRange? range,
    {String search = ''}) async {
  final where = ['m.type = ?'];
  final vars = <Variable>[Variable.withInt(StockMovementType.orderOut.index)];
  if (range != null) {
    where.add('m.movement_date >= ? AND m.movement_date < ?');
    vars.addAll([
      Variable.withDateTime(desktopDay(range.start)),
      Variable.withDateTime(
          DateTime(range.end.year, range.end.month, range.end.day + 1))
    ]);
  }
  if (search.trim().isNotEmpty) {
    where.add(
        "(instr(COALESCE(o.waybill_no,''),?)>0 OR instr(COALESCE(o.merchant_name,''),?)>0 OR instr(p.name,?)>0 OR instr(p.code,?)>0 OR instr(b.actual_batch,?)>0 OR instr(b.date_batch,?)>0)");
    vars.addAll(List.generate(6, (_) => Variable.withString(search.trim())));
  }
  final rows = await db
      .customSelect(
          '''SELECT m.order_id,m.batch_id,m.movement_date,o.waybill_no,o.merchant_name,
    p.name,p.code,b.actual_batch,b.date_batch,SUM(m.boxes) AS boxes FROM stock_movements m
    JOIN batches b ON b.id=m.batch_id JOIN products p ON p.id=b.product_id LEFT JOIN orders o ON o.id=m.order_id
    WHERE ${where.join(' AND ')} GROUP BY m.order_id,m.batch_id,m.movement_date
    ORDER BY m.movement_date DESC,m.order_id DESC''',
          variables: vars,
          readsFrom: {db.stockMovements, db.orders, db.batches, db.products})
      .get();
  final grouped = <String, DesktopOutboundRow>{};
  for (final r in rows) {
    final orderId = r.readNullable<int>('order_id'),
        batchId = r.read<int>('batch_id'),
        date = r.read<DateTime>('movement_date');
    final key = '${orderId ?? 0}-$batchId-${desktopDate(date)}';
    final previous = grouped[key];
    grouped[key] = DesktopOutboundRow(
        orderId,
        batchId,
        date,
        r.readNullable<String>('waybill_no') ?? '运单已删除',
        r.readNullable<String>('merchant_name') ?? '',
        r.read<String>('name'),
        r.read<String>('code'),
        r.read<String>('actual_batch'),
        r.read<String>('date_batch'),
        r.read<int>('boxes') + (previous?.boxes ?? 0));
  }
  return grouped.values.toList();
}

class _DesktopOutboundTable extends StatefulWidget {
  const _DesktopOutboundTable(
      {required this.database,
      required this.rows,
      required this.selected,
      required this.onSelect,
      required this.onOpenBatch,
      required this.onOpenOrder});
  final AppDatabase database;
  final List<DesktopOutboundRow> rows;
  final int? selected;
  final ValueChanged<int> onSelect, onOpenBatch;
  final ValueChanged<int>? onOpenOrder;
  @override
  State<_DesktopOutboundTable> createState() => _DesktopOutboundTableState();
}

class _DesktopOutboundTableState extends State<_DesktopOutboundTable> {
  final _horizontal = ScrollController();
  static const _fields = [
    'date',
    'waybill',
    'merchant',
    'code',
    'name',
    'batch',
    'dateBatch',
    'boxes',
    'actions'
  ];
  static const _labels = [
    '出库日期',
    '运单号',
    '商家',
    '产品码',
    '品名',
    '批号',
    '日期批号',
    '箱数',
    '操作'
  ];
  @override
  void dispose() {
    _horizontal.dispose();
    super.dispose();
  }

  List<String> _values(DesktopOutboundRow r) => [
        desktopDate(r.date),
        r.waybill,
        r.merchant,
        r.productCode,
        r.product,
        r.actualBatch,
        r.dateBatch,
        '${r.boxes}',
        ''
      ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium!;
    final heading = style.copyWith(fontWeight: FontWeight.w600);
    final codeStyle = style.copyWith(
        fontFamily: 'Consolas', fontSize: 16, fontWeight: FontWeight.w600);
    final scaler = MediaQuery.textScalerOf(context);
    Size measure(String value, TextStyle textStyle) {
      final painter = TextPainter(
          text: TextSpan(text: value, style: textStyle),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 1)
        ..layout();
      final size = painter.size;
      painter.dispose();
      return size;
    }

    final values = widget.rows.map(_values).toList();
    final widths = <double>[];
    const minimums = [
      104.0,
      120.0,
      140.0,
      100.0,
      160.0,
      112.0,
      104.0,
      64.0,
      116.0
    ];
    for (var column = 0; column < _fields.length; column++) {
      var width = math.max(
          minimums[column], measure(_labels[column], heading).width + 20);
      for (final row in values) {
        final textStyle = column == 3 || column == 5 || column == 6
            ? codeStyle.copyWith(fontWeight: FontWeight.w700)
            : style;
        var content =
            measure(row[column].isEmpty ? '—' : row[column], textStyle).width +
                20;
        if (column == 2 || column == 4) {
          content = math.min(content, 220 * scaler.scale(1));
        }
        width = math.max(width, content);
      }
      widths.add(width.ceilToDouble());
    }
    final tableWidth = widths.fold<double>(0, (sum, width) => sum + width);
    final rowHeight = math.max(
        48.0,
        math.max(measure('国Ag', style).height,
                measure('国Ag', codeStyle).height) +
            16);
    final days = <String, List<(DesktopOutboundRow, int)>>{};
    for (var i = 0; i < widget.rows.length; i++) {
      final row = widget.rows[i];
      (days[desktopDate(row.date)] ??= []).add((row, i));
    }
    final items = <(String?, DesktopOutboundRow?, int, int)>[];
    for (final day in days.entries) {
      items.add((
        day.key,
        null,
        -1,
        day.value.fold<int>(0, (sum, row) => sum + row.$1.boxes)
      ));
      for (final row in day.value) {
        items.add((null, row.$1, row.$2, 0));
      }
    }
    Widget cell(int column, Widget child, {int? index}) => SizedBox(
        key: ValueKey(index == null
            ? 'calendar-header-${_fields[column]}'
            : 'calendar-cell-${_fields[column]}-$index'),
        width: widths[column],
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10), child: child));
    Widget textCell(int column, String value) => Tooltip(
        message: value.isEmpty ? '—' : value,
        child: Text(value.isEmpty ? '—' : value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: column == 7 ? TextAlign.right : TextAlign.left,
            style: column == 3 || column == 6 ? codeStyle : style));
    return LayoutBuilder(
        builder: (context, constraints) => Scrollbar(
            controller: _horizontal,
            thumbVisibility: true,
            notificationPredicate: (notification) =>
                notification.metrics.axis == Axis.horizontal,
            child: SingleChildScrollView(
                key: const PageStorageKey('calendar-horizontal-scroll'),
                controller: _horizontal,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                    key: const ValueKey('calendar-table'),
                    width: math.max(tableWidth, constraints.maxWidth),
                    height: constraints.maxHeight,
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                              color: theme.colorScheme.surfaceContainerLow,
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Row(children: [
                                for (var i = 0; i < _fields.length; i++)
                                  cell(
                                      i,
                                      Text(_labels[i],
                                          maxLines: 1,
                                          style: heading,
                                          textAlign: i == 7
                                              ? TextAlign.right
                                              : TextAlign.left))
                              ])),
                          Expanded(
                              child: widget.rows.isEmpty
                                  ? const Center(
                                      child: Text('此时间范围没有出库，调整时间或搜索历史'))
                                  : ListView.builder(
                                      key: const PageStorageKey(
                                          'desktop-outbound-rows'),
                                      itemCount: items.length,
                                      itemBuilder: (context, index) {
                                        final (day, row, originalIndex, boxes) =
                                            items[index];
                                        if (day != null) {
                                          return Container(
                                              key:
                                                  ValueKey('calendar-day-$day'),
                                              color: theme.colorScheme
                                                  .surfaceContainerLow,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 10,
                                                      vertical: 8),
                                              child: Text('$day · 出库 $boxes 箱',
                                                  style: heading));
                                        }
                                        final r = row!;
                                        final rowValues = _values(r);
                                        return Material(
                                            color: widget.selected != null &&
                                                    widget.selected == r.orderId
                                                ? theme.colorScheme
                                                    .primaryContainer
                                                : originalIndex.isEven
                                                    ? theme.colorScheme.surface
                                                    : theme.colorScheme
                                                        .surfaceContainerLowest,
                                            child: InkWell(
                                                key: ValueKey(
                                                    'desktop-outbound-${r.orderId}-$originalIndex'),
                                                onTap: r.orderId == null
                                                    ? null
                                                    : () => widget
                                                        .onSelect(r.orderId!),
                                                child: Container(
                                                    height: rowHeight,
                                                    decoration: BoxDecoration(
                                                        border: Border(
                                                            bottom: BorderSide(
                                                                color: theme
                                                                    .colorScheme
                                                                    .outlineVariant,
                                                                width: .5))),
                                                    child: Row(children: [
                                                      for (var i = 0;
                                                          i < _fields.length;
                                                          i++)
                                                        cell(
                                                            i,
                                                            i == 8
                                                                ? Row(
                                                                    children: [
                                                                        IconButton(
                                                                            tooltip:
                                                                                '关联批号库存',
                                                                            onPressed: () =>
                                                                                widget.onOpenBatch(r.batchId),
                                                                            icon: const Icon(Icons.inventory_2_outlined, size: 18)),
                                                                        if (widget.onOpenOrder !=
                                                                                null &&
                                                                            r.orderId !=
                                                                                null)
                                                                          IconButton(
                                                                              tooltip: '进入订单工作区',
                                                                              onPressed: () => widget.onOpenOrder!(r.orderId!),
                                                                              icon: const Icon(Icons.open_in_full, size: 18))
                                                                      ])
                                                                : i == 5 &&
                                                                        r.actualBatch
                                                                            .isNotEmpty
                                                                    ? BatchCodeText(
                                                                        database:
                                                                            widget
                                                                                .database,
                                                                        productCode: r
                                                                            .productCode,
                                                                        dateBatch: r
                                                                            .dateBatch,
                                                                        batch: r
                                                                            .actualBatch,
                                                                        style:
                                                                            codeStyle)
                                                                    : textCell(
                                                                        i,
                                                                        rowValues[
                                                                            i]),
                                                            index:
                                                                originalIndex)
                                                    ]))));
                                      }))
                        ])))));
  }
}

class DesktopOutboundCalendar extends StatefulWidget {
  const DesktopOutboundCalendar(
      {super.key,
      required this.database,
      required this.task,
      required this.onOpenOrder,
      required this.onOpenBatch});
  final AppDatabase database;
  final DesktopTaskContext task;
  final ValueChanged<int> onOpenOrder, onOpenBatch;
  @override
  State<DesktopOutboundCalendar> createState() =>
      _DesktopOutboundCalendarState();
}

class _DesktopOutboundCalendarState extends State<DesktopOutboundCalendar> {
  late Future<(List<DesktopOutboundRow>, int)> _future;
  final _search = TextEditingController();
  bool _history = false;
  DateTimeRange get _range =>
      widget.task.dateRange ??
      DateTimeRange(
          start: desktopDay(DateTime.now()), end: desktopDay(DateTime.now()));
  @override
  void initState() {
    super.initState();
    _history = widget.task.calendarHistory;
    _search.text = widget.task.calendarQuery;
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _load() {
    final range = _range;
    _future = () async {
      final rows = await desktopOutboundRows(
          widget.database, _history ? null : range,
          search: _search.text);
      if (!rows.any((r) => r.orderId == widget.task.calendarSelectedOrderId)) {
        widget.task.calendarSelectedOrderId = null;
      }
      final day = desktopDay(range.start);
      final pieces = await StockDao(widget.database).totalInventoryPiecesAt(
          DateTime(day.year, day.month, day.day, 23, 59, 59));
      return (rows, pieces);
    }();
  }

  void _change(DateTimeRange? r) {
    setState(() {
      widget.task.dateRange = r ??
          DateTimeRange(
              start: desktopDay(DateTime.now()),
              end: desktopDay(DateTime.now()));
      _load();
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 1100;
        return Padding(
            padding: const EdgeInsets.all(16),
            child:
                Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (wide) ...[
                SizedBox(
                    width: 320,
                    child: Card(
                        key: const ValueKey('desktop-calendar-time'),
                        margin: EdgeInsets.zero,
                        child: SingleChildScrollView(
                            child: DesktopDatePanel(
                                value: _range,
                                title: '出库时间 · 按流水日期',
                                allowAll: false,
                                onApply: _change)))),
                const SizedBox(width: 16)
              ],
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Wrap(
                                spacing: 12,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text('出库日历',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge),
                                  if (!wide)
                                    DesktopDateControl(
                                        key: const ValueKey(
                                            'desktop-calendar-time'),
                                        value: _range,
                                        label: '出库日期',
                                        onChanged: _change),
                                  SizedBox(
                                      width: 280,
                                      child: TextField(
                                          key: const ValueKey(
                                              'desktop-calendar-search'),
                                          controller: _search,
                                          decoration: const InputDecoration(
                                              labelText: '运单／商家／产品／批号',
                                              prefixIcon: Icon(Icons.search)),
                                          onChanged: (v) => setState(() {
                                                widget.task.calendarQuery = v;
                                                _load();
                                              }))),
                                  FilterChip(
                                      label: const Text('搜索全部历史'),
                                      selected: _history,
                                      onSelected: (v) => setState(() {
                                            _history = v;
                                            widget.task.calendarHistory = v;
                                            _load();
                                          })),
                                  IconButton(
                                      tooltip: '刷新出库',
                                      onPressed: () => setState(_load),
                                      icon: const Icon(Icons.refresh)),
                                ]))),
                    const SizedBox(height: 12),
                    Expanded(
                        child: FutureBuilder<(List<DesktopOutboundRow>, int)>(
                            future: _future,
                            builder: (context, s) {
                              if (s.hasError) {
                                return Center(
                                    child: TextButton(
                                        onPressed: () => setState(_load),
                                        child: const Text('出库读取失败，点击重试')));
                              }
                              if (!s.hasData) {
                                return const Center(
                                    child: CircularProgressIndicator());
                              }
                              final (rows, pieces) = s.data!;
                              final selected =
                                  widget.task.calendarSelectedOrderId;
                              final list = Card(
                                  margin: EdgeInsets.zero,
                                  child: Column(children: [
                                    Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Row(children: [
                                          Expanded(
                                              child: Text(
                                                  "${_history ? '全部历史' : desktopRangeText(_range)} · 出库 ${rows.fold<int>(0, (n, r) => n + r.boxes)} 箱")),
                                          IconButton(
                                              tooltip: '复制出库日报',
                                              onPressed: () async {
                                                final lines = [
                                                  '出库日期\t运单号\t商家\t产品码\t品名\t批号\t日期批号\t箱数',
                                                  ...rows.map((r) =>
                                                      '${desktopDate(r.date)}\t${r.waybill}\t${r.merchant}\t${r.productCode}\t${r.product}\t${r.actualBatch}\t${r.dateBatch}\t${r.boxes}')
                                                ];
                                                await Clipboard.setData(
                                                    ClipboardData(
                                                        text:
                                                            lines.join('\n')));
                                                if (context.mounted) {
                                                  DesktopNotice.of(context)
                                                      .showSnackBar(
                                                          const SnackBar(
                                                              content: Text(
                                                                  '出库日报已复制')));
                                                }
                                              },
                                              icon: const Icon(Icons.copy))
                                        ])),
                                    Expanded(
                                        child: _DesktopOutboundTable(
                                            database: widget.database,
                                            rows: rows,
                                            selected: selected,
                                            onSelect: (id) => setState(() =>
                                                widget.task
                                                        .calendarSelectedOrderId =
                                                    id),
                                            onOpenBatch: widget.onOpenBatch,
                                            onOpenOrder: wide
                                                ? null
                                                : widget.onOpenOrder)),
                                    Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Text(
                                            '实物快照 ${desktopDate(_range.start)} 日末：$pieces 件',
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall)),
                                  ]));
                              if (selected == null || !wide) return list;
                              final detail = Card(
                                  margin: EdgeInsets.zero,
                                  child: Column(children: [
                                    Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12),
                                        child: Row(children: [
                                          const Expanded(child: Text('关联运单')),
                                          IconButton(
                                              tooltip: '进入订单工作区',
                                              onPressed: () =>
                                                  widget.onOpenOrder(selected),
                                              icon: const Icon(
                                                  Icons.open_in_full)),
                                          IconButton(
                                              tooltip: '关闭关联详情',
                                              onPressed: () => setState(() => widget
                                                      .task
                                                      .calendarSelectedOrderId =
                                                  null),
                                              icon: const Icon(Icons.close))
                                        ])),
                                    Expanded(
                                        child: DesktopOrderDetail(
                                            database: widget.database,
                                            task: widget.task,
                                            orderId: selected,
                                            onOpenBatch: widget.onOpenBatch,
                                            onFinished: (_) =>
                                                setState(_load))),
                                  ]));
                              return LayoutBuilder(
                                  builder: (context, area) => area.maxWidth >=
                                          1000
                                      ? Row(children: [
                                          Expanded(child: list),
                                          const SizedBox(width: 12),
                                          SizedBox(width: 480, child: detail)
                                        ])
                                      : detail);
                            })),
                  ])),
            ]));
      });
}
