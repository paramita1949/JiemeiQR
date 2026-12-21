import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'package:flutter/material.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:flutter/services.dart';
import 'package:qrscan_windows/data/app_database.dart';

class DesktopSearchHit {
  const DesktopSearchHit(this.module, this.id, this.title, this.subtitle,
      {this.productCode, this.actualBatch, this.dateBatch});
  final String? productCode, actualBatch, dateBatch;
  final String module, title, subtitle;
  final int id;
}

Future<List<DesktopSearchHit>> desktopSearch(AppDatabase db, String raw) async {
  final query = raw.trim();
  if (query.isEmpty) return [];
  final orders = await db.customSelect(
      "SELECT id,waybill_no,merchant_name FROM orders WHERE instr(lower(waybill_no||' '||merchant_name||' '||coalesce(remark,'')),lower(?))>0 ORDER BY updated_at DESC LIMIT 30",
      variables: [Variable.withString(query)]).get();
  final batches = await db.customSelect(
      "SELECT b.id,p.code,p.name,b.actual_batch,b.date_batch,coalesce(b.location,'') location FROM batches b JOIN products p ON p.id=b.product_id WHERE instr(lower(p.code||' '||p.name||' '||b.actual_batch||' '||b.date_batch||' '||coalesce(b.location,'')||' '||coalesce(b.remark,'')),lower(?))>0 ORDER BY b.id DESC LIMIT 30",
      variables: [Variable.withString(query)]).get();
  return [
    for (final o in orders)
      DesktopSearchHit('orders', o.read<int>('id'),
          o.read<String>('waybill_no'), o.read<String>('merchant_name')),
    for (final b in batches)
      DesktopSearchHit('inventory', b.read<int>('id'), b.read<String>('name'),
          '${b.read<String>('code')} · ${b.read<String>('actual_batch')} / ${b.read<String>('date_batch')} · ${b.read<String>('location')}',
          productCode: b.read<String>('code'),
          actualBatch: b.read<String>('actual_batch'),
          dateBatch: b.read<String>('date_batch'))
  ];
}

class DesktopSearchDialog extends StatefulWidget {
  const DesktopSearchDialog({super.key, required this.database});
  final AppDatabase database;
  @override
  State<DesktopSearchDialog> createState() => _DesktopSearchDialogState();
}

class _DesktopSearchDialogState extends State<DesktopSearchDialog> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  Future<List<DesktopSearchHit>>? _future;
  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.pop(context)
      }, child: _dialog(context));
  Widget _dialog(BuildContext context) => Dialog(
      child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800, maxHeight: 560),
          child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      Expanded(
                          child: TextField(
                              key:
                                  const ValueKey('desktop-global-search-input'),
                              controller: _input,
                              focusNode: _focus,
                              autofocus: true,
                              decoration: const InputDecoration(
                                  labelText: '搜索运单、商家、产品、批号、库位…',
                                  prefixIcon: Icon(Icons.search)),
                              onChanged: (v) => setState(() {
                                    _future = desktopSearch(widget.database, v);
                                  }),
                              onSubmitted: (_) async {
                                final hits = await (_future ??
                                    Future.value(<DesktopSearchHit>[]));
                                if (context.mounted && hits.isNotEmpty) {
                                  Navigator.pop(context, hits.first);
                                }
                              })),
                      IconButton(
                          tooltip: '关闭搜索',
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close))
                    ]),
                    const SizedBox(height: 12),
                    Expanded(
                        child: FutureBuilder<List<DesktopSearchHit>>(
                            future: _future,
                            builder: (c, s) {
                              if (s.hasError) {
                                return const Center(
                                    child: Text('搜索读取失败，重试或关闭搜索；数据未改变'));
                              }
                              if (_future == null) {
                                return const Center(child: Text('搜索结果'));
                              }
                              if (!s.hasData) {
                                return const Center(
                                    child: CircularProgressIndicator());
                              }
                              if (s.data!.isEmpty) {
                                return const Center(
                                    child: Text('没有匹配内容，请更换关键词'));
                              }
                              return ListView.builder(
                                  itemCount: s.data!.length,
                                  itemBuilder: (c, i) {
                                    final hit = s.data![i];
                                    return ListTile(
                                        key: ValueKey(
                                            'desktop-search-${hit.module}-${hit.id}'),
                                        leading: Icon(hit.module == 'orders'
                                            ? Icons.receipt_long_outlined
                                            : Icons.inventory_2_outlined),
                                        title: hit.productCode == null
                                            ? Text(hit.title)
                                            : BatchIdentity(
                                                database: widget.database,
                                                code: hit.productCode!,
                                                batch: hit.actualBatch!,
                                                date: hit.dateBatch!,
                                                name: hit.title),
                                        subtitle: hit.productCode == null
                                            ? Text(hit.subtitle)
                                            : null,
                                        trailing: const Icon(
                                            Icons.arrow_forward,
                                            size: 18),
                                        onTap: () =>
                                            Navigator.pop(context, hit));
                                  });
                            })),
                  ]))));
}
