import 'desktop_stocktake.dart';
import 'package:flutter/gestures.dart';
import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'package:qrscan_windows/data/location_photos.dart';
import 'package:qrscan_windows/shared/widgets/location_photos.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'desktop_dates.dart';
import 'desktop_workspaces.dart';

enum _InventoryColumn {
  code('产品码', 104),
  name('品名', 160),
  batch('批号', 150),
  date('日期', 130),
  received('入库日期', 140),
  total('总数', 96, number: true),
  initial('入库数（箱）', 120, number: true),
  physical('实物箱', 96, number: true),
  boards('整板', 88, number: true),
  loose('零散箱', 96, number: true),
  reserved('占用箱', 96, number: true),
  frozen('冻结箱', 96, number: true),
  available('可用箱', 96, number: true),
  location('库位', 130),
  piecesPerBox('每箱件数', 112, number: true),
  boxesPerBoard('每板箱数', 112, number: true),
  remark('备注', 180);

  const _InventoryColumn(this.label, this.width, {this.number = false});
  final String label;
  final double width;
  final bool number;
}

class DesktopInventory extends StatefulWidget {
  const DesktopInventory(
      {super.key,
      required this.database,
      this.task,
      this.onOpenOrders,
      this.onEditBase});
  final AppDatabase database;
  final DesktopTaskContext? task;
  final ValueChanged<int>? onOpenOrders, onEditBase;
  @override
  State<DesktopInventory> createState() => _DesktopInventoryState();
}

class _DesktopInventoryState extends State<DesktopInventory> {
  late Future<List<InventoryDetailRow>> _rows;
  final _search = TextEditingController();
  String _query = '', _filter = '有库存';
  int? _selected;
  String? _productCode;
  DateTimeRange? _range;
  String? _error;
  bool _saving = false;
  final _horizontal = ScrollController();
  final _columnFilters = <_InventoryColumn, Set<String>>{};
  _InventoryColumn? _sort;
  bool _ascending = true;
  int? _receivedYear;
  bool _unknownReceived = false;
  final _columns = List<_InventoryColumn>.of(_InventoryColumn.values);
  final _columnWidths = <_InventoryColumn, double>{};
  @override
  void initState() {
    super.initState();
    _range = widget.task?.inventoryRange;
    _filter = widget.task?.inventoryStockFilter ?? '有库存';
    _query = widget.task?.inventoryQuery ?? '';
    _productCode = widget.task?.inventoryProductCode;
    _search.text = _query;
    _selected =
        widget.task?.linkedBatchId ?? widget.task?.inventorySelectedBatch;
    _load();
  }

  bool get _historical =>
      _range != null &&
      desktopDay(_range!.end).isBefore(desktopDay(DateTime.now()));
  void _load() => _rows = StockDao(widget.database).inventoryDetailRows(
      snapshotAt: _range == null
          ? null
          : DateTime(_range!.end.year, _range!.end.month, _range!.end.day + 1)
              .subtract(const Duration(seconds: 1)));

  @override
  void didUpdateWidget(DesktopInventory old) {
    super.didUpdateWidget(old);
    if (old.database != widget.database) _load();
  }

  @override
  void dispose() {
    _horizontal.dispose();
    _search.dispose();
    super.dispose();
  }

  Object? _value(InventoryDetailRow r, _InventoryColumn column) =>
      switch (column) {
        _InventoryColumn.code => r.product.code,
        _InventoryColumn.name => r.product.name,
        _InventoryColumn.batch => r.batch.actualBatch,
        _InventoryColumn.date => _dateKey(r.batch.dateBatch),
        _InventoryColumn.received => r.batch.receivedAt?.millisecondsSinceEpoch,
        _InventoryColumn.total => r.totalPieces,
        _InventoryColumn.initial => r.batch.initialBoxes,
        _InventoryColumn.physical => r.currentBoxes,
        _InventoryColumn.piecesPerBox => r.product.piecesPerBox,
        _InventoryColumn.boxesPerBoard => r.batch.boxesPerBoard,
        _InventoryColumn.boards => r.batch.boxesPerBoard > 0
            ? r.currentBoxes ~/ r.batch.boxesPerBoard
            : null,
        _InventoryColumn.loose => r.batch.boxesPerBoard > 0
            ? r.currentBoxes % r.batch.boxesPerBoard
            : null,
        _InventoryColumn.reserved => _historical ? null : r.reservedBoxes,
        _InventoryColumn.frozen => _historical ? null : r.frozenBoxes,
        _InventoryColumn.available => _historical ? null : r.availableBoxes,
        _InventoryColumn.location => r.batch.location?.trim() ?? '',
        _InventoryColumn.remark => r.batch.remark?.trim() ?? '',
      };

  int? _dateKey(String text) {
    final numbers = text.split(RegExp(r'[./-]')).map(int.tryParse).toList();
    int? year, month, day;
    if (numbers.length == 3 && numbers.every((n) => n != null)) {
      year = numbers[0];
      month = numbers[1];
      day = numbers[2];
    } else if (RegExp(r'^\d{6}$').hasMatch(text)) {
      year = 2000 + int.parse(text.substring(0, 2));
      month = int.parse(text.substring(2, 4));
      day = int.parse(text.substring(4));
    }
    if (year == null || month == null || day == null) return null;
    final date = DateTime(year, month, day);
    return date.year == year && date.month == month && date.day == day
        ? year * 10000 + month * 100 + day
        : null;
  }

  String _display(InventoryDetailRow r, _InventoryColumn column) {
    if (column == _InventoryColumn.date) return r.batch.dateBatch;
    if (column == _InventoryColumn.received) {
      return r.batch.receivedAt == null
          ? '未填写'
          : desktopDate(r.batch.receivedAt!);
    }
    final value = _value(r, column);
    return value == null || value == '' ? '—' : value.toString();
  }

  void _sortBy(_InventoryColumn column) => setState(() {
        if (_sort != column) {
          _sort = column;
          _ascending = true;
        } else if (_ascending) {
          _ascending = false;
        } else {
          _sort = null;
          _ascending = true;
        }
      });

  void _moveColumn(_InventoryColumn from, _InventoryColumn before) =>
      setState(() {
        if (from == before) return;
        final forward = _columns.indexOf(from) < _columns.indexOf(before);
        _columns.remove(from);
        _columns.insert(_columns.indexOf(before) + (forward ? 1 : 0), from);
      });

  void _resetLayout() => setState(() {
        _columns
          ..clear()
          ..addAll(_InventoryColumn.values);
        _columnWidths.clear();
        if (_horizontal.hasClients) _horizontal.jumpTo(0);
      });

  Widget _columnHeader(_InventoryColumn column, List<InventoryDetailRow> all,
      double width, double scale) {
    final colors = Theme.of(context).colorScheme;
    final index = _columns.indexOf(column);
    return DragTarget<_InventoryColumn>(
        onWillAcceptWithDetails: (d) => d.data != column,
        onAcceptWithDetails: (d) => _moveColumn(d.data, column),
        builder: (ctx, candidates, rejected) => Container(
            key: ValueKey('inventory-header-${column.name}'),
            width: width,
            color: candidates.isEmpty ? null : colors.primaryContainer,
            child: Stack(children: [
              Positioned.fill(
                  right: 8,
                  child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(children: [
                        Expanded(
                            child: LongPressDraggable<_InventoryColumn>(
                                data: column,
                                feedback: Material(
                                    elevation: 4,
                                    color: colors.primaryContainer,
                                    child: Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Text(column.label))),
                                child: Semantics(
                                    label: '${column.label}：点击排序，长按换位',
                                    child: InkWell(
                                        key: ValueKey(
                                            'inventory-sort-${column.name}'),
                                        onTap: () => _sortBy(column),
                                        child: Center(
                                            child: Text(column.label,
                                                textAlign: TextAlign.center,
                                                style: const TextStyle(
                                                    fontSize: 14,
                                                    fontWeight:
                                                        FontWeight.w600))))))),
                        if (_sort == column)
                          Icon(
                              _ascending
                                  ? Icons.arrow_upward
                                  : Icons.arrow_downward,
                              size: 14),
                        IconButton(
                            key: ValueKey('inventory-filter-${column.name}'),
                            tooltip: '筛选${column.label}',
                            style: IconButton.styleFrom(
                                tapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap),
                            constraints: const BoxConstraints.tightFor(
                                width: 24, height: 32),
                            padding: EdgeInsets.zero,
                            onPressed: () => _filterColumn(column, all),
                            icon: Icon(
                                _columnFilters.containsKey(column)
                                    ? Icons.filter_alt
                                    : Icons.filter_alt_outlined,
                                size: 16,
                                color: _columnFilters.containsKey(column)
                                    ? colors.primary
                                    : null)),
                        PopupMenuButton<String>(
                            tooltip: '此列操作',
                            key: ValueKey(
                                'inventory-column-menu-${column.name}'),
                            constraints: const BoxConstraints(minWidth: 160),
                            padding: EdgeInsets.zero,
                            child: const SizedBox(
                                width: 16,
                                height: 40,
                                child: Icon(Icons.arrow_drop_down, size: 16)),
                            onSelected: (action) {
                              if (action == 'filter') {
                                _filterColumn(column, all);
                              } else if (action == 'left' && index > 0) {
                                _moveColumn(column, _columns[index - 1]);
                              } else if (action == 'right' &&
                                  index + 1 < _columns.length) {
                                setState(() {
                                  _columns.remove(column);
                                  _columns.insert(index + 1, column);
                                });
                              } else if (action == 'width') {
                                setState(() => _columnWidths.remove(column));
                              }
                            },
                            itemBuilder: (_) => [
                                  const PopupMenuItem(
                                      value: 'filter', child: Text('筛选此列')),
                                  PopupMenuItem(
                                      value: 'left',
                                      enabled: index > 0,
                                      child: const Text('左移此列')),
                                  PopupMenuItem(
                                      value: 'right',
                                      enabled: index + 1 < _columns.length,
                                      child: const Text('右移此列')),
                                  const PopupMenuItem(
                                      value: 'width', child: Text('恢复此列宽度')),
                                ]),
                      ]))),
              Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: 8,
                  child: MouseRegion(
                      cursor: SystemMouseCursors.resizeColumn,
                      child: GestureDetector(
                          key: ValueKey('inventory-resize-${column.name}'),
                          behavior: HitTestBehavior.opaque,
                          dragStartBehavior: DragStartBehavior.down,
                          onDoubleTap: () =>
                              setState(() => _columnWidths.remove(column)),
                          onHorizontalDragUpdate: (d) => setState(() {
                                final next =
                                    (_columnWidths[column] ?? width / scale) +
                                        d.delta.dx / scale;
                                _columnWidths[column] = next < 96 ? 96 : next;
                              }),
                          child: Tooltip(
                              message: '拖动调整${column.label}列宽；双击恢复',
                              child: Center(
                                  child: Container(
                                      width: 1,
                                      color: colors.outlineVariant))))))
            ])));
  }

  int _compare(InventoryDetailRow a, InventoryDetailRow b) {
    final av = _value(a, _sort!), bv = _value(b, _sort!);
    if (av == null || bv == null) {
      if (av != bv) return av == null ? 1 : -1;
    } else {
      final result = av is int && bv is int
          ? av.compareTo(bv)
          : av.toString().compareTo(bv.toString());
      if (result != 0) return _ascending ? result : -result;
    }
    return a.batch.id.compareTo(b.batch.id);
  }

  Future<void> _filterColumn(
      _InventoryColumn column, List<InventoryDetailRow> all) async {
    final values = all.map((r) => _display(r, column)).toSet().toList()..sort();
    final chosen = Set<String>.of(_columnFilters[column] ?? values.toSet());
    var query = '';
    final result = await showDialog<Set<String>>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, update) => AlertDialog(
                  title: Text('筛选：${column.label}'),
                  content: SizedBox(
                      width: 320,
                      height: 340,
                      child: Column(children: [
                        TextField(
                            key: const ValueKey('inventory-filter-search'),
                            decoration: const InputDecoration(
                                hintText: '搜索筛选值',
                                prefixIcon: Icon(Icons.search)),
                            onChanged: (v) => update(() => query = v)),
                        Wrap(spacing: 8, children: [
                          TextButton(
                              onPressed: () =>
                                  update(() => chosen.addAll(values)),
                              child: const Text('全选')),
                          TextButton(
                              onPressed: () => update(chosen.clear),
                              child: const Text('清空选择')),
                        ]),
                        Expanded(
                            child: ListView(children: [
                          for (final value in values.where((v) => v
                              .toLowerCase()
                              .contains(query.trim().toLowerCase())))
                            CheckboxListTile(
                                dense: true,
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                title: Text(value),
                                value: chosen.contains(value),
                                onChanged: (checked) => update(() {
                                      if (checked == true) {
                                        chosen.add(value);
                                      } else {
                                        chosen.remove(value);
                                      }
                                    })),
                        ])),
                      ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('取消')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, chosen),
                        child: const Text('应用'))
                  ],
                )));
    if (!mounted || result == null) return;
    setState(() {
      if (result.containsAll(values)) {
        _columnFilters.remove(column);
      } else {
        _columnFilters[column] = result;
      }
    });
  }

  Widget _table(List<InventoryDetailRow> rows, List<InventoryDetailRow> all,
      AsyncSnapshot<List<InventoryDetailRow>> snapshot) {
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final widths = {
      for (final column in _InventoryColumn.values) column: column.width * scale
    };
    // Identity fields expand to fit their text rather than being silently clipped.
    for (final column in [
      _InventoryColumn.code,
      _InventoryColumn.batch,
      _InventoryColumn.date
    ]) {
      for (final r in all) {
        final painter = TextPainter(
            text: TextSpan(
                text: _display(r, column),
                style: const TextStyle(
                    fontSize: 16,
                    fontFamily: 'Consolas',
                    fontWeight: FontWeight.w600)),
            textScaler: MediaQuery.textScalerOf(context),
            textDirection: TextDirection.ltr)
          ..layout();
        if (painter.width + 24 > widths[column]!) {
          widths[column] = painter.width + 24;
        }
        painter.dispose();
      }
    }
    for (final column in _columns) {
      if (_columnWidths.containsKey(column)) {
        widths[column] = _columnWidths[column]! * scale;
      } else {
        widths[column] = widths[column]! + 8 * scale;
      }
    }
    return Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(builder: (ctx, bounds) {
          final minimum = widths.values.fold<double>(0, (a, b) => a + b);
          final width = bounds.maxWidth > minimum ? bounds.maxWidth : minimum;
          final actual = widths;
          Widget cell(_InventoryColumn column, Widget child, {Key? key}) =>
              Container(
                  key: key,
                  width: actual[column],
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                      border: Border(
                          right: BorderSide(color: colors.outlineVariant))),
                  child: child);
          return Scrollbar(
              controller: _horizontal,
              thumbVisibility: true,
              notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
              child: SingleChildScrollView(
                  key: const ValueKey('inventory-table-scroll'),
                  controller: _horizontal,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                      width: width,
                      height: bounds.maxHeight,
                      child: Column(children: [
                        Container(
                            height: 58 * scale,
                            color: colors.surfaceContainerLow,
                            child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (final column in _columns)
                                    _columnHeader(
                                        column, all, actual[column]!, scale),
                                ])),
                        Expanded(
                            child: snapshot.hasError
                                ? Center(
                                    child: TextButton(
                                        onPressed: () => setState(_load),
                                        child: const Text('库存读取失败，重试')))
                                : !snapshot.hasData
                                    ? const Center(
                                        child: CircularProgressIndicator())
                                    : rows.isEmpty
                                        ? const Center(child: Text('没有符合条件的库存'))
                                        : ListView.builder(
                                            key: const ValueKey(
                                                'desktop-inventory-rows'),
                                            primary: false,
                                            itemExtent: 64 * scale,
                                            itemCount: rows.length,
                                            itemBuilder: (ctx, i) {
                                              final r = rows[i];
                                              return Material(
                                                  color: r.batch.id == _selected
                                                      ? colors.primaryContainer
                                                      : colors.surface,
                                                  child: InkWell(
                                                      key: ValueKey(
                                                          'desktop-inventory-${r.batch.id}'),
                                                      onTap: () => setState(() {
                                                            _selected =
                                                                r.batch.id;
                                                            _freezeDraft = null;
                                                            _error = null;
                                                            widget.task
                                                                    ?.inventorySelectedBatch =
                                                                r.batch.id;
                                                          }),
                                                      child: DecoratedBox(
                                                          decoration: BoxDecoration(
                                                              border: Border(
                                                                  bottom: BorderSide(
                                                                      color: colors
                                                                          .outlineVariant))),
                                                          child: Row(
                                                              crossAxisAlignment:
                                                                  CrossAxisAlignment
                                                                      .stretch,
                                                              children: [
                                                                for (final column
                                                                    in _columns)
                                                                  cell(
                                                                      column,
                                                                      Tooltip(
                                                                          message: _display(
                                                                              r,
                                                                              column),
                                                                          child: column == _InventoryColumn.batch
                                                                              ? DefaultTextStyle.merge(textAlign: TextAlign.center, child: BatchCodeText(database: widget.database, productCode: r.product.code, dateBatch: r.batch.dateBatch, batch: r.batch.actualBatch))
                                                                              : Text(_display(r, column), textAlign: TextAlign.center, maxLines: column == _InventoryColumn.name || column == _InventoryColumn.remark ? 2 : 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: column == _InventoryColumn.total || column == _InventoryColumn.available ? colors.primary : null, fontWeight: column == _InventoryColumn.total || column == _InventoryColumn.code || column == _InventoryColumn.date ? FontWeight.w600 : null))),
                                                                      key: ValueKey('inventory-cell-${column.name}-${r.batch.id}')),
                                                              ]))));
                                            })),
                      ]))));
        }));
  }

  Widget _context(InventoryDetailRow r) => Card(
      key: const ValueKey('desktop-inventory-context'),
      margin: EdgeInsets.zero,
      child: SingleChildScrollView(
          child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      const Icon(Icons.inventory_2_outlined, size: 20),
                      const SizedBox(width: 8),
                      const Expanded(
                          child: Text('批次操作',
                              style: TextStyle(fontWeight: FontWeight.w600))),
                      IconButton(
                          tooltip: '关闭批号详情',
                          onPressed: () => setState(() => _selected = null),
                          icon: const Icon(Icons.close, size: 18))
                    ]),
                    LocationPhotoPreview(
                        key: ValueKey('inventory-photo-preview-${r.batch.id}'),
                        images: decodeLocationPhotos(r.batch.locationImages)),
                    const SizedBox(height: 6),
                    Wrap(spacing: 8, runSpacing: 4, children: [
                      OutlinedButton.icon(
                          key: ValueKey(
                              'inventory-related-orders-${r.batch.id}'),
                          onPressed: widget.onOpenOrders == null
                              ? null
                              : () => widget.onOpenOrders!(r.batch.id),
                          icon:
                              const Icon(Icons.receipt_long_outlined, size: 18),
                          label: const Text('关联订单')),
                      if (widget.onEditBase != null)
                        OutlinedButton.icon(
                            key: ValueKey('inventory-edit-batch-${r.batch.id}'),
                            onPressed: () => widget.onEditBase!(r.batch.id),
                            icon: const Icon(Icons.edit_note_outlined),
                            label: const Text('编辑资料')),
                    ]),
                    const SizedBox(height: 8),
                    TextFormField(
                        enabled: !_historical,
                        key: ValueKey('freeze-${r.batch.id}-${r.frozenBoxes}'),
                        initialValue: _freezeDraft ?? r.frozenBoxes.toString(),
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                            labelText: '冻结箱数', errorText: _error),
                        onFieldSubmitted: (v) => _freeze(r, v),
                        onChanged: (v) => _freezeDraft = v),
                    Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                            onPressed: _saving || _historical
                                ? null
                                : () => _freeze(r,
                                    _freezeDraft ?? r.frozenBoxes.toString()),
                            child: Text(_saving ? '保存中…' : '保存冻结'))),
                    const Divider(),
                    _movements(r.batch.id),
                  ]))));
  String? _freezeDraft;
  Future<void> _freeze(InventoryDetailRow r, String text) async {
    final value = int.tryParse(text);
    if (value == null || value < 0) {
      setState(() => _error = '请输入非负整数');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await StockDao(widget.database)
          .updateFrozenBoxes(batchId: r.batch.id, frozenBoxes: value);
      if (mounted) setState(_load);
    } catch (_) {
      if (mounted) setState(() => _error = '保存失败，请检查输入后重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _movementTitle(StockMovementType type) => switch (type) {
        StockMovementType.initial => '初始入库',
        StockMovementType.inAdjust => '调整入库',
        StockMovementType.orderOut => '订单出库',
        StockMovementType.transferOut => '调拨出库',
        StockMovementType.lossOut => '损耗出库'
      };
  Future<List<(StockMovement, Order?)>> _movementRows(int batchId) async {
    final movements =
        await (widget.database.select(widget.database.stockMovements)
              ..where((m) =>
                  m.batchId.equals(batchId) &
                  (_range == null
                      ? const Constant(true)
                      : m.movementDate
                              .isBiggerOrEqualValue(desktopDay(_range!.start)) &
                          m.movementDate.isSmallerThanValue(DateTime(
                              _range!.end.year,
                              _range!.end.month,
                              _range!.end.day + 1))))
              ..orderBy([(m) => OrderingTerm.desc(m.movementDate)]))
            .get();
    final ids = movements.map((m) => m.orderId).whereType<int>().toSet();
    final orders = ids.isEmpty
        ? <Order>[]
        : await (widget.database.select(widget.database.orders)
              ..where((o) => o.id.isIn(ids)))
            .get();
    final byId = {for (final order in orders) order.id: order};
    return [for (final m in movements) (m, byId[m.orderId])];
  }

  Widget _movements(int batchId) => FutureBuilder<
          List<(StockMovement, Order?)>>(
      future: _movementRows(batchId),
      builder: (context, snapshot) {
        final groups = <String, List<(StockMovement, Order?)>>{};
        for (final entry in snapshot.data ?? <(StockMovement, Order?)>[]) {
          (groups[desktopDate(entry.$1.movementDate)] ??= []).add(entry);
        }
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('历史库存 / 订单流水',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              if (snapshot.hasError) const Text('流水读取失败'),
              if (snapshot.hasData && groups.isEmpty) const Text('暂无库存流水'),
              for (final group in groups.entries)
                Builder(builder: (context) {
                  var inbound = 0, outbound = 0;
                  for (final (movement, _) in group.value) {
                    if (movement.type == StockMovementType.initial ||
                        movement.type == StockMovementType.inAdjust) {
                      inbound += movement.boxes;
                    } else {
                      outbound += movement.boxes;
                    }
                  }
                  return ExpansionTile(
                      key: PageStorageKey('inventory-day-${group.key}'),
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: const EdgeInsets.only(bottom: 8),
                      title: Text(group.key,
                          style: const TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w600)),
                      subtitle: Text(
                          '出库 $outbound 箱 · 入库 $inbound 箱 · ${group.value.length} 笔',
                          style: const TextStyle(fontSize: 12)),
                      children: [
                        for (final (movement, order) in group.value)
                          Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                        child: Text(movement.type ==
                                                    StockMovementType
                                                        .orderOut &&
                                                order != null
                                            ? '${order.waybillNo} · ${order.merchantName}'
                                            : _movementTitle(movement.type))),
                                    const SizedBox(width: 8),
                                    Text('${movement.boxes} 箱',
                                        key: ValueKey(
                                            'inventory-movement-boxes-${movement.id}'),
                                        maxLines: 1,
                                        softWrap: false,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600)),
                                  ]))
                      ]);
                }),
            ]);
      });
  @override
  Widget build(BuildContext context) => FutureBuilder<List<InventoryDetailRow>>(
      future: _rows,
      builder: (context, s) {
        final all = s.data ?? <InventoryDetailRow>[];
        final baseRows = all
            .where(
                (r) => _productCode == null || r.product.code == _productCode)
            .where((r) => [
                  r.product.code,
                  r.product.name,
                  r.batch.actualBatch,
                  r.batch.dateBatch,
                  r.batch.location ?? '',
                  r.batch.remark ?? ''
                ].join(' ').contains(_query))
            .where((r) =>
                _filter == '全部' ||
                _filter == '有库存' && r.availableBoxes > 0 ||
                _filter == '无可用' && r.availableBoxes == 0 ||
                _filter == '冻结' && r.frozenBoxes > 0)
            .toList();
        final years = all
            .map((r) => r.batch.receivedAt?.year)
            .whereType<int>()
            .toSet()
            .toList()
          ..sort();
        Widget yearsPicker() => Wrap(spacing: 6, runSpacing: 4, children: [
              ChoiceChip(
                  key: const ValueKey('inventory-year-all'),
                  label: const Text('全部年份'),
                  selected: _receivedYear == null && !_unknownReceived,
                  onSelected: (_) => setState(() {
                        _receivedYear = null;
                        _unknownReceived = false;
                      })),
              for (final year in years)
                ChoiceChip(
                    key: ValueKey('inventory-year-$year'),
                    label: Text('$year'),
                    selected: _receivedYear == year,
                    onSelected: (_) => setState(() {
                          _receivedYear = year == _receivedYear ? null : year;
                          _unknownReceived = false;
                        })),
              if (all.any((r) => r.batch.receivedAt == null))
                ChoiceChip(
                    key: const ValueKey('inventory-year-unknown'),
                    label: const Text('未填写'),
                    selected: _unknownReceived,
                    onSelected: (v) => setState(() {
                          _unknownReceived = v;
                          _receivedYear = null;
                        })),
            ]);
        final rows = baseRows
            .where((r) => _unknownReceived
                ? r.batch.receivedAt == null
                : _receivedYear == null ||
                    r.batch.receivedAt?.year == _receivedYear)
            .where((r) => _columnFilters.entries.every(
                (filter) => filter.value.contains(_display(r, filter.key))))
            .toList();
        if (_sort != null) rows.sort(_compare);
        if (s.hasData &&
            _selected != null &&
            !rows.any((r) => r.batch.id == _selected)) {
          _selected = null;
          _freezeDraft = null;
          _error = null;
          widget.task?.inventorySelectedBatch = null;
        }
        final selected = rows.where((r) => r.batch.id == _selected).firstOrNull;
        final products = {for (final r in all) r.product.code: r.product.name};
        final codes = products.keys.toList()..sort();
        void chooseProduct(String? code) => setState(() {
              _productCode = code == _productCode ? null : code;
              _selected = null;
              widget.task?.inventoryProductCode = _productCode;
              widget.task?.inventorySelectedBatch = null;
            });
        return LayoutBuilder(
            builder: (context, c) => Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: LayoutBuilder(builder: (context, bounds) {
                                const title = Text('成品库存',
                                    style: TextStyle(
                                        fontSize: 24,
                                        fontWeight: FontWeight.w700));
                                final search = TextField(
                                    key: const ValueKey(
                                        'desktop-inventory-search'),
                                    controller: _search,
                                    onChanged: (v) => setState(() {
                                          _query = v.trim();
                                          _selected = null;
                                          _freezeDraft = null;
                                          widget.task?.inventorySelectedBatch =
                                              null;
                                          widget.task?.inventoryQuery = _query;
                                        }),
                                    decoration: const InputDecoration(
                                        hintText: '产品码、品名、批号、日期、库位、备注',
                                        prefixIcon: Icon(Icons.search),
                                        isDense: true));
                                final states = SegmentedButton<String>(
                                    key: const ValueKey(
                                        'desktop-inventory-stock-filter'),
                                    showSelectedIcon: false,
                                    style: const ButtonStyle(
                                        visualDensity: VisualDensity.compact),
                                    segments: [
                                      for (final f in [
                                        '全部',
                                        '有库存',
                                        '无可用',
                                        '冻结'
                                      ])
                                        ButtonSegment(value: f, label: Text(f))
                                    ],
                                    selected: {_filter},
                                    onSelectionChanged: (v) => setState(() {
                                          _filter = v.first;
                                          _selected = null;
                                          _freezeDraft = null;
                                          widget.task?.inventorySelectedBatch =
                                              null;
                                          widget.task?.inventoryStockFilter =
                                              _filter;
                                        }));
                                final stocktake = IconButton(
                                    key: const ValueKey(
                                        'desktop-inventory-stocktake'),
                                    tooltip: '库存盘点',
                                    onPressed: () => showDialog<void>(
                                        context: context,
                                        builder: (ctx) => Dialog(
                                            child: SizedBox(
                                                width: 1040,
                                                height: MediaQuery.sizeOf(ctx)
                                                            .height >
                                                        780
                                                    ? 700
                                                    : MediaQuery.sizeOf(ctx)
                                                            .height -
                                                        80,
                                                child: DesktopStocktake(
                                                    database:
                                                        widget.database)))),
                                    icon:
                                        const Icon(Icons.fact_check_outlined));
                                final resetLayout = IconButton(
                                    key: const ValueKey(
                                        'inventory-reset-layout'),
                                    tooltip: '恢复默认列布局',
                                    onPressed: _resetLayout,
                                    icon:
                                        const Icon(Icons.view_column_outlined));
                                final resetSort = IconButton(
                                    key: const ValueKey('inventory-reset-sort'),
                                    tooltip: '恢复默认排序（保留筛选）',
                                    onPressed: () => setState(() {
                                          _sort = null;
                                          _ascending = true;
                                        }),
                                    icon: const Icon(Icons.sort));
                                final refresh = IconButton(
                                    tooltip: '刷新库存',
                                    onPressed: () => setState(_load),
                                    icon: const Icon(Icons.refresh));
                                final dates = DesktopDateControl(
                                    key: const ValueKey(
                                        'desktop-inventory-dates'),
                                    value: _range,
                                    label: '库存日期',
                                    onChanged: (r) => setState(() {
                                          _range = r;
                                          _selected = null;
                                          _freezeDraft = null;
                                          widget.task?.inventorySelectedBatch =
                                              null;
                                          widget.task?.inventoryRange = r;
                                          _load();
                                        }));
                                if (bounds.maxWidth >= 1040) {
                                  return Row(children: [
                                    title,
                                    const SizedBox(width: 16),
                                    Expanded(child: search),
                                    const SizedBox(width: 16),
                                    states,
                                    const SizedBox(width: 16),
                                    dates,
                                    const SizedBox(width: 8),
                                    stocktake,
                                    resetLayout,
                                    if (_sort != null) resetSort,
                                    refresh
                                  ]);
                                }
                                return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Row(children: [
                                        title,
                                        const SizedBox(width: 16),
                                        Expanded(child: search),
                                        stocktake,
                                        resetLayout,
                                        if (_sort != null) resetSort,
                                        refresh
                                      ]),
                                      const SizedBox(height: 8),
                                      Wrap(
                                          spacing: 16,
                                          runSpacing: 8,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [states, dates])
                                    ]);
                              }))),
                      if (codes.isNotEmpty)
                        Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: SizedBox(
                                height: 40 *
                                    MediaQuery.textScalerOf(context).scale(14) /
                                    14,
                                child: ListView(
                                    key: const ValueKey(
                                        'inventory-product-tags'),
                                    scrollDirection: Axis.horizontal,
                                    children: [
                                      ChoiceChip(
                                          key: const ValueKey(
                                              'inventory-product-tag-all'),
                                          label: const Text('全部产品'),
                                          selected: _productCode == null,
                                          showCheckmark: false,
                                          onSelected: (_) =>
                                              chooseProduct(null)),
                                      for (final code in codes)
                                        Padding(
                                            padding:
                                                const EdgeInsets.only(left: 8),
                                            child: Tooltip(
                                                message: products[code]!,
                                                child: ChoiceChip(
                                                    key: ValueKey(
                                                        'inventory-product-tag-$code'),
                                                    label: Text(code),
                                                    selected:
                                                        _productCode == code,
                                                    showCheckmark: false,
                                                    onSelected: (_) =>
                                                        chooseProduct(code))))
                                    ]))),
                      const SizedBox(height: 12),
                      Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: LayoutBuilder(builder: (context, bounds) {
                                final total = Text(
                                    '总库存 ${all.fold<int>(0, (n, r) => n + r.totalPieces)} 件',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium);
                                final filtered = Text(
                                    '筛选 ${rows.length} 批 · ${rows.fold<int>(0, (n, r) => n + r.totalPieces)} 件 · 含占用和冻结',
                                    style:
                                        Theme.of(context).textTheme.bodySmall);
                                if (bounds.maxWidth >= 1100) {
                                  return Row(children: [
                                    Expanded(child: total),
                                    filtered,
                                    const SizedBox(width: 16),
                                    Flexible(child: yearsPicker())
                                  ]);
                                }
                                return Wrap(
                                    spacing: 20,
                                    runSpacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [total, yearsPicker(), filtered]);
                              }))),
                      if (_range != null)
                        Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: FutureBuilder<int>(
                                future: StockDao(widget.database)
                                    .totalInventoryPiecesAt(DateTime(
                                        _range!.end.year,
                                        _range!.end.month,
                                        _range!.end.day,
                                        23,
                                        59,
                                        59)),
                                builder: (context, s) => Text(
                                    '历史实物快照 ${desktopDate(_range!.end)} 日末：${s.data ?? '…'} 件'))),
                      const SizedBox(height: 12),
                      if (_columnFilters.isNotEmpty)
                        Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  for (final filter in _columnFilters.entries)
                                    InputChip(
                                        label: Text(
                                            '${filter.key.label}：${filter.value.length}项'),
                                        onDeleted: () => setState(() =>
                                            _columnFilters.remove(filter.key))),
                                  TextButton(
                                      onPressed: () =>
                                          setState(_columnFilters.clear),
                                      child: const Text('清除列筛选')),
                                ])),
                      if (_historical)
                        const Padding(
                            padding: EdgeInsets.only(bottom: 8),
                            child: Text('历史占用与冻结未记录；仅显示当时实物库存')),
                      Expanded(
                          child: selected != null && c.maxWidth < 900
                              ? _context(selected)
                              : Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                      Expanded(
                                          child: _table(rows, baseRows, s)),
                                      if (selected != null) ...[
                                        const SizedBox(width: 16),
                                        SizedBox(
                                            width: 340,
                                            child: _context(selected)),
                                      ],
                                    ])),
                    ])));
      });
}
