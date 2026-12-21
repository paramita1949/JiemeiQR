import 'desktop_stocktake.dart';
import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'package:qrscan_windows/data/location_photos.dart';
import 'package:qrscan_windows/shared/widgets/location_photos.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'desktop_dates.dart';
import 'desktop_workspaces.dart';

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
  String _query = '', _filter = '全部';
  int? _selected;
  String? _productCode;
  DateTimeRange? _range;
  String? _error;
  bool _saving = false;
  @override
  void initState() {
    super.initState();
    _range = widget.task?.inventoryRange;
    _filter = widget.task?.inventoryStockFilter ?? '全部';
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
                          child: Text('批次与库位',
                              style: TextStyle(fontWeight: FontWeight.w600))),
                      IconButton(
                          tooltip: '关闭批号详情',
                          onPressed: () => setState(() => _selected = null),
                          icon: const Icon(Icons.close, size: 18))
                    ]),
                    BatchIdentity(
                        database: widget.database,
                        code: r.product.code,
                        batch: r.batch.actualBatch,
                        date: r.batch.dateBatch,
                        name: r.product.name),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, runSpacing: 6, children: [
                      _fact('总件数', '${r.totalPieces} 件'),
                      _fact('实物', '${r.currentBoxes} 箱'),
                      _fact('每箱', '${r.product.piecesPerBox} 件'),
                      _fact('每板', '${r.batch.boxesPerBoard} 箱'),
                      _fact(
                          '整板 / 零散',
                          r.batch.boxesPerBoard > 0
                              ? '${r.currentBoxes ~/ r.batch.boxesPerBoard} 板 / ${r.currentBoxes % r.batch.boxesPerBoard} 箱'
                              : '未设置'),
                      if (!_historical)
                        _fact('占用 / 冻结',
                            '${r.reservedBoxes} / ${r.frozenBoxes} 箱'),
                      if (!_historical)
                        _fact('可用', '${r.availableBoxes} 箱', accent: true),
                    ]),
                    if (_historical)
                      const Padding(
                          padding: EdgeInsets.only(top: 6),
                          child: Text('历史占用与冻结未记录；仅显示当时实物库存')),
                    const SizedBox(height: 10),
                    Text(
                        '库位  ${r.batch.location?.trim().isNotEmpty == true ? r.batch.location : '未填写'}',
                        key: ValueKey('inventory-location-${r.batch.id}'),
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    if (r.batch.remark?.trim().isNotEmpty == true)
                      Text('成品备注：${r.batch.remark}'),
                    LocationPhotos(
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
                        initialValue: r.frozenBoxes.toString(),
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
  Widget _fact(String label, String value, {bool accent = false}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
          color: accent
              ? Theme.of(context).colorScheme.primaryContainer
              : Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(8)),
      child: Text('$label  $value',
          style: TextStyle(
              fontWeight: accent ? FontWeight.w700 : FontWeight.w500,
              color: accent ? Theme.of(context).colorScheme.primary : null)));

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

  Widget _movements(int batchId) =>
      FutureBuilder<List<(StockMovement, Order?)>>(
          future: _movementRows(batchId),
          builder: (context, s) =>
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('历史库存 / 订单流水',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                if (s.hasError) const Text('流水读取失败'),
                for (final (m, order) in s.data ?? <(StockMovement, Order?)>[])
                  Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Text(
                          m.type == StockMovementType.orderOut && order != null
                              ? '${desktopDate(m.movementDate)} · ${order.waybillNo} · ${order.merchantName} · ${m.boxes} 箱'
                              : '${desktopDate(m.movementDate)} · ${_movementTitle(m.type)} · ${m.boxes} 箱',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis))
              ]));
  @override
  Widget build(BuildContext context) => FutureBuilder<List<InventoryDetailRow>>(
      future: _rows,
      builder: (context, s) {
        final colors = Theme.of(context).colorScheme,
            all = s.data ?? <InventoryDetailRow>[];
        final rows = all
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
                                        hintText: '产品号、批号、库位、备注',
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
                              child: Row(children: [
                                Expanded(
                                    child: Text(
                                        '总库存 ${all.fold<int>(0, (n, r) => n + r.totalPieces)} 件',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium)),
                                Text(
                                    '筛选 ${rows.length} 批 · ${rows.fold<int>(0, (n, r) => n + r.totalPieces)} 件 · 含占用和冻结',
                                    style:
                                        Theme.of(context).textTheme.bodySmall),
                              ]))),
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
                      Expanded(
                          child: selected != null && c.maxWidth < 900
                              ? _context(selected)
                              : Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                      Expanded(
                                          child: Card(
                                              margin: EdgeInsets.zero,
                                              child: Column(children: [
                                                Container(
                                                    constraints:
                                                        const BoxConstraints(
                                                            minHeight: 40),
                                                    padding: const EdgeInsets
                                                        .symmetric(vertical: 8),
                                                    color: colors
                                                        .surfaceContainerLow,
                                                    child: Row(children: [
                                                      cell(
                                                          const Text(
                                                              '产品码 / 批号 / 日期'),
                                                          5),
                                                      cell(const Text('总数'), 2,
                                                          number: true),
                                                      cell(const Text('实物箱'), 2,
                                                          number: true),
                                                      cell(
                                                          const Text('占用 / 冻结'),
                                                          3,
                                                          number: true),
                                                      cell(const Text('可用箱'), 2,
                                                          number: true),
                                                      if (c.maxWidth > 1000)
                                                        cell(
                                                            const Text(
                                                                '库位 / 备注'),
                                                            4)
                                                    ])),
                                                Expanded(
                                                    child: s.hasError
                                                        ? Center(
                                                            child: TextButton(
                                                                onPressed: () =>
                                                                    setState(
                                                                        _load),
                                                                child: const Text(
                                                                    '库存读取失败，重试')))
                                                        : !s.hasData
                                                            ? const Center(
                                                                child:
                                                                    CircularProgressIndicator())
                                                            : ListView.builder(
                                                                key: const ValueKey(
                                                                    'desktop-inventory-rows'),
                                                                itemExtent: 98 *
                                                                    MediaQuery.textScalerOf(
                                                                            context)
                                                                        .scale(
                                                                            16) /
                                                                    16,
                                                                itemCount:
                                                                    rows.length,
                                                                itemBuilder:
                                                                    (context,
                                                                        i) {
                                                                  final r =
                                                                      rows[i];
                                                                  return Material(
                                                                      color: r.batch.id ==
                                                                              _selected
                                                                          ? colors
                                                                              .primaryContainer
                                                                          : colors
                                                                              .surface,
                                                                      child: InkWell(
                                                                          key: ValueKey('desktop-inventory-${r.batch.id}'),
                                                                          onTap: () => setState(() {
                                                                                _selected = r.batch.id;
                                                                                _freezeDraft = null;
                                                                                widget.task?.inventorySelectedBatch = r.batch.id;
                                                                              }),
                                                                          child: Row(children: [
                                                                            cell(BatchIdentity(database: widget.database, code: r.product.code, batch: r.batch.actualBatch, date: r.batch.dateBatch, name: r.product.name, identityKey: r.batch.id.toString()),
                                                                                5),
                                                                            cell(Text('${r.totalPieces}', style: TextStyle(color: colors.primary, fontWeight: FontWeight.w600)),
                                                                                2,
                                                                                number: true),
                                                                            cell(Text('${r.currentBoxes}'),
                                                                                2,
                                                                                number: true),
                                                                            cell(Text(_historical ? '—' : '${r.reservedBoxes} / ${r.frozenBoxes}'),
                                                                                3,
                                                                                number: true),
                                                                            cell(Text(_historical ? '—' : '${r.availableBoxes}'),
                                                                                2,
                                                                                number: true),
                                                                            if (c.maxWidth >
                                                                                1000)
                                                                              cell(
                                                                                  Row(children: [
                                                                                    Expanded(child: Tooltip(message: '库位：${r.batch.location?.trim().isNotEmpty == true ? r.batch.location : '未填写'}${r.batch.remark?.trim().isNotEmpty == true ? '\n备注：${r.batch.remark}' : ''}', child: Text(r.batch.location?.trim().isNotEmpty == true ? r.batch.location! : '未填写', maxLines: 2, overflow: TextOverflow.ellipsis))),
                                                                                    if (decodeLocationPhotos(r.batch.locationImages).isNotEmpty)
                                                                                      IconButton(
                                                                                          key: ValueKey('inventory-location-photos-${r.batch.id}'),
                                                                                          tooltip: '查看库位照片（${decodeLocationPhotos(r.batch.locationImages).length}）',
                                                                                          visualDensity: VisualDensity.compact,
                                                                                          onPressed: () => setState(() {
                                                                                                _selected = r.batch.id;
                                                                                                _freezeDraft = null;
                                                                                                widget.task?.inventorySelectedBatch = r.batch.id;
                                                                                              }),
                                                                                          icon: const Icon(Icons.photo_library_outlined, size: 18))
                                                                                  ]),
                                                                                  4),
                                                                          ])));
                                                                })),
                                              ]))),
                                      if (selected != null &&
                                          c.maxWidth >= 900) ...[
                                        const SizedBox(width: 16),
                                        SizedBox(
                                            width: 340,
                                            child: _context(selected))
                                      ],
                                    ])),
                    ])));
      });
}
