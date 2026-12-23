import 'dart:async';
import 'package:flutter/gestures.dart';
import 'dart:math' as math;
import 'package:drift/drift.dart' hide Column, Table;
import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'desktop_dates.dart';

class MonthlyQuantity {
  const MonthlyQuantity(this.boxes, this.pieces);
  static const zero = MonthlyQuantity(0, 0);
  final int boxes, pieces;
  MonthlyQuantity operator +(MonthlyQuantity other) =>
      MonthlyQuantity(boxes + other.boxes, pieces + other.pieces);
  String get text => '$boxes 箱 / $pieces 件';
  String get cell => '$boxes 箱\n$pieces 件';
}

class MonthlyOrderSource {
  const MonthlyOrderSource(
      this.orderId, this.date, this.waybill, this.merchant, this.quantity);
  final int? orderId;
  final DateTime date;
  final String waybill, merchant;
  final MonthlyQuantity quantity;
}

class MonthlyBatchRow {
  MonthlyBatchRow(
      this.batchId, this.code, this.name, this.batch, this.dateBatch);
  final int batchId;
  final String code, name, batch, dateBatch;
  final Map<int, MonthlyQuantity> days = {};
  final List<MonthlyOrderSource> sources = [];
  MonthlyQuantity get total =>
      days.values.fold(MonthlyQuantity.zero, (a, b) => a + b);
}

Stream<List<MonthlyBatchRow>> watchDesktopMonthlyReport(
    AppDatabase db, DateTime month) {
  return db
      .customSelect('''
    WITH item_specs AS (
      SELECT order_id, batch_id, MIN(pieces_per_box) AS pieces_per_box
      FROM order_items GROUP BY order_id, batch_id
    )
    SELECT m.batch_id, m.order_id, m.movement_date,
      p.code, p.name, b.actual_batch, b.date_batch,
      o.waybill_no, o.merchant_name,
      SUM(m.boxes) AS boxes,
      SUM(m.boxes * COALESCE(i.pieces_per_box, p.pieces_per_box)) AS pieces
    FROM stock_movements m
    JOIN batches b ON b.id = m.batch_id
    JOIN products p ON p.id = b.product_id
    LEFT JOIN orders o ON o.id = m.order_id
    LEFT JOIN item_specs i ON i.order_id = m.order_id AND i.batch_id = m.batch_id
    WHERE m.type = ? AND m.movement_date >= ? AND m.movement_date < ?
    GROUP BY m.batch_id, m.order_id, m.movement_date
    ORDER BY p.code, b.actual_batch, b.date_batch, m.batch_id, m.movement_date, m.order_id
  ''', variables: [
        Variable.withInt(StockMovementType.orderOut.index),
        Variable.withDateTime(DateTime(month.year, month.month)),
        Variable.withDateTime(DateTime(month.year, month.month + 1))
      ], readsFrom: {
        db.stockMovements,
        db.batches,
        db.products,
        db.orders,
        db.orderItems
      })
      .watch()
      .map((records) {
        final batches = <int, MonthlyBatchRow>{};
        final identities = <(String, String, String), MonthlyBatchRow>{};
        final sources = <(int, int, int?), MonthlyOrderSource>{};
        for (final record in records) {
          final id = record.read<int>('batch_id');
          final identity = (
            record.read<String>('code'),
            record.read<String>('actual_batch'),
            record.read<String>('date_batch')
          );
          final row = identities.putIfAbsent(
              identity,
              () => MonthlyBatchRow(
                  id,
                  record.read<String>('code'),
                  record.read<String>('name'),
                  record.read<String>('actual_batch'),
                  record.read<String>('date_batch')));
          batches[id] = row;
          final date = desktopDay(record.read<DateTime>('movement_date'));
          final orderId = record.readNullable<int>('order_id');
          final quantity = MonthlyQuantity(
              record.read<int>('boxes'), record.read<int>('pieces'));
          row.days[date.day] =
              (row.days[date.day] ?? MonthlyQuantity.zero) + quantity;
          final key = (row.batchId, date.day, orderId);
          sources[key] = MonthlyOrderSource(
              orderId,
              date,
              record.readNullable<String>('waybill_no') ?? '订单来源已缺失',
              record.readNullable<String>('merchant_name') ?? '未记录商家',
              (sources[key]?.quantity ?? MonthlyQuantity.zero) + quantity);
        }
        for (final entry in sources.entries) {
          batches[entry.key.$1]!.sources.add(entry.value);
        }
        for (final row in identities.values) {
          row.sources.sort((a, b) {
            final dateOrder = a.date.compareTo(b.date);
            return dateOrder != 0
                ? dateOrder
                : (a.orderId ?? 0).compareTo(b.orderId ?? 0);
          });
        }
        return identities.values.toList();
      });
}

/// Summary drags move the table; product strips keep their own local offsets.
class _MonthlyScrollGroup {
  final controllers = <ScrollController>{};
  double offset = 0;
  bool updating = false;
  void update(ScrollController source) {
    if (updating || !source.hasClients) return;
    final delta = source.offset - offset;
    offset = source.offset;
    updating = true;
    for (final controller in controllers) {
      if (controller != source && controller.hasClients) {
        controller.jumpTo((controller.offset + delta)
            .clamp(0, controller.position.maxScrollExtent));
      }
    }
    updating = false;
  }

  void reset() {
    offset = 0;
    updating = true;
    for (final controller in controllers) {
      if (controller.hasClients) controller.jumpTo(0);
    }
    updating = false;
  }
}

class _MonthlyDateStrip extends StatefulWidget {
  const _MonthlyDateStrip(
      {required this.group,
      required this.children,
      required this.width,
      this.scrollbar = false,
      this.independent = false,
      this.month = 1});
  final _MonthlyScrollGroup group;
  final List<Widget> children;
  final double width;
  final bool scrollbar;
  final bool independent;
  final int month;
  @override
  State<_MonthlyDateStrip> createState() => _MonthlyDateStripState();
}

class _MonthlyDateStripState extends State<_MonthlyDateStrip> {
  late final ScrollController controller;
  @override
  void initState() {
    super.initState();
    controller = ScrollController(initialScrollOffset: widget.group.offset);
    widget.group.controllers.add(controller);
    controller.addListener(() {
      if (!widget.independent) widget.group.update(controller);
    });
  }

  @override
  void dispose() {
    widget.group.controllers.remove(controller);
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final child = SingleChildScrollView(
        controller: controller,
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (var i = 0; i < widget.children.length; i++)
            Container(
                key: ValueKey('monthly-column-separator-$i'),
                width: widget.width,
                decoration: BoxDecoration(
                    border: Border(
                        right: BorderSide(
                            color: Theme.of(context)
                                .colorScheme
                                .outline
                                .withValues(alpha: .22),
                            width: 1))),
                child: Center(heightFactor: 1, child: widget.children[i]))
        ]));
    return ScrollConfiguration(
        behavior: ScrollConfiguration.of(context)
            .copyWith(scrollbars: false, dragDevices: {
          PointerDeviceKind.mouse,
          PointerDeviceKind.touch,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus
        }),
        child: widget.scrollbar
            ? Scrollbar(
                controller: controller,
                thumbVisibility: true,
                trackVisibility: true,
                scrollbarOrientation: ScrollbarOrientation.bottom,
                child: child)
            : child);
  }
}

class DesktopMonthlyReport extends StatefulWidget {
  const DesktopMonthlyReport(
      {super.key,
      required this.database,
      required this.initialMonth,
      required this.onOpenOrder});
  final AppDatabase database;
  final DateTime initialMonth;
  final ValueChanged<int> onOpenOrder;
  @override
  State<DesktopMonthlyReport> createState() => _DesktopMonthlyReportState();
}

class _DesktopMonthlyReportState extends State<DesktopMonthlyReport> {
  late DateTime month;
  late DateTime requestedMonth;
  StreamSubscription<List<MonthlyBatchRow>>? subscription;
  List<MonthlyBatchRow> rows = [];
  bool loading = true;
  Object? error;
  int request = 0;
  final group = _MonthlyScrollGroup();
  final expanded = <int, int?>{};
  final vertical = ScrollController();
  @override
  void initState() {
    super.initState();
    month = DateTime(widget.initialMonth.year, widget.initialMonth.month);
    requestedMonth = month;
    loadMonth(month);
  }

  @override
  void didUpdateWidget(DesktopMonthlyReport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.database != widget.database) {
      rows = [];
      loadMonth(month);
    }
  }

  @override
  void dispose() {
    request++;
    subscription?.cancel();
    vertical.dispose();
    super.dispose();
  }

  void loadMonth(DateTime value) {
    final target = DateTime(value.year, value.month);
    requestedMonth = target;
    loading = true;
    error = null;
    final token = ++request;
    subscription?.cancel();
    subscription =
        watchDesktopMonthlyReport(widget.database, target).listen((data) {
      if (!mounted || token != request) return;
      setState(() {
        if (month != target) expanded.clear();
        month = target;
        rows = data;
        loading = false;
        error = null;
      });
    }, onError: (Object failure) {
      if (!mounted || token != request) return;
      setState(() {
        loading = false;
        error = failure;
      });
    });
  }

  void changeMonth(DateTime value) {
    final target = DateTime(value.year, value.month);
    if (target == requestedMonth && error == null) return;
    setState(() => loadMonth(target));
  }

  void toggle(int id, int? day) => setState(() {
        if (expanded.containsKey(id) && expanded[id] == day) {
          expanded.remove(id);
        } else {
          expanded[id] = day;
        }
      });
  Future<void> pickMonth() async {
    var year = requestedMonth.year, selected = requestedMonth.month;
    final value = await showDialog<DateTime>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
                    title: const Text('选择出库月份'),
                    content: SizedBox(
                        width: 320,
                        child: Wrap(spacing: 16, children: [
                          DropdownButton<int>(
                              value: year,
                              items: [
                                for (var y = math.min(2000, year);
                                    y <=
                                        math.max(
                                            DateTime.now().year + 10, year);
                                    y++)
                                  DropdownMenuItem(
                                      value: y, child: Text('$y 年'))
                              ],
                              onChanged: (value) {
                                if (value != null) update(() => year = value);
                              }),
                          DropdownButton<int>(
                              value: selected,
                              items: [
                                for (var m = 1; m <= 12; m++)
                                  DropdownMenuItem(
                                      value: m, child: Text('$m 月'))
                              ],
                              onChanged: (value) {
                                if (value != null) {
                                  update(() => selected = value);
                                }
                              })
                        ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: () =>
                              Navigator.pop(context, DateTime(year, selected)),
                          child: const Text('应用'))
                    ])));
    if (value != null && mounted) changeMonth(value);
  }

  @override
  Widget build(BuildContext context) {
    final total = rows.fold(MonthlyQuantity.zero, (a, b) => a + b.total);
    return Column(key: const ValueKey('desktop-monthly-report'), children: [
      Padding(
          padding: const EdgeInsets.all(8),
          child: Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                IconButton(
                    key: const ValueKey('monthly-previous'),
                    tooltip: '上个月',
                    onPressed: () => changeMonth(DateTime(
                        requestedMonth.year, requestedMonth.month - 1)),
                    icon: const Icon(Icons.chevron_left)),
                TextButton(
                    key: const ValueKey('monthly-month'),
                    onPressed: pickMonth,
                    child: Text('${month.year}年 ${month.month}月')),
                IconButton(
                    key: const ValueKey('monthly-next'),
                    tooltip: '下个月',
                    onPressed: () => changeMonth(DateTime(
                        requestedMonth.year, requestedMonth.month + 1)),
                    icon: const Icon(Icons.chevron_right)),
                Text(total.text,
                    key: const ValueKey('monthly-total'),
                    style: Theme.of(context).textTheme.titleMedium),
              ])),
      SizedBox(
          height: 3, child: loading ? const LinearProgressIndicator() : null),
      if (error != null)
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  const Text('月报读取失败'),
                  TextButton(
                      onPressed: () => changeMonth(requestedMonth),
                      child: const Text('重试')),
                ])),
      Expanded(
          child: Stack(children: [
        Positioned.fill(
            child: AbsorbPointer(
                absorbing: loading,
                child: LayoutBuilder(
                    builder: (context, bounds) =>
                        table(context, bounds, rows)))),
        if (loading)
          Positioned(
              right: 12,
              bottom: 12,
              child: IgnorePointer(
                  child: DecoratedBox(
                decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(8)),
                child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Text(
                        '正在读取 ${requestedMonth.year}年 ${requestedMonth.month}月')),
              ))),
      ])),
    ]);
  }

  Widget table(
      BuildContext context, BoxConstraints bounds, List<MonthlyBatchRow> rows) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final compact = bounds.maxWidth < 520 * scale;
    final identityWidth = 264 * scale, dayWidth = 112 * scale;
    final totalWidth =
        compact ? math.min(128 * scale, bounds.maxWidth * .32) : 128 * scale;
    final height = 88 * scale;
    final count = DateTime(month.year, month.month + 1, 0).day;
    final totals = <int, MonthlyQuantity>{};
    for (final row in rows) {
      for (final day in row.days.entries) {
        totals[day.key] = (totals[day.key] ?? MonthlyQuantity.zero) + day.value;
      }
    }
    Widget strip(List<Widget> children,
            {bool scrollbar = false, bool independent = false}) =>
        _MonthlyDateStrip(
            group: group,
            width: dayWidth,
            scrollbar: scrollbar,
            independent: independent,
            month: month.month,
            children: children);
    Widget split(Widget identity, Widget dates, Widget total) => compact
        ? Column(children: [
            Row(children: [
              Expanded(child: identity),
              Container(
                  width: totalWidth,
                  decoration: BoxDecoration(
                      border: Border(
                          left: BorderSide(
                              color: Theme.of(context)
                                  .colorScheme
                                  .outline
                                  .withValues(alpha: .22),
                              width: 1))),
                  child: total)
            ]),
            dates
          ])
        : Row(children: [
            Container(
                width: identityWidth,
                decoration: BoxDecoration(
                    border: Border(
                        right: BorderSide(
                            color: Theme.of(context)
                                .colorScheme
                                .outline
                                .withValues(alpha: .22),
                            width: 1))),
                child: identity),
            Expanded(child: dates),
            Container(
                width: totalWidth,
                decoration: BoxDecoration(
                    border: Border(
                        left: BorderSide(
                            color: Theme.of(context)
                                .colorScheme
                                .outline
                                .withValues(alpha: .22),
                            width: 1))),
                child: total)
          ]);
    Widget quantity(MonthlyQuantity value,
            {bool emptyDash = false, Key? key}) =>
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
                emptyDash && value.boxes == 0 && value.pieces == 0
                    ? ''
                    : value.cell,
                key: key,
                textAlign: TextAlign.center));
    Widget identityColumns(Widget code, Widget batch, {Widget? arrow}) =>
        Row(children: [
          Expanded(
              flex: 5,
              child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(children: [
                    arrow ?? const SizedBox(width: 18),
                    const SizedBox(width: 6),
                    Expanded(child: code)
                  ]))),
          Expanded(
              flex: 7,
              child: Padding(padding: const EdgeInsets.all(8), child: batch)),
        ]);
    final result = Column(children: [
      DecoratedBox(
          decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLow),
          child: split(
              identityColumns(const Text('产品码'), const Text('批号 / 日期')),
              strip([
                for (var day = 1; day <= count; day++)
                  Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text('${month.month}.$day',
                          key: ValueKey('monthly-day-$day'),
                          textAlign: TextAlign.center))
              ]),
              const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('月合计\n箱 / 件', textAlign: TextAlign.center)))),
      split(
          const Padding(padding: EdgeInsets.all(8), child: Text('每日合计')),
          strip([
            for (var day = 1; day <= count; day++)
              SizedBox(
                  height: height,
                  child: Center(
                      child: quantity(totals[day] ?? MonthlyQuantity.zero,
                          emptyDash: true,
                          key: ValueKey('monthly-day-total-$day'))))
          ]),
          quantity(rows.fold(MonthlyQuantity.zero, (a, b) => a + b.total))),
      Expanded(
          child: rows.isEmpty
              ? Center(child: Text(loading ? '' : '本月无出库记录'))
              : ListView.builder(
                  controller: vertical,
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final id = row.batchId.toString();
                    final open = expanded.containsKey(row.batchId),
                        day = expanded[row.batchId];
                    final identity = InkWell(
                        key: ValueKey('monthly-identity-$id'),
                        onTap: () => toggle(row.batchId, null),
                        child: SizedBox(
                            height: height,
                            child: identityColumns(
                                Tooltip(
                                    message: row.name, child: Text(row.code)),
                                Tooltip(
                                    message: '${row.batch} / ${row.dateBatch}',
                                    child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(row.batch, maxLines: 2),
                                          Text(row.dateBatch, maxLines: 1)
                                        ])),
                                arrow: Icon(
                                    open
                                        ? Icons.expand_less
                                        : Icons.expand_more,
                                    size: 18))));
                    return Column(key: ValueKey('monthly-row-$id'), children: [
                      Material(
                          color: open
                              ? Theme.of(context).colorScheme.primaryContainer
                              : Colors.transparent,
                          child: split(
                              identity,
                              strip([
                                for (var d = 1; d <= count; d++)
                                  InkWell(
                                      key: ValueKey('monthly-cell-$id-$d'),
                                      onTap: () => toggle(row.batchId, d),
                                      child: Column(children: [
                                        Padding(
                                            padding: const EdgeInsets.symmetric(
                                                vertical: 5),
                                            child: Text('${month.month}.$d',
                                                key: ValueKey(
                                                    'monthly-row-date-$id-$d'),
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodySmall)),
                                        Container(
                                            key: ValueKey(
                                                'monthly-filled-$id-$d'),
                                            width: double.infinity,
                                            height: height,
                                            decoration: BoxDecoration(
                                                color: (row.days[d]?.boxes ?? 0) == 0 &&
                                                        (row.days[d]?.pieces ?? 0) ==
                                                            0
                                                    ? null
                                                    : const Color(0xfffff3b0)),
                                            child: Center(
                                                child: DefaultTextStyle.merge(
                                                    style: TextStyle(
                                                        fontWeight: (row.days[d]?.boxes ?? 0) == 0 && (row.days[d]?.pieces ?? 0) == 0
                                                            ? FontWeight.normal
                                                            : FontWeight.w600,
                                                        color: row.days.containsKey(d)
                                                            ? Colors.black87
                                                            : Theme.of(context)
                                                                .colorScheme
                                                                .onSurface),
                                                    child: quantity(
                                                        row.days[d] ?? MonthlyQuantity.zero,
                                                        emptyDash: true))))
                                      ]))
                              ], independent: true),
                              InkWell(
                                  key: ValueKey('monthly-row-total-$id'),
                                  onTap: () => toggle(row.batchId, null),
                                  child: SizedBox(
                                      height: height,
                                      child: Center(
                                          child: quantity(row.total)))))),
                      if (open) details(row, day, bounds.maxWidth),
                      Divider(
                          height: 1,
                          thickness: 1,
                          color: Theme.of(context)
                              .colorScheme
                              .outline
                              .withValues(alpha: .22)),
                    ]);
                  })),
      split(
          const SizedBox.shrink(),
          strip([for (var d = 1; d <= count; d++) const SizedBox(height: 22)],
              scrollbar: true),
          const SizedBox.shrink()),
    ]);
    final minimumHeight = (compact ? 440 : 300) * scale;
    if (bounds.maxHeight < minimumHeight) {
      return SingleChildScrollView(
          child: SizedBox(height: minimumHeight, child: result));
    }
    return result;
  }

  Widget details(MonthlyBatchRow row, int? day, double width) {
    final sources = row.sources
        .where((source) => day == null || source.date.day == day)
        .toList();
    final total = sources.fold(MonthlyQuantity.zero, (a, b) => a + b.quantity);
    return Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(
            width: math.min(width, 720),
            child: Padding(
                key: ValueKey('monthly-details-${row.batchId}'),
                padding: const EdgeInsets.all(12),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          '${row.code} ${row.name} · ${row.batch} / ${row.dateBatch}',
                          style: Theme.of(context).textTheme.titleSmall),
                      Wrap(
                          spacing: 16,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(day == null
                                ? '当月订单来源'
                                : '${month.month}.$day 订单来源'),
                            Text(total.text),
                            if (day != null)
                              TextButton(
                                  onPressed: () => setState(
                                      () => expanded[row.batchId] = null),
                                  child: const Text('查看整月')),
                            TextButton(
                                onPressed: () => setState(
                                    () => expanded.remove(row.batchId)),
                                child: const Text('收起')),
                          ]),
                      if (sources.isEmpty)
                        const Padding(
                            padding: EdgeInsets.all(8), child: Text('当日无出库记录')),
                      LayoutBuilder(builder: (context, bounds) {
                        final scale =
                            MediaQuery.textScalerOf(context).scale(14) / 14;
                        Widget cell(String text, {bool header = false}) =>
                            Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 10),
                                child: Text(text,
                                    style: header
                                        ? const TextStyle(
                                            fontWeight: FontWeight.w600)
                                        : null));
                        return SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SizedBox(
                                width: math.max(bounds.maxWidth, 620 * scale),
                                child: Table(
                                    defaultVerticalAlignment:
                                        TableCellVerticalAlignment.middle,
                                    columnWidths: const {
                                      0: FlexColumnWidth(1.1),
                                      1: FlexColumnWidth(1.8),
                                      2: FlexColumnWidth(1.5),
                                      3: FlexColumnWidth(1.8)
                                    },
                                    children: [
                                      TableRow(
                                          key: ValueKey(
                                              'monthly-source-header-${row.batchId}'),
                                          decoration: BoxDecoration(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .surfaceContainerLow),
                                          children: [
                                            for (final title in [
                                              '日期',
                                              '客户',
                                              '订单号',
                                              '出库数量'
                                            ])
                                              cell(title, header: true)
                                          ]),
                                      for (final source in sources)
                                        TableRow(children: [
                                          for (final text in [
                                            desktopDate(source.date),
                                            source.merchant,
                                            source.waybill,
                                            source.quantity.text
                                          ])
                                            InkWell(
                                                onTap: source.orderId == null ||
                                                        source.waybill ==
                                                            '订单来源已缺失'
                                                    ? null
                                                    : () => widget.onOpenOrder(
                                                        source.orderId!),
                                                child: cell(text))
                                        ])
                                    ])));
                      }),
                    ]))));
  }
}
