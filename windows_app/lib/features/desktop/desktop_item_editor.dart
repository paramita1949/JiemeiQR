import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'desktop_workspaces.dart';
import 'desktop_item_components.dart';
import 'package:qrscan_windows/shared/widgets/batch_identity.dart';

/// Searchable batch selection and quantity review live inside the order task.
class DesktopItemEditor extends StatefulWidget {
  const DesktopItemEditor(
      {super.key,
      required this.database,
      required this.detail,
      required this.onSaved,
      required this.onCancel,
      this.line,
      this.task,
      this.onOpenInventory});
  final AppDatabase database;
  final OrderDetail detail;
  final OrderDetailLine? line;
  final DesktopTaskContext? task;
  final VoidCallback onSaved, onCancel;
  final ValueChanged<int>? onOpenInventory;
  @override
  State<DesktopItemEditor> createState() => _DesktopItemEditorState();
}

class _DesktopItemEditorState extends State<DesktopItemEditor> {
  final _search = TextEditingController(), _pieces = TextEditingController();
  late Future<List<InventoryDetailRow>> _future;
  int? _chosen;
  bool _saving = false;
  String? _error;
  late int _generation;
  String get _key =>
      'item-editor-${widget.detail.order.id}-${widget.line?.item.id ?? 'new'}';
  @override
  void initState() {
    super.initState();
    _generation = widget.task?.databaseGeneration ?? 0;
    final raw = widget.task?.drafts[_key], draft = raw is Map ? raw : {};
    _chosen = draft['batch'] as int? ?? widget.line?.batch.id;
    _search.text = draft['search'] as String? ?? '';
    _pieces.text = draft['pieces'] as String? ??
        (widget.line == null
            ? ''
            : (widget.line!.item.boxes * widget.line!.item.piecesPerBox)
                .toString());
    _search.addListener(_remember);
    _pieces.addListener(_remember);
    _remember();
    _future = _load();
  }

  Future<List<InventoryDetailRow>> _load() async {
    final rows = <InventoryDetailRow>[];
    final dao = ProductDao(widget.database);
    if (widget.line != null) {
      final all = await StockDao(widget.database).inventoryDetailRows();
      return all.where((r) => r.batch.id == widget.line!.batch.id).toList();
    }
    for (final p in await dao.allProducts()) {
      for (final b in await dao.availableBatchesForProduct(p.id,
          excludeOrderId: widget.detail.order.id)) {
        if (widget.detail.lines.any((l) => l.batch.id == b.batch.id)) continue;
        rows.add(InventoryDetailRow(
            product: p,
            batch: b.batch,
            currentBoxes: b.currentBoxes,
            frozenBoxes: b.frozenBoxes,
            reservedBoxes: b.reservedBoxes));
      }
    }
    return rows;
  }

  void _remember() {
    if (widget.task?.databaseGeneration != _generation) return;
    widget.task?.drafts[_key] = {
      'batch': _chosen,
      'search': _search.text,
      'pieces': _pieces.text
    };
  }

  @override
  void dispose() {
    _search.dispose();
    _pieces.dispose();
    super.dispose();
  }

  Future<void> _save(InventoryDetailRow row) async {
    final unit = widget.line?.item.piecesPerBox ?? row.product.piecesPerBox,
        pieces = int.tryParse(_pieces.text);
    if (pieces == null || pieces <= 0 || pieces % unit != 0) {
      setState(() => _error = '件数须为每箱件数的正整数倍');
      return;
    }
    widget.task?.businessSaving = true;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (widget.line != null) {
        final l = widget.line!;
        await OrderDao(widget.database).updateOrderItem(
            itemId: l.item.id,
            batchId: l.batch.id,
            boxes: pieces ~/ unit,
            boxesPerBoard: l.item.boxesPerBoard,
            piecesPerBox: unit);
      } else {
        await widget.database.transaction(() async {
          final fresh = await OrderDao(widget.database)
              .orderDetail(widget.detail.order.id);
          if (fresh.order.status == OrderStatus.done ||
              fresh.lines.any((l) => l.batch.id == row.batch.id)) {
            throw StateError('运单已变化');
          }
          final available = await ProductDao(widget.database)
              .availableBatchesForProduct(row.product.id,
                  excludeOrderId: widget.detail.order.id);
          if (!available.any((b) =>
              b.batch.id == row.batch.id &&
              b.availableBoxes >= pieces ~/ unit)) {
            throw StateError('库存不足');
          }
          await OrderDao(widget.database).addOrderItem(
              orderId: widget.detail.order.id,
              productId: row.product.id,
              batchId: row.batch.id,
              boxes: pieces ~/ unit,
              boxesPerBoard: row.batch.boxesPerBoard,
              piecesPerBox: unit);
        });
      }
      widget.task?.drafts.remove(_key);
      if (mounted) widget.onSaved();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '数量无效、库存不足或运单已变化，未保存；输入仍保留';
        });
      }
    } finally {
      widget.task?.businessSaving = false;
    }
  }

  Widget _quantity(InventoryDetailRow row) => Card(
      margin: EdgeInsets.zero,
      child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(row.product.name,
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            BatchCodeText(
                database: widget.database,
                productCode: row.product.code,
                dateBatch: row.batch.dateBatch,
                batch: row.batch.actualBatch,
                suffix: ' / ${row.batch.dateBatch}'),
            const SizedBox(height: 16),
            Text('数量录入', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 16),
            TextField(
                key: const ValueKey('desktop-item-pieces'),
                controller: _pieces,
                enabled: !_saving,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: '件数', errorText: _error),
                onChanged: (_) => setState(() {})),
            const SizedBox(height: 8),
            Text(
                '每箱 ${widget.line?.item.piecesPerBox ?? row.product.piecesPerBox} 件 · 输入件数后换算箱数'),
            Text(
                '本次箱数：${(int.tryParse(_pieces.text) ?? 0) ~/ (widget.line?.item.piecesPerBox ?? row.product.piecesPerBox)} 箱'),
            const SizedBox(height: 16),
            Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                    key: const ValueKey('desktop-item-save'),
                    onPressed: _saving ? null : () => _save(row),
                    child: Text(_saving
                        ? '保存中…'
                        : widget.line == null
                            ? '添加商品'
                            : '保存数量'))),
            const SizedBox(height: 16),
            const SizedBox.shrink(),
          ])));
  Widget _editWorkspace(InventoryDetailRow row, double width) {
    final quantity = _quantity(row);
    final stock = DesktopItemStockComponent(
        row: row, onOpenInventory: widget.onOpenInventory);
    final change = DesktopItemChangeComponent(
        row: row,
        detail: widget.detail,
        line: widget.line,
        pieces: _pieces.text);
    final order = DesktopItemOrderComponent(
        detail: widget.detail,
        line: widget.line,
        selected: row,
        pieces: _pieces.text);
    Widget scroll(Widget child) =>
        SingleChildScrollView(primary: false, child: child);
    if (width >= 1120) {
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
            width: 400,
            child: scroll(Column(
                children: [quantity, const SizedBox(height: 12), change]))),
        const SizedBox(width: 16),
        SizedBox(width: 304, child: scroll(stock)),
        const SizedBox(width: 16),
        Expanded(child: scroll(order)),
      ]);
    }
    if (width >= 760) {
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
            width: 352,
            child: scroll(Column(
                children: [quantity, const SizedBox(height: 12), change]))),
        const SizedBox(width: 16),
        Expanded(
            child: scroll(
                Column(children: [stock, const SizedBox(height: 12), order]))),
      ]);
    }
    return scroll(Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(children: [
              quantity,
              const SizedBox(height: 12),
              change,
              const SizedBox(height: 12),
              stock,
              const SizedBox(height: 12),
              order
            ]))));
  }

  @override
  Widget build(BuildContext context) => Padding(
      key: const ValueKey('desktop-item-editor'),
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Card(
            margin: EdgeInsets.zero,
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                          '${widget.detail.order.waybillNo} · ${widget.line == null ? '选择产品批号' : '编辑商品数量'}',
                          style: Theme.of(context).textTheme.titleMedium),
                      if (widget.line == null)
                        SizedBox(
                            width: 280,
                            child: TextField(
                                key: const ValueKey('desktop-item-search'),
                                controller: _search,
                                decoration: const InputDecoration(
                                    labelText: '产品、批号、日期批号、库位',
                                    prefixIcon: Icon(Icons.search)),
                                onChanged: (_) => setState(() {}))),
                      TextButton(
                          onPressed: _saving
                              ? null
                              : () {
                                  widget.task?.drafts.remove(_key);
                                  widget.onCancel();
                                },
                          child: const Text('取消商品编辑')),
                    ]))),
        const SizedBox(height: 12),
        Expanded(
            child: FutureBuilder<List<InventoryDetailRow>>(
                future: _future,
                builder: (context, s) {
                  if (s.hasError) {
                    return Center(
                        child: TextButton(
                            onPressed: () => setState(() => _future = _load()),
                            child: const Text('候选批号读取失败，重试')));
                  }
                  if (!s.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final all = s.data!,
                      rows = all
                          .where((r) => [
                                r.product.code,
                                r.product.name,
                                r.batch.actualBatch,
                                r.batch.dateBatch,
                                r.batch.location ?? ''
                              ].join(' ').contains(_search.text.trim()))
                          .toList();
                  final chosen =
                      all.where((r) => r.batch.id == _chosen).firstOrNull;
                  return LayoutBuilder(builder: (context, c) {
                    final list = Card(
                        margin: EdgeInsets.zero,
                        child: Column(children: [
                          Padding(
                              padding: const EdgeInsets.all(12),
                              child:
                                  Text('${rows.length} 个可选批号 · 已在运单中的批号直接编辑')),
                          Expanded(
                              child: ListView.builder(
                                  primary: false,
                                  key:
                                      const ValueKey('desktop-item-candidates'),
                                  itemCount: rows.length,
                                  itemBuilder: (context, i) {
                                    final row = rows[i];
                                    return ListTile(
                                        key: ValueKey(
                                            'item-batch-${row.batch.id}'),
                                        selected: _chosen == row.batch.id,
                                        title: Text(
                                            '${row.product.code} · ${row.product.name}'),
                                        subtitle: BatchCodeText(
                                            database: widget.database,
                                            productCode: row.product.code,
                                            dateBatch: row.batch.dateBatch,
                                            batch: row.batch.actualBatch,
                                            suffix:
                                                ' / ${row.batch.dateBatch} · ${row.batch.location ?? '无库位'}'),
                                        trailing:
                                            Text('${row.availableBoxes} 箱'),
                                        onTap: _saving
                                            ? null
                                            : () => setState(() {
                                                  _chosen = row.batch.id;
                                                  _remember();
                                                }));
                                  }))
                        ]));
                    if (widget.line != null) {
                      final row = chosen ?? all.firstOrNull;
                      if (row == null) {
                        return const Center(child: Text('批号已不存在，取消编辑后刷新运单。'));
                      }
                      return _editWorkspace(row, c.maxWidth);
                    }
                    if (c.maxWidth < 700) {
                      return Column(children: [
                        Expanded(child: list),
                        if (chosen != null)
                          SizedBox(
                              height: 360,
                              child: SingleChildScrollView(
                                  primary: false,
                                  child: Column(children: [
                                    _quantity(chosen),
                                    const SizedBox(height: 12),
                                    DesktopItemChangeComponent(
                                        row: chosen,
                                        detail: widget.detail,
                                        line: null,
                                        pieces: _pieces.text),
                                    const SizedBox(height: 12),
                                    DesktopItemOrderComponent(
                                        detail: widget.detail,
                                        line: null,
                                        selected: chosen,
                                        pieces: _pieces.text)
                                  ])))
                      ]);
                    }
                    return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: list),
                          const SizedBox(width: 12),
                          SizedBox(
                              width: 320,
                              child: chosen == null
                                  ? const Card(
                                      child: Center(child: Text('选择批号后输入数量')))
                                  : SingleChildScrollView(
                                      primary: false,
                                      child: Column(children: [
                                        _quantity(chosen),
                                        const SizedBox(height: 12),
                                        DesktopItemChangeComponent(
                                            row: chosen,
                                            detail: widget.detail,
                                            line: null,
                                            pieces: _pieces.text),
                                        const SizedBox(height: 12),
                                        DesktopItemOrderComponent(
                                            detail: widget.detail,
                                            line: null,
                                            selected: chosen,
                                            pieces: _pieces.text)
                                      ])))
                        ]);
                  });
                })),
      ]));
}
