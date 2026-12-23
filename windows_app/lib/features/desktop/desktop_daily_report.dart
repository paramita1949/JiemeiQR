import 'dart:math' as math;
import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'package:qrscan_windows/shared/widgets/desktop_notice.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'desktop_dates.dart';

class DesktopDailyReportRow {
  const DesktopDailyReportRow(
      {required this.productCode,
      required this.productName,
      required this.actualBatch,
      required this.dateBatch,
      required this.boxes});
  final String productCode, productName, actualBatch, dateBatch;
  final int boxes;
}

Stream<List<DesktopDailyReportRow>> watchDesktopDailyReport(
    AppDatabase db, DateTime date,
    {DateTimeRange? range}) {
  final day = desktopDay(range?.start ?? date);
  final end = desktopDay(range?.end ?? date);
  return db
      .customSelect('''
    SELECT p.code, p.name, b.actual_batch, b.date_batch, SUM(m.boxes) AS boxes
    FROM stock_movements m
    JOIN batches b ON b.id = m.batch_id
    JOIN products p ON p.id = b.product_id
    WHERE m.type = ? AND m.movement_date >= ? AND m.movement_date < ?
    GROUP BY p.code, b.actual_batch, b.date_batch
    ORDER BY boxes DESC, p.code, b.actual_batch, b.date_batch
  ''', variables: [
        Variable.withInt(StockMovementType.orderOut.index),
        Variable.withDateTime(day),
        Variable.withDateTime(DateTime(end.year, end.month, end.day + 1))
      ], readsFrom: {
        db.stockMovements,
        db.batches,
        db.products
      })
      .watch()
      .map((rows) => [
            for (final r in rows)
              DesktopDailyReportRow(
                  productCode: r.read<String>('code'),
                  productName: r.read<String>('name'),
                  actualBatch: r.read<String>('actual_batch'),
                  dateBatch: r.read<String>('date_batch'),
                  boxes: r.read<int>('boxes'))
          ]);
}

String desktopDailyReportText(DateTime day, List<DesktopDailyReportRow> rows,
    {DateTimeRange? range}) {
  // Three columns only. Include the date in the quantity header, not an extra row
  // that would shift the columns when pasted into a spreadsheet.
  return [
    '产品号\t批号\t${range == null ? desktopDate(day) : desktopRangeText(range)} 出库箱数',
    for (final r in rows)
      '${r.productCode}\t${r.actualBatch}${r.dateBatch.isEmpty ? '' : ' / ${r.dateBatch}'}\t${r.boxes}',
    '合计\t\t${rows.fold<int>(0, (n, r) => n + r.boxes)}'
  ].join('\n');
}

class DesktopDailyReport extends StatefulWidget {
  const DesktopDailyReport(
      {super.key,
      required this.database,
      required this.date,
      required this.onDateChanged,
      this.range,
      this.onSelect,
      this.onExpand,
      this.selectedIdentity});
  final AppDatabase database;
  final DateTime date;
  final DateTimeRange? range;
  final ValueChanged<DateTime> onDateChanged;
  final void Function(DesktopDailyReportRow row, bool batchOnly)? onSelect;
  final VoidCallback? onExpand;
  final String? selectedIdentity;
  @override
  State<DesktopDailyReport> createState() => _DesktopDailyReportState();
}

class _DesktopDailyReportState extends State<DesktopDailyReport> {
  late Stream<List<DesktopDailyReportRow>> _stream;
  String? _selectedRow;
  double _codeWidth = 64, _boxesWidth = 56;
  @override
  void initState() {
    super.initState();
    _watch();
  }

  void _watch() =>
      _stream = watchDesktopDailyReport(widget.database, widget.date,
          range: widget.range);
  @override
  void didUpdateWidget(DesktopDailyReport old) {
    super.didUpdateWidget(old);
    if (old.database != widget.database ||
        old.date != widget.date ||
        old.range != widget.range) {
      _watch();
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
        context: context,
        initialDate: widget.date,
        firstDate: DateTime(2020),
        lastDate: DateTime(DateTime.now().year + 5),
        locale: const Locale('zh', 'CN'));
    if (picked != null && mounted) widget.onDateChanged(desktopDay(picked));
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<
          List<DesktopDailyReportRow>>(
      stream: _stream,
      builder: (context, s) {
        final ready = s.hasData &&
            !s.hasError &&
            s.connectionState != ConnectionState.waiting;
        final rows = ready ? s.data! : const <DesktopDailyReportRow>[];
        final total = rows.fold<int>(0, (n, r) => n + r.boxes);
        final colors = Theme.of(context).colorScheme;
        double measure(String value, TextStyle style) {
          final painter = TextPainter(
              text: TextSpan(text: value, style: style),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context))
            ..layout();
          final width = painter.width;
          painter.dispose();
          return width;
        }

        _codeWidth = rows.fold<double>(
            measure('产品号', const TextStyle(fontSize: 14)) + 8,
            (width, row) => math.max(
                width,
                measure(
                        row.productCode,
                        const TextStyle(
                            fontFamily: 'Consolas',
                            fontSize: 17,
                            fontWeight: FontWeight.w700)) +
                    8));
        _boxesWidth = rows.fold<double>(
            measure('箱数', const TextStyle(fontSize: 14)) + 8,
            (width, row) => math.max(
                width,
                measure(
                        row.boxes.toString(),
                        const TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w700)) +
                    8));
        return Column(key: const ValueKey('desktop-daily-report'), children: [
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(children: [
                Expanded(
                    child: Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                            key: const ValueKey('desktop-daily-date'),
                            onPressed: widget.range == null ? _pickDate : null,
                            icon: const Icon(Icons.calendar_today_outlined,
                                size: 16),
                            label: Text(
                                widget.range == null
                                    ? desktopDate(widget.date)
                                    : desktopRangeText(widget.range),
                                maxLines: 1)))),
                if (widget.onExpand != null)
                  IconButton(
                      key: const ValueKey('desktop-daily-expand'),
                      tooltip: '展开日报与订单来源',
                      onPressed: widget.onExpand,
                      icon: const Icon(Icons.open_in_full, size: 18)),
                IconButton(
                    key: const ValueKey('desktop-daily-copy'),
                    tooltip: '复制日报表格',
                    onPressed: ready && rows.isNotEmpty
                        ? () async {
                            await Clipboard.setData(ClipboardData(
                                text: desktopDailyReportText(widget.date, rows,
                                    range: widget.range)));
                            if (context.mounted) {
                              DesktopNotice.of(context).showSnackBar(
                                  const SnackBar(content: Text('日报已复制')));
                            }
                          }
                        : null,
                    icon: const Icon(Icons.copy_outlined, size: 18)),
              ])),
          Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: _columns(
                  Text('产品号', style: TextStyle(color: colors.onSurfaceVariant)),
                  Text('批号', style: TextStyle(color: colors.onSurfaceVariant)),
                  Text('箱数',
                      style: TextStyle(color: colors.onSurfaceVariant),
                      textAlign: TextAlign.center))),
          const Divider(height: 1),
          Expanded(
              child: s.hasError
                  ? Center(
                      child: TextButton(
                          onPressed: () => setState(_watch),
                          child: const Text('读取失败，重试')))
                  : !ready
                      ? const Center(child: CircularProgressIndicator())
                      : rows.isEmpty
                          ? Center(
                              child: Text(widget.range != null &&
                                      widget.range!.start != widget.range!.end
                                  ? '所选区间暂无出库'
                                  : '当天暂无出库'))
                          : ListView.builder(
                              key: const ValueKey('desktop-daily-rows'),
                              itemCount: rows.length,
                              itemBuilder: (context, i) {
                                final r = rows[i];
                                final identity =
                                    '${r.productCode}|${r.actualBatch}|${r.dateBatch}';
                                return Material(
                                    key: ValueKey('daily-row-$identity'),
                                    color: (widget.selectedIdentity ??
                                                _selectedRow) ==
                                            identity
                                        ? colors.primaryContainer
                                        : colors.surface,
                                    child: InkWell(
                                        onTap: widget.onSelect == null
                                            ? null
                                            : () {
                                                setState(() =>
                                                    _selectedRow = identity);
                                                widget.onSelect!(r, true);
                                              },
                                        child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 12, vertical: 8),
                                            child: _columns(
                                                Tooltip(
                                                    message: r.productName,
                                                    child: Text(r.productCode,
                                                        style: const TextStyle(
                                                            fontFamily:
                                                                'Consolas',
                                                            fontSize: 17,
                                                            fontWeight:
                                                                FontWeight
                                                                    .w700))),
                                                Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      BatchCodeText(
                                                          database:
                                                              widget.database,
                                                          productCode:
                                                              r.productCode,
                                                          dateBatch:
                                                              r.dateBatch,
                                                          batch: r.actualBatch,
                                                          style: const TextStyle(
                                                              fontFamily:
                                                                  'Consolas',
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w600)),
                                                      if (r
                                                          .dateBatch.isNotEmpty)
                                                        Text(r.dateBatch,
                                                            style: TextStyle(
                                                                fontSize: 13,
                                                                color: colors
                                                                    .onSurfaceVariant)),
                                                    ]),
                                                Text('${r.boxes}',
                                                    textAlign: TextAlign.center,
                                                    style: TextStyle(
                                                        fontSize: 20,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: colors.primary,
                                                        fontFeatures: const [
                                                          FontFeature
                                                              .tabularFigures()
                                                        ]))))));
                              })),
          const Divider(height: 1),
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(children: [
                const Expanded(child: Text('合计')),
                Text(ready ? '$total 箱' : '—',
                    key: const ValueKey('desktop-daily-total'),
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: colors.primary)),
              ])),
        ]);
      });
  Widget _columns(Widget code, Widget batch, Widget boxes) => LayoutBuilder(
      builder: (context, bounds) =>
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            SizedBox(
                width: math.min(_codeWidth, bounds.maxWidth * .33),
                child: code),
            const SizedBox(width: 8),
            Expanded(child: batch),
            const SizedBox(width: 8),
            SizedBox(
                width: math.min(_boxesWidth, bounds.maxWidth * .3),
                child: Align(alignment: Alignment.center, child: boxes)),
          ]));
}
