import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'desktop_line_table.dart';
import 'desktop_dates.dart';
import 'desktop_workspaces.dart';
import 'desktop_header_editor.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/order_dao.dart';
import 'package:qrscan_flutter/data/daos/product_dao.dart';
import 'package:qrscan_flutter/data/daos/stock_dao.dart';
import 'package:qrscan_flutter/features/orders/order_completion_service.dart';

String nativeOrderStatus(OrderStatus s) => switch (s) {
      OrderStatus.pending => '待拣货',
      OrderStatus.picked => '已拣货',
      OrderStatus.done => '已出库'
    };

/// Desktop-only object panel. No mobile Scaffold, pop route, or second database.
class DesktopOrderDetail extends StatefulWidget {
  const DesktopOrderDetail(
      {super.key,
      required this.database,
      required this.orderId,
      required this.onFinished,
      this.onOpenBatch,
      this.task});
  final DesktopTaskContext? task;
  final ValueChanged<int>? onOpenBatch;
  final AppDatabase database;
  final int orderId;
  final ValueChanged<bool> onFinished;
  @override
  State<DesktopOrderDetail> createState() => _DesktopOrderDetailState();
}

class _DesktopOrderDetailState extends State<DesktopOrderDetail> {
  late Future<(OrderDetail, List<InventoryDetailRow>)> _future;
  int? _batchId;
  bool _busy = false;
  bool _editingHeader = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _future = _load();
    _editingHeader =
        widget.task?.drafts.containsKey('order-header-${widget.orderId}') ??
            false;
  }

  @override
  void didUpdateWidget(DesktopOrderDetail old) {
    super.didUpdateWidget(old);
    if (old.database != widget.database || old.orderId != widget.orderId) {
      _batchId = null;
      _future = _load();
    }
  }

  Future<(OrderDetail, List<InventoryDetailRow>)> _load() async {
    final detail = await OrderDao(widget.database).orderDetail(widget.orderId),
        stock = StockDao(widget.database);
    final rows = <InventoryDetailRow>[];
    for (final line in detail.lines) {
      if (rows.any((r) => r.batch.id == line.batch.id)) continue;
      final reserved = await widget.database
          .customSelect('''SELECT COALESCE(SUM(i.boxes),0) AS n FROM order_items i
        JOIN orders o ON o.id=i.order_id WHERE i.batch_id=? AND o.status!=?''',
              variables: [
            Variable.withInt(line.batch.id),
            Variable.withInt(OrderStatus.done.index)
          ]).getSingle();
      rows.add(InventoryDetailRow(
          product: line.product,
          batch: line.batch,
          currentBoxes: await stock.currentBoxesForBatch(line.batch.id),
          frozenBoxes: line.batch.frozenBoxes,
          reservedBoxes: reserved.read<int>('n')));
    }
    return (detail, rows);
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _future = _load();
      });
    }
  }

  Future<void> _run(Future<void> Function() action,
      {bool refresh = true}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted && refresh) _reload();
    } on InsufficientStockException {
      if (mounted) setState(() => _error = '库存不足，无法完成或保存；本次事务未提交');
    } catch (_) {
      if (mounted) setState(() => _error = '操作失败，请刷新后重试；没有跳离当前运单');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
          context: context,
          builder: (context) =>
              AlertDialog(title: Text(title), content: Text(body), actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(action))
              ])) ??
      false;
  @override
  Widget build(BuildContext context) =>
      FutureBuilder<(OrderDetail, List<InventoryDetailRow>)>(
          future: _future,
          builder: (context, s) {
            if (s.hasError) {
              return Center(
                  child: TextButton.icon(
                      onPressed: _reload,
                      icon: const Icon(Icons.refresh),
                      label: const Text('运单读取失败，点击重试')));
            }
            if (!s.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final (detail, stocks) = s.data!;
            final selected =
                stocks.where((r) => r.batch.id == _batchId).firstOrNull ??
                    stocks.firstOrNull;
            return LayoutBuilder(builder: (context, c) {
              final wide = c.maxWidth >= 1000 && c.maxHeight >= 620;
              final content = _content(detail,
                  compactStock: wide || c.maxHeight < 380
                      ? null
                      : _compactStock(selected),
                  tight: c.maxHeight < 380,
                  dense: c.maxHeight < 560);
              return Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: content),
                        if (wide) ...[
                          const SizedBox(width: 16),
                          SizedBox(
                              width: 248,
                              child: Align(
                                  alignment: Alignment.topCenter,
                                  child: _stock(selected)))
                        ],
                      ]));
            });
          });
  Widget _content(OrderDetail d,
      {Widget? compactStock, bool dense = false, bool tight = false}) {
    final colors = Theme.of(context).colorScheme, o = d.order;
    return Container(
        decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.outlineVariant)),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_editingHeader)
            DesktopOrderHeaderEditor(
                key: ValueKey('desktop-order-header-${o.id}'),
                database: widget.database,
                order: o,
                task: widget.task,
                onSaved: () {
                  setState(() => _editingHeader = false);
                  _reload();
                },
                onCancel: () => setState(() => _editingHeader = false))
          else
            Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: 16, vertical: dense ? 6 : 8),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!tight)
                        Text('运单 / ${_date(o.orderDate)}',
                            style: Theme.of(context).textTheme.bodySmall),
                      SizedBox(
                          height: tight
                              ? 0
                              : dense
                                  ? 4
                                  : 8),
                      Row(children: [
                        Expanded(
                            child: Text(o.waybillNo,
                                style: const TextStyle(
                                    fontSize: 20, fontWeight: FontWeight.w600),
                                overflow: TextOverflow.ellipsis)),
                        Chip(
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            label: Text(nativeOrderStatus(o.status)),
                            avatar: Icon(
                                o.status == OrderStatus.done
                                    ? Icons.check_circle_outline
                                    : Icons.schedule,
                                size: 16))
                      ]),
                      SizedBox(
                          height: tight
                              ? 0
                              : dense
                                  ? 4
                                  : 12),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        FilledButton.icon(
                            onPressed: _busy
                                ? null
                                : () async {
                                    setState(() => _editingHeader = true);
                                  },
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            label: const Text('编辑订单')),
                        if (o.status != OrderStatus.done)
                          OutlinedButton.icon(
                              onPressed: _busy || d.lines.isEmpty
                                  ? null
                                  : () async {
                                      if (await _confirm(
                                              '确认完成',
                                              '完成后扣减对应批号库存，保留当前运单工作区。',
                                              '确认完成') &&
                                          mounted) {
                                        await _run(() async {
                                          await OrderCompletionService(
                                                  widget.database)
                                              .complete(widget.orderId);
                                          if (mounted) widget.onFinished(false);
                                        });
                                      }
                                    },
                              icon: const Icon(Icons.task_alt, size: 18),
                              label: const Text('完成')),
                        IconButton(
                            tooltip: '删除订单',
                            onPressed: _busy
                                ? null
                                : () async {
                                    if (await _confirm(
                                            '删除订单',
                                            '确认删除当前运单及其明细？相关出库流水将按原规则撤销。',
                                            '删除') &&
                                        mounted) {
                                      await _run(() async {
                                        await OrderDao(widget.database)
                                            .deleteOrder(widget.orderId);
                                        if (mounted) widget.onFinished(true);
                                      }, refresh: false);
                                    }
                                  },
                            icon: const Icon(Icons.delete_outline, size: 18)),
                        IconButton(
                            tooltip: '刷新当前运单',
                            onPressed: _busy ? null : _reload,
                            icon: const Icon(Icons.refresh, size: 18)),
                      ]),
                    ])),
          const Divider(height: 1),
          if (dense)
            Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Tooltip(
                    message: o.remark ?? '无备注',
                    child: Text('${o.merchantName} · ${_date(o.orderDate)}',
                        maxLines: 1, overflow: TextOverflow.ellipsis)))
          else
            Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Column(children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(flex: 2, child: _field('商家', o.merchantName)),
                    const SizedBox(width: 16),
                    Expanded(child: _field('运单日期', _date(o.orderDate))),
                    const SizedBox(width: 16),
                    Expanded(child: _field('扫码枪', o.scannerGun ?? '未指定'))
                  ]),
                  const SizedBox(height: 8),
                  Align(
                      alignment: Alignment.centerLeft,
                      child: Tooltip(
                          message: o.remark ?? '无备注',
                          child: Text('备注：${o.remark ?? '无备注'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12)))),
                ])),
          if (compactStock != null) compactStock,
          if (_error != null)
            Padding(
                padding: const EdgeInsets.all(16),
                child: Semantics(
                    liveRegion: true,
                    child:
                        Text(_error!, style: TextStyle(color: colors.error)))),
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                const Expanded(
                    child: Text('商品明细',
                        style: TextStyle(fontWeight: FontWeight.w600))),
                if (o.status != OrderStatus.done)
                  TextButton.icon(
                      onPressed: _busy ? null : () => _addLine(d),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('新增产品'))
              ])),
          Expanded(
              child: DesktopLineTable(
                  key: const ValueKey('desktop-line-table'),
                  detail: d,
                  selectedBatch: _batchId,
                  busy: _busy,
                  onSelect: (id) => setState(() => _batchId = id),
                  onPicked: (l, v) => _run(() => OrderDao(widget.database)
                      .updateOrderItemPicked(itemId: l.item.id, isPicked: v)),
                  onEdit: _editLine)),
          Padding(
              padding: EdgeInsets.all(dense ? 4 : 16),
              child: Container(
                  padding: EdgeInsets.all(dense ? 4 : 12),
                  color: colors.surfaceContainerLow,
                  child: Row(children: [
                    const Expanded(child: Text('商品件数合计')),
                    Text(
                        '${d.lines.fold<int>(0, (n, l) => n + l.item.boxes * l.item.piecesPerBox)} 件',
                        style: const TextStyle(fontWeight: FontWeight.w600))
                  ]))),
        ]));
  }

  Widget _field(String label, String value) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 4),
        Tooltip(
            message: value,
            child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis))
      ]);
  Widget _compactStock(InventoryDetailRow? r) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Row(children: [
        const Icon(Icons.inventory_2_outlined, size: 16),
        const SizedBox(width: 8),
        Expanded(
            child: Text(
                r == null
                    ? '选择商品查看库存'
                    : '总数 ${r.totalPieces} · 可用 ${r.availableBoxes} 箱 · 冻结 ${r.frozenBoxes} 箱',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12))),
        TextButton(
            onPressed: widget.onOpenBatch != null && r != null
                ? () => widget.onOpenBatch!(r.batch.id)
                : () => showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                            title: const Text('批号库存'),
                            content: SizedBox(width: 320, child: _stock(r)),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(context),
                                  child: const Text('关闭'))
                            ])),
            child: const Text('库存详情'))
      ]));
  Widget _stock(InventoryDetailRow? r) => Card(
      margin: EdgeInsets.zero,
      child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(Icons.inventory_2_outlined,
                      size: 18, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 8),
                  const Expanded(
                      child: Text('选中批号库存',
                          style: TextStyle(fontWeight: FontWeight.w600)))
                ]),
                const SizedBox(height: 16),
                if (r == null)
                  const Text('选择商品明细查看批号上下文')
                else ...[
                  Text(r.product.name),
                  const SizedBox(height: 4),
                  Text('${r.batch.actualBatch} / ${r.batch.dateBatch}',
                      style: const TextStyle(fontSize: 12)),
                  const SizedBox(height: 12),
                  if (widget.onOpenBatch != null)
                    OutlinedButton.icon(
                        onPressed: () => widget.onOpenBatch!(r.batch.id),
                        icon: const Icon(Icons.open_in_new, size: 18),
                        label: const Text('关联库存台账')),
                  _stockRow('总数', r.totalPieces.toString()),
                  _stockRow('实物箱数', r.currentBoxes.toString()),
                  _stockRow('占用 / 冻结', '${r.reservedBoxes} / ${r.frozenBoxes}'),
                  _stockRow('可用箱数', r.availableBoxes.toString()),
                  _stockRow('库位', r.batch.location ?? '未填写'),
                  const SizedBox(height: 12),
                  Text('基础资料备注：${r.batch.remark ?? '无'}'),
                  const SizedBox(height: 12),
                  const Text('总数包含占用和冻结，数量单位不变。',
                      style: TextStyle(fontSize: 12)),
                ]
              ])));
  Widget _stockRow(String a, String b) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(children: [
        Expanded(child: Text(a, style: const TextStyle(fontSize: 12))),
        Flexible(
            child: Text(b, style: const TextStyle(fontWeight: FontWeight.w600)))
      ]));
  Future<void> _editLine(OrderDetailLine line) async {
    final count = TextEditingController(
        text: (line.item.boxes * line.item.piecesPerBox).toString());
    String? error;
    await showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, local) => AlertDialog(
                    title: const Text('编辑商品数量'),
                    content: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('${line.product.name} / ${line.batch.actualBatch}'),
                      const SizedBox(height: 12),
                      TextField(
                          controller: count,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: '件数')),
                      Text('每箱 ${line.item.piecesPerBox} 件，整箱录入'),
                      if (error != null) Text(error!)
                    ]),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: () async {
                            final pieces = int.tryParse(count.text);
                            if (pieces == null ||
                                pieces <= 0 ||
                                pieces % line.item.piecesPerBox != 0) {
                              local(() => error = '件数必须是每箱件数的正整数倍');
                              return;
                            }
                            try {
                              await OrderDao(widget.database).updateOrderItem(
                                  itemId: line.item.id,
                                  batchId: line.batch.id,
                                  boxes: pieces ~/ line.item.piecesPerBox,
                                  boxesPerBoard: line.item.boxesPerBoard,
                                  piecesPerBox: line.item.piecesPerBox);
                              if (context.mounted) Navigator.pop(context);
                              if (mounted) _reload();
                            } catch (_) {
                              if (context.mounted) {
                                local(() => error = '数量无效或库存不足，未保存');
                              }
                            }
                          },
                          child: const Text('保存数量'))
                    ])));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    count.dispose();
  }

  Future<void> _addLine(OrderDetail d) async {
    final products = await ProductDao(widget.database).allProducts();
    if (!mounted) return;
    if (products.isEmpty) {
      setState(() => _error = '暂无产品，请先录入基础资料');
      return;
    }
    final entries = <InventoryDetailRow>[];
    for (final p in products) {
      final batches = await ProductDao(widget.database)
          .availableBatchesForProduct(p.id, excludeOrderId: widget.orderId);
      for (final b in batches) {
        if (d.lines.any((l) => l.batch.id == b.batch.id)) continue;
        entries.add(InventoryDetailRow(
            product: p,
            batch: b.batch,
            currentBoxes: b.currentBoxes,
            frozenBoxes: b.frozenBoxes,
            reservedBoxes: b.reservedBoxes));
      }
    }
    if (!mounted) return;
    if (entries.isEmpty) {
      setState(() => _error = '没有可添加的批号，已有批号可直接编辑数量');
      return;
    }
    var chosen = entries.first;
    final count = TextEditingController();
    String? error;
    var saving = false;
    await showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, local) => AlertDialog(
                    title: const Text('新增产品'),
                    content: SizedBox(
                        width: 400,
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          DropdownButtonFormField<int>(
                              isExpanded: true,
                              initialValue: chosen.batch.id,
                              decoration:
                                  const InputDecoration(labelText: '产品 / 批号'),
                              items: [
                                for (final r in entries)
                                  DropdownMenuItem(
                                      value: r.batch.id,
                                      child: Text(
                                          '${r.product.name} / ${r.batch.actualBatch}',
                                          overflow: TextOverflow.ellipsis))
                              ],
                              onChanged: saving
                                  ? null
                                  : (id) => local(() => chosen = entries
                                      .firstWhere((r) => r.batch.id == id))),
                          const SizedBox(height: 12),
                          TextField(
                              controller: count,
                              keyboardType: TextInputType.number,
                              decoration:
                                  const InputDecoration(labelText: '件数')),
                          Text(
                              '每箱 ${chosen.product.piecesPerBox} 件 / 可用 ${chosen.availableBoxes} 箱'),
                          if (error != null) Text(error!)
                        ])),
                    actions: [
                      TextButton(
                          onPressed:
                              saving ? null : () => Navigator.pop(context),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: saving
                              ? null
                              : () async {
                                  final pieces = int.tryParse(count.text),
                                      unit = chosen.product.piecesPerBox;
                                  if (pieces == null ||
                                      pieces <= 0 ||
                                      pieces % unit != 0 ||
                                      pieces ~/ unit > chosen.availableBoxes) {
                                    local(() => error = '请输入整箱件数，且不得超过可用库存');
                                    return;
                                  }
                                  local(() => saving = true);
                                  try {
                                    await widget.database.transaction(() async {
                                      final fresh =
                                          await OrderDao(widget.database)
                                              .orderDetail(widget.orderId);
                                      if (fresh.order.status ==
                                              OrderStatus.done ||
                                          fresh.lines.any((l) =>
                                              l.batch.id == chosen.batch.id)) {
                                        throw StateError('运单已变化');
                                      }
                                      final available =
                                          await ProductDao(widget.database)
                                              .availableBatchesForProduct(
                                                  chosen.product.id,
                                                  excludeOrderId:
                                                      widget.orderId);
                                      if (!available.any((b) =>
                                          b.batch.id == chosen.batch.id &&
                                          b.availableBoxes >= pieces ~/ unit)) {
                                        throw StateError('库存已变化');
                                      }
                                      await OrderDao(widget.database)
                                          .addOrderItem(
                                              orderId: widget.orderId,
                                              productId: chosen.product.id,
                                              batchId: chosen.batch.id,
                                              boxes: pieces ~/ unit,
                                              boxesPerBoard:
                                                  chosen.batch.boxesPerBoard,
                                              piecesPerBox: unit);
                                    });
                                    if (context.mounted) Navigator.pop(context);
                                    if (mounted) _reload();
                                  } catch (_) {
                                    if (context.mounted) {
                                      local(() {
                                        saving = false;
                                        error = '库存或运单已变化，请重新选择';
                                      });
                                    }
                                  }
                                },
                          child: const Text('添加'))
                    ])));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    count.dispose();
  }
}

String _date(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

Future<int?> showDesktopOrderEditor(BuildContext context, AppDatabase db,
    {Order? order}) async {
  final number = TextEditingController(text: order?.waybillNo),
      merchant = TextEditingController(text: order?.merchantName),
      note = TextEditingController(text: order?.remark);
  var date = order?.orderDate ?? DateTime.now(), saving = false;
  String? error;
  final result = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
          builder: (context, local) => AlertDialog(
                  title: Text(order == null ? '新建运单' : '编辑订单信息'),
                  content: SizedBox(
                      width: 440,
                      child: SingleChildScrollView(
                          child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                            TextField(
                                controller: number,
                                autofocus: true,
                                decoration: const InputDecoration(
                                    labelText: '运单号（手动）')),
                            const SizedBox(height: 12),
                            TextField(
                                controller: merchant,
                                decoration:
                                    const InputDecoration(labelText: '商家')),
                            const SizedBox(height: 12),
                            DesktopDateControl(
                                value: DateTimeRange(
                                    start: desktopDay(date),
                                    end: desktopDay(date)),
                                label: '运单日期',
                                onChanged: (r) {
                                  if (r != null) local(() => date = r.start);
                                }),
                            const SizedBox(height: 12),
                            TextField(
                                controller: note,
                                maxLines: 2,
                                decoration:
                                    const InputDecoration(labelText: '备注')),
                            if (error != null)
                              Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: Semantics(
                                      liveRegion: true,
                                      child: Text(error!,
                                          style: TextStyle(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .error)))),
                          ]))),
                  actions: [
                    TextButton(
                        onPressed: saving ? null : () => Navigator.pop(context),
                        child: const Text('取消')),
                    FilledButton(
                        onPressed: saving
                            ? null
                            : () async {
                                if (number.text.trim().isEmpty ||
                                    merchant.text.trim().isEmpty) {
                                  local(() => error = '请填写运单号和商家');
                                  return;
                                }
                                local(() => saving = true);
                                try {
                                  final id = await db.transaction(() async {
                                    final dao = OrderDao(db);
                                    if (order == null) {
                                      return dao.createOrder(
                                          waybillNo: number.text.trim(),
                                          merchantName: merchant.text.trim(),
                                          orderDate: date,
                                          remark: note.text.trim());
                                    }
                                    await dao.updateOrderBasic(
                                        orderId: order.id,
                                        waybillNo: number.text.trim(),
                                        merchantName: merchant.text.trim(),
                                        orderDate: date,
                                        scannerGun: order.scannerGun);
                                    await (db.update(db.orders)
                                          ..where((t) => t.id.equals(order.id)))
                                        .write(OrdersCompanion(
                                            remark: Value(note.text.trim())));
                                    return order.id;
                                  });
                                  if (context.mounted) {
                                    Navigator.pop(context, id);
                                  }
                                } catch (_) {
                                  if (context.mounted) {
                                    local(() {
                                      saving = false;
                                      error = '运单号可能已存在或保存失败，请核对后重试';
                                    });
                                  }
                                }
                              },
                        child: Text(saving ? '保存中…' : '保存'))
                  ])));
  await Future<void>.delayed(const Duration(milliseconds: 200));
  number.dispose();
  merchant.dispose();
  note.dispose();
  return result;
}
