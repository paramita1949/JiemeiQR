import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'desktop_base_editor.dart';
import 'desktop_workspaces.dart';

class DesktopBaseWorkspace extends StatefulWidget {
  const DesktopBaseWorkspace(
      {super.key,
      required this.database,
      required this.task,
      required this.onOpenInventory,
      required this.onOpenOrders});
  final AppDatabase database;
  final DesktopTaskContext task;
  final ValueChanged<int> onOpenInventory, onOpenOrders;
  @override
  State<DesktopBaseWorkspace> createState() => _DesktopBaseWorkspaceState();
}

class _DesktopBaseWorkspaceState extends State<DesktopBaseWorkspace> {
  late Stream<(List<Product>, List<InventoryDetailRow>)> _rows;
  String _search = '';
  int _revision = 0;
  String? _error;
  String? _notice;
  int? get _product => widget.task.baseProductId;
  int? get _batch => widget.task.baseBatchId;
  @override
  void initState() {
    super.initState();
    _search = widget.task.baseQuery;
    if (widget.task.linkedBatchId != null &&
        !widget.task.drafts.keys.any((k) => k.startsWith('base-editor-'))) {
      widget.task.baseBatchId = widget.task.linkedBatchId;
    }
    _load();
  }

  void _load() {
    final db = widget.database;
    _rows = db
        .customSelect('SELECT 1', readsFrom: {
          db.products,
          db.batches,
          db.stockMovements,
        })
        .watch()
        .asyncMap((_) async => (
              await ProductDao(db).allProducts(),
              await StockDao(db).inventoryDetailRows(),
            ));
  }

  Future<bool> _leaveDraft() async {
    final keys = widget.task.drafts.keys
        .where((k) => k.startsWith('base-editor-'))
        .toList();
    if (keys.isEmpty) return true;
    final discard = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
                    title: const Text('切换资料前处理草稿'),
                    content: const Text('当前资料尚未保存，确认放弃本次资料输入？其他工作台和已保存业务数据不变。'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('保留')),
                      FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('放弃并切换'))
                    ])) ??
        false;
    if (discard) {
      for (final key in keys) {
        widget.task.drafts.remove(key);
      }
    }
    return discard;
  }

  Future<void> _choose({int? product, int? batch}) async {
    if (widget.task.businessSaving) return;
    if (!await _leaveDraft() || !mounted) return;
    setState(() {
      widget.task.baseProductId = product;
      widget.task.baseBatchId = batch;
      _revision++;
      _error = null;
    });
  }

  Future<void> _saved(int batch, bool same) async {
    final record = await (widget.database.select(widget.database.batches)
          ..where((b) => b.id.equals(batch)))
        .getSingle();
    if (!mounted) return;
    setState(() {
      if (_batch == null) {
        widget.task.baseProductId = same ? record.productId : null;
        widget.task.baseBatchId = null;
      } else {
        widget.task.baseBatchId = batch;
        widget.task.baseProductId = record.productId;
      }
      _revision++;
      _notice = '资料已保存';
      _load();
    });
  }

  Future<void> _delete(int id) async {
    if (widget.task.businessSaving) return;
    final confirmed = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
                    title: const Text('删除批号资料？'),
                    content: const Text('关联订单或库存流水的批号禁止删除。若无其他批号，产品会同时删除。'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('确认删除'))
                    ])) ??
        false;
    if (!confirmed || !mounted) return;
    try {
      await ProductDao(widget.database).deleteBatchWithRelations(id);
      if (mounted) {
        setState(() {
          widget.task.drafts.remove('base-editor-$id');
          widget.task.baseBatchId = null;
          widget.task.baseProductId = null;
          _revision++;
          _load();
        });
      }
    } on BatchDeleteBlockedException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = '删除失败，原资料保留，请刷新重试');
    }
  }

  Widget _metric(
          BuildContext context, String title, String value, String note) =>
      SizedBox(
          width: 224,
          child: Card(
              margin: EdgeInsets.zero,
              child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            style: Theme.of(context).textTheme.bodySmall),
                        const SizedBox(height: 8),
                        Text(value,
                            style: Theme.of(context).textTheme.titleLarge),
                        Text(note,
                            style: Theme.of(context).textTheme.bodySmall),
                      ]))));
  @override
  Widget build(BuildContext context) => StreamBuilder<
          (List<Product>, List<InventoryDetailRow>)>(
      stream: _rows,
      builder: (context, s) {
        if (s.hasError) {
          return Center(
              child: TextButton(
                  onPressed: () => setState(_load),
                  child: const Text('成品资料读取失败，重试')));
        }
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final (products, all) = s.data!;
        final selected = all.where((r) => r.batch.id == _batch).firstOrNull;
        final product = products.where((p) => p.id == _product).firstOrNull ??
            selected?.product;
        final rows = all
            .where((r) =>
                (_product == null || r.product.id == _product) &&
                [
                  r.product.code,
                  r.product.name,
                  r.batch.actualBatch,
                  r.batch.dateBatch,
                  r.batch.location ?? '',
                  r.batch.remark ?? ''
                ].join(' ').contains(_search))
            .toList();
        final catalog = products
            .where((p) => [p.code, p.name].join(' ').contains(_search))
            .toList();
        final entry = selected == null
            ? null
            : BaseInfoEntry(
                product: selected.product,
                batch: selected.batch,
                currentBoxes: selected.currentBoxes);
        return LayoutBuilder(builder: (context, c) {
          final wide = c.maxWidth >= 1100;
          final ledgerWidth =
              (c.maxWidth - 44 - (wide ? 260 : 0)) * (wide ? 4 / 9 : 4 / 10);
          final qtyWidth = MediaQuery.textScalerOf(context).scale(76);
          final twoColumns = ledgerWidth >= 180 + qtyWidth * 2;
          Widget quantity(String value, {Key? key}) => SizedBox(
              key: key,
              width: qtyWidth,
              child: Text(value, textAlign: TextAlign.right));
          return Padding(
              key: const ValueKey('desktop-base-workspace'),
              padding: const EdgeInsets.all(16),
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
                                  if (_notice != null)
                                    Text(_notice!,
                                        style: TextStyle(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary)),
                                  Text('成品资料',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge),
                                  SizedBox(
                                      width: 280,
                                      child: TextFormField(
                                          initialValue: _search,
                                          key: const ValueKey('base-search'),
                                          decoration: const InputDecoration(
                                              labelText: '产品、批号、库位、备注',
                                              prefixIcon: Icon(Icons.search)),
                                          onChanged: (v) => setState(() {
                                                _search = v.trim();
                                                widget.task.baseQuery = _search;
                                              }))),
                                  OutlinedButton.icon(
                                      key: const ValueKey('base-new-product'),
                                      onPressed: () => _choose(),
                                      icon: const Icon(Icons.add),
                                      label: const Text('新增产品')),
                                  OutlinedButton.icon(
                                      key: const ValueKey('base-new-batch'),
                                      onPressed: product == null
                                          ? null
                                          : () => _choose(product: product.id),
                                      icon: const Icon(Icons.playlist_add),
                                      label: const Text('新增批号')),
                                  IconButton(
                                      tooltip: '刷新资料',
                                      onPressed: () => setState(_load),
                                      icon: const Icon(Icons.refresh)),
                                ]))),
                    const SizedBox(height: 12),
                    Wrap(spacing: 12, runSpacing: 8, children: [
                      _metric(
                          context,
                          '筛选实物件数',
                          rows
                              .fold<int>(0, (n, r) => n + r.totalPieces)
                              .toString(),
                          '含占用和冻结'),
                      _metric(
                          context, '批号数量', rows.length.toString(), '当前产品与搜索范围'),
                      _metric(
                          context,
                          '冻结箱数',
                          rows
                              .fold<int>(0, (n, r) => n + r.frozenBoxes)
                              .toString(),
                          ''),
                    ]),
                    const SizedBox(height: 12),
                    if (_error != null)
                      Padding(
                          padding: const EdgeInsets.all(8),
                          child: Semantics(
                              liveRegion: true,
                              child: Text(_error!,
                                  style: TextStyle(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .error)))),
                    Expanded(
                        child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                          if (wide) ...[
                            SizedBox(
                                key: const ValueKey('base-product-catalog'),
                                width: 248,
                                child: Card(
                                    margin: EdgeInsets.zero,
                                    child: Column(children: [
                                      ListTile(
                                          title: const Text('产品目录'),
                                          subtitle:
                                              Text('${catalog.length} 个产品')),
                                      Expanded(
                                          child: ListView(
                                              primary: false,
                                              children: [
                                            ListTile(
                                                title: const Text('全部产品'),
                                                selected: _product == null,
                                                onTap: () => _choose()),
                                            for (final p in catalog)
                                              ListTile(
                                                  key: ValueKey(
                                                      'base-product-${p.id}'),
                                                  title: Text(p.code),
                                                  subtitle: Tooltip(
                                                      message: p.name,
                                                      child: Text(p.name,
                                                          maxLines: 3,
                                                          overflow: TextOverflow
                                                              .ellipsis)),
                                                  selected: _product == p.id,
                                                  onTap: () =>
                                                      _choose(product: p.id))
                                          ]))
                                    ]))),
                            const SizedBox(width: 12)
                          ],
                          Expanded(
                              flex: 4,
                              child: Card(
                                  margin: EdgeInsets.zero,
                                  child: Column(children: [
                                    Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Row(children: [
                                          Expanded(
                                              child: Text(
                                                  '批号台账 · ${rows.length} 条')),
                                          if (selected != null)
                                            IconButton(
                                                tooltip: '删除当前批号',
                                                onPressed: () =>
                                                    _delete(selected.batch.id),
                                                icon: const Icon(
                                                    Icons.delete_outline))
                                        ])),
                                    Container(
                                        height: 36,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .surfaceContainerLow,
                                        child: Row(children: [
                                          const Expanded(
                                              child: Padding(
                                                  padding:
                                                      EdgeInsets.only(left: 12),
                                                  child:
                                                      Text('产品 / 批号 / 日期批号'))),
                                          if (twoColumns) quantity('入库箱数'),
                                          quantity('实物件数'),
                                          const SizedBox(width: 16),
                                        ])),
                                    Expanded(
                                        child: ListView.builder(
                                            primary: false,
                                            key: const ValueKey(
                                                'base-batch-rows'),
                                            itemCount: rows.length,
                                            itemBuilder: (context, i) {
                                              final r = rows[i];
                                              return Material(
                                                  color: r.batch.id == _batch
                                                      ? Theme.of(context)
                                                          .colorScheme
                                                          .primaryContainer
                                                      : Theme.of(context)
                                                          .colorScheme
                                                          .surface,
                                                  child: ListTile(
                                                      key: ValueKey(
                                                          'base-batch-${r.batch.id}'),
                                                      title: BatchCodeText(
                                                          database:
                                                              widget.database,
                                                          productCode:
                                                              r.product.code,
                                                          dateBatch:
                                                              r.batch.dateBatch,
                                                          batch: r.batch
                                                              .actualBatch,
                                                          prefix:
                                                              '${r.product.code} · '),
                                                      subtitle: Text(
                                                          '${r.batch.dateBatch} · ${r.batch.location ?? '无库位'}'
                                                          '${twoColumns ? '' : ' · 入库 ${r.batch.initialBoxes} 箱'}'),
                                                      trailing: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            if (twoColumns)
                                                              quantity(
                                                                  '${r.batch.initialBoxes}',
                                                                  key: ValueKey(
                                                                      'base-ledger-initial-${r.batch.id}')),
                                                            quantity(
                                                                '${r.totalPieces}',
                                                                key: ValueKey(
                                                                    'base-ledger-current-${r.batch.id}')),
                                                          ]),
                                                      onTap: () => _choose(
                                                          product: r.product.id,
                                                          batch: r.batch.id)));
                                            })),
                                    if (selected != null)
                                      Padding(
                                          padding: const EdgeInsets.all(8),
                                          child: Wrap(spacing: 8, children: [
                                            TextButton(
                                                onPressed: () =>
                                                    widget.onOpenInventory(
                                                        selected.batch.id),
                                                child: const Text('关联库存')),
                                            TextButton(
                                                onPressed: () =>
                                                    widget.onOpenOrders(
                                                        selected.batch.id),
                                                child: const Text('关联运单'))
                                          ])),
                                  ]))),
                          const SizedBox(width: 12),
                          Expanded(
                              flex: wide ? 5 : 6,
                              child: _batch != null && entry == null
                                  ? const Card(
                                      child: Center(
                                          child: Text('选中批号已不存在，请刷新后重新选择')))
                                  : DesktopBaseEditor(
                                      key: ValueKey(
                                          'base-editor-${_batch ?? 'new'}-$_revision'),
                                      database: widget.database,
                                      task: widget.task,
                                      entry: entry,
                                      product: product,
                                      productTs: all.any((r) =>
                                          r.product.id == product?.id &&
                                          r.batch.tsRequired),
                                      onSaved: _saved,
                                      onCancel: () {
                                        widget.task.drafts.remove(
                                            'base-editor-${_batch ?? 'new'}');
                                        setState(() => _revision++);
                                      })),
                        ])),
                  ]));
        });
      });
}
